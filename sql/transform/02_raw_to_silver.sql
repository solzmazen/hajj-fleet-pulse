TRUNCATE TABLE silver.position, dq.rejected_position;

-- الخطوة 1: تجهيز البيانات الخام مع رقم الجولة والوقت المحاكى sim_ts
CREATE TEMP TABLE tmp_staged AS
SELECT
    p.position_id,
    p.b_id,
    p.st,
    p.dt,
    p.lt,
    p.ln,
    p.sp,
    p.ang,
    p.ingested_at,
    COALESCE(s.run_no, 1) AS run_no,
    to_timestamp(
        (COALESCE(s.window_start, p.dt) + (p.dt - COALESCE(s.window_start, p.dt)) * COALESCE(s.speed_factor, 10)) / 1000.0
    ) AS sim_ts,
    LAG(p.dt) OVER (PARTITION BY p.b_id ORDER BY p.position_id) AS prev_dt
FROM raw.position p
LEFT JOIN LATERAL (
    SELECT run_no, window_start, speed_factor
    FROM raw.sim_status
    WHERE window_start <= p.dt
    ORDER BY window_start DESC
    LIMIT 1
) s ON true;

-- الخطوة 2: تسجيل الصفوف المرفوضة حسب قواعد الجودة في dq.rejected_position
-- 1) بيانات ناقصة أو إحداثيات (0,0) أو خارج نطاق مكة
INSERT INTO dq.rejected_position (position_id, reason)
SELECT position_id, 'missing_or_out_of_range'
FROM tmp_staged
WHERE b_id IS NULL OR st IS NULL OR dt IS NULL OR lt IS NULL OR ln IS NULL
   OR (lt = 0 AND ln = 0)
   OR lt NOT BETWEEN 21.0 AND 22.0
   OR ln NOT BETWEEN 39.5 AND 40.5
   OR (sp IS NOT NULL AND (sp < 0 OR sp > 140))
ON CONFLICT DO NOTHING;

-- 2) حافلة مجهولة غير مسجلة في المرجع
INSERT INTO dq.rejected_position (position_id, reason)
SELECT t.position_id, 'unknown_bus'
FROM tmp_staged t
LEFT JOIN ref.bus_3nf b ON t.b_id = b.b_id
WHERE t.b_id IS NOT NULL AND b.b_id IS NULL
ON CONFLICT DO NOTHING;

-- 3) انحراف ساعة الجهاز عن السيرفر بأكثر من 5 دقائق
INSERT INTO dq.rejected_position (position_id, reason)
SELECT position_id, 'skewed_clock'
FROM tmp_staged
WHERE st IS NOT NULL AND dt IS NOT NULL AND ABS(st - dt) > 300000
ON CONFLICT DO NOTHING;

-- 4) وصول متأخر (تأخير أكثر من 30 ثانية)
INSERT INTO dq.rejected_position (position_id, reason)
SELECT position_id, 'late_record'
FROM tmp_staged
WHERE st IS NOT NULL AND dt IS NOT NULL AND (st - dt) BETWEEN 30001 AND 300000
ON CONFLICT DO NOTHING;

-- 5) تكرار أو وصول بغير الترتيب الزمني لنفس الحافلة
INSERT INTO dq.rejected_position (position_id, reason)
SELECT position_id, 'duplicate_or_out_of_order'
FROM tmp_staged
WHERE prev_dt IS NOT NULL AND dt <= prev_dt
ON CONFLICT DO NOTHING;

-- الخطوة 3: فحص القفزات المستحيلة (> 140 كم/ساعة) على الصفوف السليمة مبدئياً
CREATE TEMP TABLE tmp_valid_candidates AS
SELECT
    t.position_id,
    t.b_id,
    t.run_no,
    t.st,
    t.dt,
    t.sim_ts,
    ST_SetSRID(ST_MakePoint(t.ln, t.lt), 4326) AS geom,
    t.sp AS speed_kmh,
    t.ang AS heading_deg
FROM tmp_staged t
WHERE NOT EXISTS (
    SELECT 1 FROM dq.rejected_position r WHERE r.position_id = t.position_id
);

CREATE TEMP TABLE tmp_jumps AS
SELECT
    position_id,
    ST_DistanceSphere(geom, LAG(geom) OVER w) /
    NULLIF(EXTRACT(EPOCH FROM sim_ts - LAG(sim_ts) OVER w), 0) * 3.6 AS implied_kmh
FROM tmp_valid_candidates
WINDOW w AS (PARTITION BY b_id, run_no ORDER BY sim_ts);

INSERT INTO dq.rejected_position (position_id, reason)
SELECT position_id, 'impossible_jump'
FROM tmp_jumps
WHERE implied_kmh > 140
ON CONFLICT DO NOTHING;

-- الخطوة 4: إدخال البيانات النظيفة 100% إلى silver.position
INSERT INTO silver.position (
    position_id, b_id, run_no, st, dt, sim_ts, geom, speed_kmh, heading_deg
)
SELECT
    c.position_id, c.b_id, c.run_no, c.st, c.dt, c.sim_ts, c.geom, c.speed_kmh, c.heading_deg
FROM tmp_valid_candidates c
WHERE NOT EXISTS (
    SELECT 1 FROM dq.rejected_position r WHERE r.position_id = c.position_id
)
ON CONFLICT DO NOTHING;

-- الخطوة 5: بناء الـ View المطلوب dq.summary (عدد المرفوضات لكل قاعدة لكل ساعة)
CREATE OR REPLACE VIEW dq.summary AS
SELECT
    date_trunc('hour', p.ingested_at) AS hour_bucket,
    r.reason,
    COUNT(*) AS rejected_count
FROM dq.rejected_position r
JOIN raw.position p ON r.position_id = p.position_id
GROUP BY 1, 2
ORDER BY 1, 3 DESC;