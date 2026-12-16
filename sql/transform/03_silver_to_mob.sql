SET search_path TO public, ref, raw, silver, dq, mob, dw;

-- ------------------------------------------------------------
-- [1] جدول مسارات الحافلات الزمكانية (Trajectories)
--     نحول الاحداثيات الى النظام المتري لمكة (EPSG:32637)
--     ونقسم المسار عند انقطاع البث لاكثر من 5 دقائق (60 قراءة مفقودة)
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS mob.bus_run (
    b_id   int NOT NULL,
    run_no int NOT NULL,
    traj   tgeompoint NOT NULL,
    PRIMARY KEY (b_id, run_no)
);

INSERT INTO mob.bus_run (b_id, run_no, traj)
SELECT
    silver.position.b_id,
    silver.position.run_no,
    tgeompointSeqSetGaps(
        array_agg(
            tgeompoint(ST_Transform(silver.position.geom, 32637), silver.position.sim_ts)
            ORDER BY silver.position.sim_ts
        ),
        maxt => interval '5 minutes'
    )
FROM silver.position
GROUP BY silver.position.b_id, silver.position.run_no
ON CONFLICT (b_id, run_no) DO UPDATE SET traj = EXCLUDED.traj;

-- فهرس زمكاني لتسريع استعلامات التقاطع والمسافة على المسارات
CREATE INDEX IF NOT EXISTS idx_mob_bus_run_traj ON mob.bus_run USING GIST (traj);


-- ------------------------------------------------------------
-- [2] جدول احداث الدخول والانتظار عند البوابات والمواقف (Zone Events)
--     نربط كل حافلة بمناطق خطتها المعتمدة فقط (مواقف، نقاط تحميل، بوابات، تنزيل)
--     ونحسب وقت الدخول والخروج ومدة المكوث (Dwell) ضمن هامش 30 متر
-- ------------------------------------------------------------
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

-- تفريغ الاحداث السابقة قبل اعادة الحساب لمنع تكرار الصفوف عند اعادة التشغيل
TRUNCATE TABLE mob.zone_event;

WITH zone_hits AS (
    SELECT
        mob.bus_run.b_id,
        mob.bus_run.run_no,
        ref.bus_plan.plan_id,
        ref.zone.zone_id,
        ref.plan_zone.role,
        -- نستخدم ST_Buffer مع tIntersects لان مناطق البوابات والمواقف مضلعات (Polygons)
        whenTrue(tIntersects(mob.bus_run.traj, ST_Buffer(ref.zone.geom_utm, 30))) AS periods_inside
    FROM mob.bus_run
    JOIN ref.bus_plan  ON ref.bus_plan.b_id = mob.bus_run.b_id
    JOIN ref.plan_zone ON ref.plan_zone.plan_id = ref.bus_plan.plan_id
    JOIN ref.zone      ON ref.zone.zone_id = ref.plan_zone.zone_id
    -- تصفية اولية سريعة باستخدام الفهرس المكاني للمسارات والمناطق القريبة ضمن 30 متر
    WHERE eDwithin(mob.bus_run.traj, ref.zone.geom_utm, 30)
),
zone_spans AS (
    SELECT
        b_id,
        run_no,
        plan_id,
        zone_id,
        role,
        -- تفكيك مجموعة الفترات الزمنية (tstzspanset) الى فترات مفردة لكل زيارة
        unnest(spans(periods_inside)) AS time_span
    FROM zone_hits
    WHERE periods_inside IS NOT NULL
)
INSERT INTO mob.zone_event (b_id, run_no, plan_id, zone_id, role, enter_ts, exit_ts, dwell)
SELECT
    b_id,
    run_no,
    plan_id,
    zone_id,
    role,
    lower(time_span) AS enter_ts,
    upper(time_span) AS exit_ts,
    upper(time_span) - lower(time_span) AS dwell
FROM zone_spans
WHERE upper(time_span) > lower(time_span);

-- فهرس لتسريع تحليل اوقات الانتظار لكل خطة ونوع منطقة في مرحلة التحليلات
CREATE INDEX IF NOT EXISTS idx_mob_zone_event_plan ON mob.zone_event (plan_id, role);