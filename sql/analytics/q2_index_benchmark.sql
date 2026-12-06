BEGIN;
ALTER TABLE silver.position DROP CONSTRAINT IF EXISTS position_b_id_run_no_sim_ts_key;

-- قبل الفهارس
EXPLAIN (ANALYZE, BUFFERS)
SELECT sim_ts, geom FROM silver.position WHERE b_id = (SELECT b_id FROM silver.position LIMIT 1) AND run_no = 1 ORDER BY sim_ts;

EXPLAIN (ANALYZE, BUFFERS)
WITH gate AS (SELECT geom_utm FROM ref.zone WHERE zone_kind = 'entrance' LIMIT 1)
SELECT DISTINCT p.b_id FROM silver.position p, gate g
WHERE ST_DWithin(ST_Transform(p.geom, 32637), g.geom_utm, 200);

EXPLAIN (ANALYZE, BUFFERS)
SELECT b_id, COUNT(*) FROM silver.position WHERE speed_kmh > 5 GROUP BY b_id;
ROLLBACK;

-- إنشاء الفهارس الثلاثة وحجمها
\timing on
CREATE INDEX IF NOT EXISTS idx_pos_bus_run_ts ON silver.position (b_id, run_no, sim_ts);
CREATE INDEX IF NOT EXISTS idx_pos_geom_utm   ON silver.position USING GIST (ST_Transform(geom, 32637));
CREATE INDEX IF NOT EXISTS idx_pos_speed      ON silver.position (speed_kmh);
\timing off

SELECT indexrelname AS index_name, pg_size_pretty(pg_relation_size(indexrelid)) AS index_size
FROM pg_stat_user_indexes WHERE schemaname = 'silver';

-- بعد الفهارس
EXPLAIN (ANALYZE, BUFFERS)
SELECT sim_ts, geom FROM silver.position WHERE b_id = (SELECT b_id FROM silver.position LIMIT 1) AND run_no = 1 ORDER BY sim_ts;

EXPLAIN (ANALYZE, BUFFERS)
WITH gate AS (SELECT geom_utm FROM ref.zone WHERE zone_kind = 'entrance' LIMIT 1)
SELECT DISTINCT p.b_id FROM silver.position p, gate g
WHERE ST_DWithin(ST_Transform(p.geom, 32637), g.geom_utm, 200);

EXPLAIN (ANALYZE, BUFFERS)
SELECT b_id, COUNT(*) FROM silver.position WHERE speed_kmh > 5 GROUP BY b_id;