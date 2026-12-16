SET search_path TO public, ref, raw, silver, dq, mob, dw;

-- ============================================================
-- المرحلة الاولى: القياس قبل انشاء الفهارس
-- (نفذ كل EXPLAIN مرة للاحماء ثم 5 مرات وسجل الوسيط)
-- ============================================================
DROP INDEX IF EXISTS idx_pos_bus_run_ts, idx_pos_geom_utm, idx_pos_speed;

-- الاستعلام 1: تقارير حافلة واحدة في جولة واحدة مرتبة زمنيا
EXPLAIN (ANALYZE, BUFFERS)
SELECT sim_ts, geom
FROM silver.position
WHERE b_id = (SELECT b_id FROM silver.position LIMIT 1)
  AND run_no = (SELECT run_no FROM silver.position LIMIT 1)
ORDER BY sim_ts;

-- الاستعلام 2: الحافلات التي ارسلت موقعها ضمن 200 متر من احدى بوابات الدخول
EXPLAIN (ANALYZE, BUFFERS)
WITH target_gate AS (
    SELECT geom_utm FROM ref.zone WHERE zone_kind = 'entrance' LIMIT 1
)
SELECT DISTINCT silver.position.b_id
FROM silver.position, target_gate
WHERE ST_DWithin(ST_Transform(silver.position.geom, 32637), target_gate.geom_utm, 200);

-- الاستعلام 3: عدد التقارير لكل حافلة بسرعة اعلى من 5 كم/س
EXPLAIN (ANALYZE, BUFFERS)
SELECT b_id, COUNT(*)
FROM silver.position
WHERE speed_kmh > 5
GROUP BY b_id;


-- ============================================================
-- المرحلة الثانية: انشاء الفهارس الثلاثة وفحص احجامها
-- ============================================================
CREATE INDEX IF NOT EXISTS idx_pos_bus_run_ts ON silver.position (b_id, run_no, sim_ts);
CREATE INDEX IF NOT EXISTS idx_pos_geom_utm   ON silver.position USING GIST (ST_Transform(geom, 32637));
CREATE INDEX IF NOT EXISTS idx_pos_speed      ON silver.position (speed_kmh);

-- تحديث احصائيات الجدول لكي يختار مخطط الاستعلام (Query Planner) الفهارس بدقة
ANALYZE silver.position;

SELECT
    indexrelname AS index_name,
    pg_size_pretty(pg_relation_size(indexrelid)) AS index_size
FROM pg_stat_user_indexes
WHERE schemaname = 'silver';


-- ============================================================
-- المرحلة الثالثة: القياس بعد انشاء الفهارس
-- (نفذ كل EXPLAIN مرة للاحماء ثم 5 مرات وسجل الوسيط)
-- ============================================================

-- الاستعلام 1 بعد الفهرس (B-Tree)
EXPLAIN (ANALYZE, BUFFERS)
SELECT sim_ts, geom
FROM silver.position
WHERE b_id = (SELECT b_id FROM silver.position LIMIT 1)
  AND run_no = (SELECT run_no FROM silver.position LIMIT 1)
ORDER BY sim_ts;

-- الاستعلام 2 بعد الفهرس (GiST)
EXPLAIN (ANALYZE, BUFFERS)
WITH target_gate AS (
    SELECT geom_utm FROM ref.zone WHERE zone_kind = 'entrance' LIMIT 1
)
SELECT DISTINCT silver.position.b_id
FROM silver.position, target_gate
WHERE ST_DWithin(ST_Transform(silver.position.geom, 32637), target_gate.geom_utm, 200);

-- الاستعلام 3 بعد الفهرس (B-Tree على speed_kmh - لن يفيد غالبا بسبب ضعف الانتقائية)
EXPLAIN (ANALYZE, BUFFERS)
SELECT b_id, COUNT(*)
FROM silver.position
WHERE speed_kmh > 5
GROUP BY b_id;