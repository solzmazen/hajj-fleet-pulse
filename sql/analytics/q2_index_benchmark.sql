-- ==========================================
-- 1. BEFORE INDEX (إجبار PostgreSQL على Seq Scan)
-- شغّل هذا السطرين مرة وحدة أولاً
-- ==========================================

SET search_path TO public, ref, raw, silver, dq, mob, dw;

SET enable_indexscan = off;
SET enable_bitmapscan = off;

-- Query A (Before): شغّله 5 مرات وخذ الوسيط (الرقم الثالث)
EXPLAIN (ANALYZE, BUFFERS)
SELECT *
FROM silver.position
WHERE b_id = 100005 AND run_no = 4
ORDER BY sim_ts;

-- Query B (Before): شغّله 5 مرات وخذ الوسيط
EXPLAIN (ANALYZE, BUFFERS)
SELECT *
FROM silver.position
WHERE ST_DWithin(ST_Transform(geom, 32637), ST_SetSRID(ST_MakePoint(590000, 2368000), 32637), 200);

-- Query C (Before): شغّله 5 مرات وخذ الوسيط
EXPLAIN (ANALYZE, BUFFERS)
SELECT b_id, COUNT(*)
FROM silver.position
WHERE speed_kmh > 5
GROUP BY b_id;

-- ==========================================
-- 2. RESET & CREATE INDEXES (تفعيل الفهارس وبناؤها)
-- شغّل هذا الجزء مرة وحدة بعد ما تخلّص قياس Before
-- ==========================================
RESET enable_indexscan;
RESET enable_bitmapscan;


--  Query A عنده فهرس أصلاً (position_b_id_run_no_sim_ts_key)
CREATE INDEX IF NOT EXISTS idx_pos_geom_utm ON silver.position USING GIST (ST_Transform(geom, 32637));
CREATE INDEX IF NOT EXISTS idx_pos_speed ON silver.position (speed_kmh) WHERE speed_kmh > 5;
ANALYZE silver.position;

-- ==========================================
-- 3. AFTER INDEX (القياس بعد الفهارس)
-- شغّل كل استعلام 5 مرات وخذ الوسيط
-- ==========================================
-- Query A (After):
EXPLAIN (ANALYZE, BUFFERS)
SELECT *
FROM silver.position
WHERE b_id = 100005 AND run_no = 4
ORDER BY sim_ts;

-- Query B (After):
EXPLAIN (ANALYZE, BUFFERS)
SELECT *
FROM silver.position
WHERE ST_DWithin(ST_Transform(geom, 32637), ST_SetSRID(ST_MakePoint(590000, 2368000), 32637), 200);

-- Query C (After):
EXPLAIN (ANALYZE, BUFFERS)
SELECT b_id, COUNT(*)
FROM silver.position
WHERE speed_kmh > 5
GROUP BY b_id;



-- for gets some info to report
SELECT indexrelname, pg_size_pretty(pg_relation_size(indexrelid)) AS size
FROM pg_stat_user_indexes
WHERE schemaname = 'silver' AND relname = 'position';