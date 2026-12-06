CREATE TEMP TABLE tmp_scored AS
WITH sim AS (
    SELECT runs AS run_no, window_start, speed_factor
    FROM raw.sim_status ORDER BY polled_at DESC LIMIT 1
),
base AS (
    SELECT r.position_id, r.b_id::int AS b_id, COALESCE(r.run_no, s.run_no) AS run_no,
           r.st, r.dt, r.lt AS lat, r.ln AS lon, r.sp AS speed_kmh, r.ang AS heading_deg, r.ingested_at,
           to_timestamp((s.window_start + ((r.dt - s.window_start) * s.speed_factor)) / 1000.0) AS sim_ts,
           ((r.st - r.dt) / 1000.0) AS raw_skew,
           ((r.st - r.dt) / 1000.0) * s.speed_factor AS sim_delay
    FROM raw.position r CROSS JOIN sim s
),
skew AS (
    SELECT b_id, PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY raw_skew) AS med_skew
    FROM base WHERE dt IS NOT NULL AND st IS NOT NULL GROUP BY b_id
),
ordered AS (
    SELECT b.*, k.med_skew,
           MAX(b.sim_ts) OVER (PARTITION BY b.b_id, b.run_no ORDER BY b.position_id ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING) AS prev_ts
    FROM base b LEFT JOIN skew k ON b.b_id = k.b_id
)
SELECT *,
       (lat IS NULL OR lon IS NULL OR dt IS NULL OR st IS NULL OR (lat = 0 AND lon = 0)
        OR lat NOT BETWEEN 21.0 AND 22.0 OR lon NOT BETWEEN 39.5 AND 40.5
        OR speed_kmh NOT BETWEEN 0 AND 140 OR heading_deg NOT BETWEEN 0 AND 359) AS bad_coord,
       (b_id IS NULL OR NOT EXISTS (SELECT 1 FROM ref.bus_3nf x WHERE x.b_id = ordered.b_id)) AS bad_bus,
       (ABS(COALESCE(med_skew, 0)) > 15.0) AS bad_clock,
       (sim_delay > 30.0) AS is_late,
       (prev_ts IS NOT NULL AND sim_ts <= prev_ts) AS is_dup
FROM ordered;

INSERT INTO dq.rejected_position (position_id, reason, rejected_at)
SELECT position_id,
       CASE
           WHEN bad_coord THEN 'missing_or_out_of_range'
           WHEN bad_bus   THEN 'unknown_bus'
           WHEN bad_clock THEN 'skewed_clock'
           WHEN is_late   THEN 'late_record'
           ELSE 'duplicate_or_out_of_order'
       END,
       COALESCE(sim_ts, ingested_at)
FROM tmp_scored
WHERE bad_coord OR bad_bus OR bad_clock OR is_late OR is_dup
ON CONFLICT DO NOTHING;

CREATE TEMP TABLE tmp_clean AS
WITH pts AS (
    SELECT *, ST_SetSRID(ST_MakePoint(lon, lat), 4326) AS pt
    FROM tmp_scored
    WHERE NOT (bad_coord OR bad_bus OR bad_clock OR is_late OR is_dup)
),
jumps AS (
    SELECT *,
           (ST_DistanceSphere(pt, LAG(pt) OVER w) / NULLIF(EXTRACT(EPOCH FROM (sim_ts - LAG(sim_ts) OVER w)), 0)) * 3.6 AS spd_prev,
           (ST_DistanceSphere(LEAD(pt) OVER w, pt) / NULLIF(EXTRACT(EPOCH FROM (LEAD(sim_ts) OVER w - sim_ts)), 0)) * 3.6 AS spd_next
    FROM pts
    WINDOW w AS (PARTITION BY b_id, run_no ORDER BY sim_ts)
)
SELECT *, (COALESCE(spd_prev, 0) > 140 AND COALESCE(spd_next, 141) > 140) AS bad_jump
FROM jumps;

INSERT INTO dq.rejected_position (position_id, reason, rejected_at)
SELECT position_id, 'impossible_jump', sim_ts FROM tmp_clean WHERE bad_jump
ON CONFLICT DO NOTHING;

INSERT INTO silver.position (position_id, b_id, run_no, st, dt, sim_ts, geom, speed_kmh, heading_deg)
SELECT position_id, b_id, run_no, st, dt, sim_ts, pt, speed_kmh, heading_deg
FROM tmp_clean WHERE NOT bad_jump
ON CONFLICT (b_id, run_no, sim_ts) DO NOTHING;

CREATE OR REPLACE VIEW dq.summary AS
SELECT date_trunc('hour', rejected_at) AS hour_bucket, reason, COUNT(*) AS rejected_count
FROM dq.rejected_position
GROUP BY 1, 2;