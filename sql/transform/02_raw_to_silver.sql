CREATE TEMP TABLE tmp_scored AS
WITH sim_params AS (
    SELECT runs AS run_no, window_start, speed_factor
    FROM raw.sim_status
    ORDER BY polled_at DESC LIMIT 1
),
base AS (
    SELECT
        r.position_id,
        r.b_id::int AS b_id,
        COALESCE(r.run_no, sp.run_no) AS run_no,
        r.dt,
        r.st,
        r.lt AS lat,
        r.ln AS lon,
        r.sp AS speed_kmh,
        r.ang AS heading_deg,
        r.ingested_at,
        to_timestamp((sp.window_start + ((r.dt - sp.window_start) * sp.speed_factor)) / 1000.0) AS sim_ts,
        ((r.st - r.dt) / 1000.0) AS raw_skew_sec,
        ((r.st - r.dt) / 1000.0) * sp.speed_factor AS sim_delay_sec
    FROM raw.position r
    CROSS JOIN sim_params sp
),
bus_skew AS (
    SELECT b_id,
           PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY raw_skew_sec) AS median_skew_sec
    FROM base
    WHERE dt IS NOT NULL AND st IS NOT NULL
    GROUP BY b_id
),
ordered AS (
    SELECT
        b.*,
        bs.median_skew_sec,
        MAX(b.sim_ts) OVER (
            PARTITION BY b.b_id, b.run_no
            ORDER BY b.position_id
            ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
        ) AS prev_max_sim_ts
    FROM base b
    LEFT JOIN bus_skew bs ON b.b_id = bs.b_id
)
SELECT
    o.*,
    (o.lat IS NULL OR o.lon IS NULL OR o.dt IS NULL OR o.st IS NULL
     OR (o.lat = 0 AND o.lon = 0)
     OR o.lat NOT BETWEEN 21.0 AND 22.0
     OR o.lon NOT BETWEEN 39.5 AND 40.5
     OR (o.speed_kmh IS NOT NULL AND (o.speed_kmh < 0 OR o.speed_kmh > 140))
     OR (o.heading_deg IS NOT NULL AND (o.heading_deg < 0 OR o.heading_deg > 359))) AS is_bad_coord,
    (o.b_id IS NULL OR NOT EXISTS (SELECT 1 FROM ref.bus_3nf b3 WHERE b3.b_id = o.b_id)) AS is_unknown_bus,
    (ABS(COALESCE(o.median_skew_sec, 0)) > 15.0) AS is_skewed_clock,
    (o.sim_delay_sec > 30.0) AS is_late,
    (o.prev_max_sim_ts IS NOT NULL AND o.sim_ts <= o.prev_max_sim_ts) AS is_dup_or_ooo
FROM ordered o;

INSERT INTO dq.rejected_position (position_id, reason, rejected_at)
SELECT position_id, 'missing_or_out_of_range', COALESCE(sim_ts, ingested_at)
FROM tmp_scored WHERE is_bad_coord
ON CONFLICT DO NOTHING;

INSERT INTO dq.rejected_position (position_id, reason, rejected_at)
SELECT position_id, 'unknown_bus', COALESCE(sim_ts, ingested_at)
FROM tmp_scored WHERE NOT is_bad_coord AND is_unknown_bus
ON CONFLICT DO NOTHING;

INSERT INTO dq.rejected_position (position_id, reason, rejected_at)
SELECT position_id, 'skewed_clock', sim_ts
FROM tmp_scored WHERE NOT is_bad_coord AND NOT is_unknown_bus AND is_skewed_clock
ON CONFLICT DO NOTHING;

INSERT INTO dq.rejected_position (position_id, reason, rejected_at)
SELECT position_id, 'late_record', sim_ts
FROM tmp_scored WHERE NOT is_bad_coord AND NOT is_unknown_bus AND NOT is_skewed_clock AND is_late
ON CONFLICT DO NOTHING;

INSERT INTO dq.rejected_position (position_id, reason, rejected_at)
SELECT position_id, 'duplicate_or_out_of_order', sim_ts
FROM tmp_scored WHERE NOT is_bad_coord AND NOT is_unknown_bus AND NOT is_skewed_clock AND NOT is_late AND is_dup_or_ooo
ON CONFLICT DO NOTHING;

CREATE TEMP TABLE tmp_jump_check AS
WITH valid_seq AS (
    SELECT *,
           ST_SetSRID(ST_MakePoint(lon, lat), 4326) AS pt,
           LAG(ST_SetSRID(ST_MakePoint(lon, lat), 4326)) OVER (PARTITION BY b_id, run_no ORDER BY sim_ts) AS prev_pt,
           LAG(sim_ts) OVER (PARTITION BY b_id, run_no ORDER BY sim_ts) AS prev_ts,
           LEAD(ST_SetSRID(ST_MakePoint(lon, lat), 4326)) OVER (PARTITION BY b_id, run_no ORDER BY sim_ts) AS next_pt,
           LEAD(sim_ts) OVER (PARTITION BY b_id, run_no ORDER BY sim_ts) AS next_ts
    FROM tmp_scored
    WHERE NOT is_bad_coord AND NOT is_unknown_bus AND NOT is_skewed_clock AND NOT is_late AND NOT is_dup_or_ooo
),
speeds AS (
    SELECT *,
           CASE WHEN prev_ts IS NOT NULL AND EXTRACT(EPOCH FROM (sim_ts - prev_ts)) > 0
                THEN (ST_DistanceSphere(pt, prev_pt) / EXTRACT(EPOCH FROM (sim_ts - prev_ts))) * 3.6
                ELSE 0 END AS spd_from_prev,
           CASE WHEN next_ts IS NOT NULL AND EXTRACT(EPOCH FROM (next_ts - sim_ts)) > 0
                THEN (ST_DistanceSphere(next_pt, pt) / EXTRACT(EPOCH FROM (next_ts - sim_ts))) * 3.6
                ELSE 0 END AS spd_to_next
    FROM valid_seq
)
SELECT *,
       ((spd_from_prev > 140.0 AND (next_ts IS NULL OR spd_to_next > 140.0))
        OR (prev_ts IS NULL AND spd_to_next > 140.0)) AS is_impossible_jump
FROM speeds;

INSERT INTO dq.rejected_position (position_id, reason, rejected_at)
SELECT position_id, 'impossible_jump', sim_ts
FROM tmp_jump_check WHERE is_impossible_jump
ON CONFLICT DO NOTHING;

INSERT INTO silver.position (position_id, b_id, run_no, st, dt, sim_ts, geom, speed_kmh, heading_deg)
SELECT position_id, b_id, run_no, st, dt, sim_ts, pt, speed_kmh, heading_deg
FROM tmp_jump_check
WHERE NOT is_impossible_jump
ON CONFLICT (b_id, run_no, sim_ts) DO NOTHING;

CREATE OR REPLACE VIEW dq.summary AS
SELECT date_trunc('hour', rejected_at) AS hour_bucket,
       reason,
       COUNT(*) AS rejected_count
FROM dq.rejected_position
GROUP BY 1, 2;
