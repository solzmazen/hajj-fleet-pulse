-- 1. بناء مسارات الحافلات في النظام المتري EPSG:32637
DROP TABLE IF EXISTS mob.bus_run CASCADE;

CREATE TABLE mob.bus_run AS
SELECT
    b_id,
    run_no,
    transform(
        tgeompointSeqSetGaps(
            array_agg(tgeompoint(geom, sim_ts) ORDER BY sim_ts),
            maxt => interval '5 minutes'
        ),
        32637
    ) AS traj
FROM silver.position
GROUP BY b_id, run_no;

ALTER TABLE mob.bus_run ADD PRIMARY KEY (b_id, run_no);
CREATE INDEX idx_mob_bus_run_traj ON mob.bus_run USING GIST (traj);

-- 2. استخراج أحداث دخول وخروج الحافلات من مناطق خطتها (ضمن 30 متر)
DROP TABLE IF EXISTS mob.zone_event CASCADE;

CREATE TABLE mob.zone_event AS
WITH inside_periods AS (
    SELECT
        r.b_id,
        r.run_no,
        z.zone_id,
        z.zone_name,
        pz.role,
        whenTrue(tIntersects(r.traj, ST_Buffer(z.geom_utm, 30))) AS periods_inside
    FROM mob.bus_run r
    JOIN ref.bus_plan  bp ON bp.b_id = r.b_id
    JOIN ref.plan_zone pz ON pz.plan_id = bp.plan_id
    JOIN ref.zone      z  ON z.zone_id = pz.zone_id
    WHERE eDwithin(r.traj, z.geom_utm, 30)
),
split_periods AS (
    SELECT
        b_id,
        run_no,
        zone_id,
        zone_name,
        role,
        unnest(spans(periods_inside)) AS period
    FROM inside_periods
    WHERE periods_inside IS NOT NULL
)
SELECT
    b_id,
    run_no,
    zone_id,
    zone_name,
    role,
    lower(period) AS enter_ts,
    upper(period) AS exit_ts,
    upper(period) - lower(period) AS dwell
FROM split_periods;

CREATE INDEX idx_mob_zone_event_bus ON mob.zone_event (b_id, run_no);
CREATE INDEX idx_mob_zone_event_role ON mob.zone_event (role);