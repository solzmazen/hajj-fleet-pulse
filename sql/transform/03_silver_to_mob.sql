CREATE TABLE IF NOT EXISTS mob.bus_run (
    b_id   int NOT NULL,
    run_no int NOT NULL,
    traj   tgeompoint NOT NULL,
    PRIMARY KEY (b_id, run_no)
);

INSERT INTO mob.bus_run (b_id, run_no, traj)
SELECT b_id, run_no,
       tgeompointSeqSetGaps(
           array_agg(tgeompoint(ST_Transform(geom, 32637), sim_ts) ORDER BY sim_ts),
           maxt => interval '5 minutes'
       )
FROM silver.position
GROUP BY b_id, run_no
ON CONFLICT (b_id, run_no) DO UPDATE SET traj = EXCLUDED.traj;

CREATE INDEX IF NOT EXISTS idx_mob_bus_run_traj ON mob.bus_run USING GIST (traj);

CREATE TABLE IF NOT EXISTS mob.zone_event (
    b_id     int,
    run_no   int,
    plan_id  text,
    zone_id  int,
    role     text,
    enter_ts timestamptz,
    exit_ts  timestamptz,
    dwell    interval
);

WITH hits AS (
    SELECT r.b_id, r.run_no, bp.plan_id, z.zone_id, pz.role,
           whenTrue(tIntersects(r.traj, ST_Buffer(z.geom_utm, 30))) AS periods_inside
    FROM mob.bus_run r
    JOIN ref.bus_plan bp  ON bp.b_id = r.b_id
    JOIN ref.plan_zone pz ON pz.plan_id = bp.plan_id
    JOIN ref.zone z       ON z.zone_id = pz.zone_id
    WHERE eDwithin(r.traj, z.geom_utm, 30)
),
spans AS (
    SELECT b_id, run_no, plan_id, zone_id, role, unnest(spans(periods_inside)) AS sp
    FROM hits WHERE periods_inside IS NOT NULL
)
INSERT INTO mob.zone_event (b_id, run_no, plan_id, zone_id, role, enter_ts, exit_ts, dwell)
SELECT b_id, run_no, plan_id, zone_id, role,
       lower(sp), upper(sp), upper(sp) - lower(sp)
FROM spans WHERE upper(sp) > lower(sp);

CREATE INDEX IF NOT EXISTS idx_mob_zone_event_plan ON mob.zone_event (plan_id, role);