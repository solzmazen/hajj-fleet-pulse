CREATE TABLE IF NOT EXISTS mob.bus_run (
    b_id bigint NOT NULL,
    run_no int NOT NULL,
    traj tgeompoint NOT NULL,
    PRIMARY KEY (b_id, run_no)
);

INSERT INTO mob.bus_run (b_id, run_no, traj)
SELECT
    b_id,
    run_no,
    tgeompointSeqSetGaps(
        array_agg(tgeompoint(ST_Transform(geom, 32637), sim_ts) ORDER BY sim_ts),
        maxt => interval '5 minutes'
    ) AS traj
FROM silver.position
GROUP BY b_id, run_no
ON CONFLICT (b_id, run_no) DO UPDATE SET traj = EXCLUDED.traj;

CREATE INDEX IF NOT EXISTS idx_mob_bus_run_traj ON mob.bus_run USING GIST (traj);

CREATE TABLE IF NOT EXISTS mob.zone_event (
    b_id int,
    run_no int,
    zone_id int,
    zone_name text,
    role text,
    enter_ts timestamptz,
    exit_ts timestamptz,
    dwell interval,
    plan_id text
);

WITH hits AS (
    SELECT
        r.b_id,
        r.run_no,
        bp.plan_id,
        pz.zone_id,
        z.zone_name,
        pz.role,
        atValues(tIntersects(r.traj, ST_Buffer(z.geom_utm, 30)), true) AS tb
    FROM mob.bus_run r
    JOIN ref.bus_plan bp ON r.b_id = bp.b_id
    JOIN ref.plan_zone pz ON bp.plan_id = pz.plan_id
    JOIN ref.zone z ON pz.zone_id = z.zone_id
    WHERE eIntersects(r.traj, ST_Buffer(z.geom_utm, 30))
),
spans AS (
    SELECT
        b_id, run_no, plan_id, zone_id, zone_name, role,
        unnest(spans(getTime(tb))) AS sp
    FROM hits
    WHERE tb IS NOT NULL
)
INSERT INTO mob.zone_event (b_id, run_no, plan_id, zone_id, zone_name, role, enter_ts, exit_ts, dwell)
SELECT
    b_id, run_no, plan_id, zone_id, zone_name, role,
    lower(sp) AS enter_ts,
    upper(sp) AS exit_ts,
    upper(sp) - lower(sp) AS dwell
FROM spans
WHERE upper(sp) > lower(sp);

CREATE INDEX IF NOT EXISTS idx_mob_zone_event_plan ON mob.zone_event (plan_id, role);
CREATE INDEX IF NOT EXISTS idx_mob_zone_event_bus ON mob.zone_event (b_id, run_no);

CREATE OR REPLACE VIEW dw.bus_speed_summary AS
SELECT
    b_id::int AS b_id,
    run_no,
    ROUND((twAvg(speed(traj)) * 3.6)::numeric, 1) AS avg_kmh,
    ROUND((length(traj) / 1000.0)::numeric, 2) AS km
FROM mob.bus_run;
