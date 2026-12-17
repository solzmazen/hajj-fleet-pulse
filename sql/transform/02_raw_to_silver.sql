-- تنظيف الجداول المؤقتة وأي بيانات سابقة لضمان فحص نظيف ودقيق
DROP TABLE IF EXISTS tmp_runs, tmp_scored, tmp_checked, tmp_clean;
SET search_path TO public, ref, raw, silver, dq, mob, dw;

TRUNCATE TABLE silver.position, dq.rejected_position;

-- 1. حساب الزمن المحاكى وتقييم الأخطاء الأساسية
-- إنشاء جدول مؤقت لتجهيز البيانات وفحص القاعدة الأولى والثانية
CREATE TEMP TABLE tmp_scored AS
SELECT
    /* 1. الأعمدة الأساسية من جدول raw.position */
    raw.position.position_id,
    raw.position.b_id::int AS b_id,
    latest_sim.runs        AS run_no,
    raw.position.st,
    raw.position.dt,
    raw.position.lt        AS lat,
    raw.position.ln        AS lon,
    raw.position.sp        AS speed_kmh,
    raw.position.ang       AS heading_deg,
    raw.position.ingested_at,
    /* 2. حساب وقت المحاكاة وفرق التأخير بالثواني */
    to_timestamp(
        (latest_sim.window_start + ((raw.position.dt - latest_sim.window_start) * latest_sim.speed_factor)) / 1000.0
    ) AS sim_ts,
    (raw.position.st - raw.position.dt) / 1000.0 AS clock_diff_sec,
    /* 3. القاعدة الأولى: صحة الإحداثيات والسرعة والاتجاه (TRUE يعني سجل سيئ) */
    COALESCE(
        raw.position.lt IS NULL
        OR raw.position.ln IS NULL
        OR raw.position.dt IS NULL
        OR raw.position.st IS NULL
        OR (raw.position.lt = 0 AND raw.position.ln = 0)
        OR raw.position.lt NOT BETWEEN 21.0 AND 22.0
        OR raw.position.ln NOT BETWEEN 39.5 AND 40.5
        OR raw.position.sp NOT BETWEEN 0 AND 140
        OR raw.position.ang NOT BETWEEN 0 AND 359,
        TRUE
    ) AS bad_coord,
    /* 4. القاعدة الثانية: وجود الحافلة في جدول المراجع */
    COALESCE(
        raw.position.b_id IS NULL
        OR raw.position.b_id::int NOT IN (SELECT b_id FROM ref.bus_3nf),
        TRUE
    ) AS bad_bus
FROM raw.position
CROSS JOIN (
    /* آخر حالة مسجلة من المحاكي */
    SELECT runs, window_start, speed_factor
    FROM raw.sim_status
    ORDER BY polled_at DESC
    LIMIT 1
) AS latest_sim;

-- 2. فحص انحراف الساعة، التأخير، والتكرار (مع COALESCE لمنع فخ NULL)
CREATE TEMP TABLE tmp_checked AS
SELECT 
    tmp_scored.*, -- ينسخ كل اعمدة الجدول المكتوب
    -- القاعدة 3: انحراف ساعة الجهاز عن السيرفر بأكثر من 15 ثانية
    COALESCE(ABS(tmp_scored.clock_diff_sec) > 15.0, FALSE) AS bad_clock,
    -- القاعدة 4: وصول السجل متأخراً بأكثر من 30 ثانية
    COALESCE(tmp_scored.clock_diff_sec > 30.0, FALSE) AS is_late,
    -- القاعدة 5: تكرار أو رجوع في الطابع الزمني لنفس الحافلة
    COALESCE(
        tmp_scored.sim_ts <= LAG(tmp_scored.sim_ts) OVER (PARTITION BY tmp_scored.b_id, tmp_scored.run_no ORDER BY tmp_scored.position_id),
        FALSE
    ) AS is_dup
FROM tmp_scored;

-- 3. نقل المرفوضات (أول 5 قواعد) إلى جدول dq.rejected_position
INSERT INTO dq.rejected_position (position_id, reason, rejected_at)
SELECT 
    position_id,
    CASE
        WHEN bad_coord THEN 'missing_or_out_of_range'
        WHEN bad_bus   THEN 'unknown_bus'
        WHEN bad_clock THEN 'skewed_clock'
        WHEN is_late   THEN 'late_record'
        ELSE 'duplicate_or_out_of_order'
    END,
    COALESCE(sim_ts, ingested_at)
FROM tmp_checked
WHERE bad_coord OR bad_bus OR bad_clock OR is_late OR is_dup
ON CONFLICT DO NOTHING;

-- 4. فحص القفزات المستحيلة (القاعدة 6) وبناء النقطة الجغرافية
CREATE TEMP TABLE tmp_clean AS
SELECT 
    *,
    ST_SetSRID(ST_MakePoint(lon, lat), 4326) AS pt,
    COALESCE(
        (ST_DistanceSphere(
            ST_SetSRID(ST_MakePoint(lon, lat), 4326),
            LAG(ST_SetSRID(ST_MakePoint(lon, lat), 4326)) OVER (PARTITION BY b_id, run_no ORDER BY sim_ts)
        ) / NULLIF(EXTRACT(EPOCH FROM (sim_ts - LAG(sim_ts) OVER (PARTITION BY b_id, run_no ORDER BY sim_ts))), 0)) * 3.6 > 140,
        FALSE
    ) AS bad_jump
FROM tmp_checked
WHERE NOT (bad_coord OR bad_bus OR bad_clock OR is_late OR is_dup);

-- 5. تسجيل القفزات المستحيلة في المرفوضات
INSERT INTO dq.rejected_position (position_id, reason, rejected_at)
SELECT position_id, 'impossible_jump', sim_ts
FROM tmp_clean
WHERE bad_jump = TRUE
ON CONFLICT DO NOTHING;

-- 6. إدخال البيانات النظيفة النهائية في silver.position
INSERT INTO silver.position (position_id, b_id, run_no, st, dt, sim_ts, geom, speed_kmh, heading_deg)
SELECT position_id, b_id, run_no, st, dt, sim_ts, pt, speed_kmh, heading_deg
FROM tmp_clean
WHERE bad_jump = FALSE
ON CONFLICT (position_id) DO NOTHING;

-- 7. ملخص المرفوضات بالساعة
CREATE OR REPLACE VIEW dq.summary AS
SELECT date_trunc('hour', rejected_at) AS hour_bucket, reason, COUNT(*) AS rejected_count
FROM dq.rejected_position
GROUP BY hour_bucket, reason;

SELECT b_id,
       run_no,
       ST_AsText(startValue(traj)) AS start_point,
       round((length(traj) / 1000.0)::numeric, 2) AS km
FROM mob.bus_run
LIMIT 10;