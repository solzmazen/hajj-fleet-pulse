-- 1. حساب الزمن المحاكى وتقييم الأخطاء الأساسية في جدول مؤقت بسيط
CREATE TEMP TABLE tmp_scored AS
SELECT 
    r.position_id,
    r.b_id::int AS b_id,
    COALESCE(r.run_no, s.runs) AS run_no,
    r.st, r.dt, r.lt AS lat, r.ln AS lon,
    r.sp AS speed_kmh, r.ang AS heading_deg, r.ingested_at,
    -- معادلة تحويل وقت الجهاز إلى الوقت المحاكى
    to_timestamp((s.window_start + ((r.dt - s.window_start) * s.speed_factor)) / 1000.0) AS sim_ts,
    ((r.st - r.dt) / 1000.0) * s.speed_factor AS sim_delay,
    -- فحص القيم الفارغة أو خارج حدود مكة أو السرعة/الاتجاه الخاطئ
    (r.lt IS NULL OR r.ln IS NULL OR r.dt IS NULL OR r.st IS NULL 
     OR (r.lt = 0 AND r.ln = 0)
     OR r.lt NOT BETWEEN 21.0 AND 22.0 
     OR r.ln NOT BETWEEN 39.5 AND 40.5
     OR r.sp NOT BETWEEN 0 AND 140 
     OR r.ang NOT BETWEEN 0 AND 359) AS bad_coord,
    -- فحص هل الحافلة مسجلة في المراجع أم لا
    (r.b_id IS NULL OR r.b_id::int NOT IN (SELECT b_id FROM ref.bus_3nf)) AS bad_bus
FROM raw.position r
CROSS JOIN (
    SELECT runs, window_start, speed_factor 
    FROM raw.sim_status ORDER BY polled_at DESC LIMIT 1
) s;

-- 2. فحص انحراف ساعة كل حافلة (Skewed Clock) وترتيب الوقت
CREATE TEMP TABLE tmp_checked AS
SELECT 
    t.*,
    (ABS(AVG((t.st - t.dt)/1000.0) OVER (PARTITION BY t.b_id)) > 15.0) AS bad_clock,
    (t.sim_delay > 30.0) AS is_late,
    (t.sim_ts <= LAG(t.sim_ts) OVER (PARTITION BY t.b_id, t.run_no ORDER BY t.position_id)) AS is_dup
FROM tmp_scored t;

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
    (
        (ST_DistanceSphere(
            ST_SetSRID(ST_MakePoint(lon, lat), 4326),
            LAG(ST_SetSRID(ST_MakePoint(lon, lat), 4326)) OVER (PARTITION BY b_id, run_no ORDER BY sim_ts)
        ) / NULLIF(EXTRACT(EPOCH FROM (sim_ts - LAG(sim_ts) OVER (PARTITION BY b_id, run_no ORDER BY sim_ts))), 0)) * 3.6 > 140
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
WHERE COALESCE(bad_jump, FALSE) = FALSE
ON CONFLICT (b_id, run_no, sim_ts) DO NOTHING;

-- 7. ملخص المرفوضات بالساعة
CREATE OR REPLACE VIEW dq.summary AS
SELECT date_trunc('hour', rejected_at) AS hour_bucket, reason, COUNT(*) AS rejected_count
FROM dq.rejected_position
GROUP BY hour_bucket, reason;