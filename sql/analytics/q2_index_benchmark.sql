BEGIN;
ALTER TABLE silver.position DROP CONSTRAINT IF EXISTS position_b_id_run_no_sim_ts_key;

\echo '=== BEFORE INDEXES: Q1 ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT sim_ts, geom FROM silver.position
WHERE b_id = (SELECT b_id FROM silver.position LIMIT 1) AND run_no = 1
ORDER BY sim_ts;

\echo '=== BEFORE INDEXES: Q2 ==='
EXPLAIN (ANALYZE, BUFFERS)
WITH gate AS (
    SELECT geom_utm AS gate_utm
    FROM ref.zone
    WHERE zone_kind = 'entrance'
    ORDER BY zone_id LIMIT 1
)
SELECT DISTINCT p.b_id
FROM silver.position p, gate g
WHERE ST_DWithin(ST_Transform(p.geom, 32637), g.gate_utm, 200);

\echo '=== BEFORE INDEXES: Q3 ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT b_id, COUNT(*) FROM silver.position WHERE speed_kmh > 5 GROUP BY b_id;
ROLLBACK;

\timing on
CREATE INDEX IF NOT EXISTS idx_pos_bus_run_ts ON silver.position (b_id, run_no, sim_ts);
CREATE INDEX IF NOT EXISTS idx_pos_geom_utm ON silver.position USING GIST (ST_Transform(geom, 32637));
CREATE INDEX IF NOT EXISTS idx_pos_speed ON silver.position (speed_kmh);
\timing off

SELECT indexrelname AS index_name, pg_size_pretty(pg_relation_size(indexrelid)) AS index_size
FROM pg_stat_user_indexes WHERE schemaname = 'silver';

\echo '=== AFTER INDEXES: Q1 ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT sim_ts, geom FROM silver.position
WHERE b_id = (SELECT b_id FROM silver.position LIMIT 1) AND run_no = 1
ORDER BY sim_ts;

\echo '=== AFTER INDEXES: Q2 ==='
EXPLAIN (ANALYZE, BUFFERS)
WITH gate AS (
    SELECT geom_utm AS gate_utm
    FROM ref.zone
    WHERE zone_kind = 'entrance'
    ORDER BY zone_id LIMIT 1
)
SELECT DISTINCT p.b_id
FROM silver.position p, gate g
WHERE ST_DWithin(ST_Transform(p.geom, 32637), g.gate_utm, 200);

\echo '=== AFTER INDEXES: Q3 ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT b_id, COUNT(*) FROM silver.position WHERE speed_kmh > 5 GROUP BY b_id;

DO $$
DECLARE
    t0 timestamptz;
    sample_bus int := (SELECT b_id FROM silver.position LIMIT 1);
    q1_times numeric[] := '{}';
    q2_times numeric[] := '{}';
    q3_times numeric[] := '{}';
    i int;
BEGIN
    PERFORM sim_ts, geom FROM silver.position WHERE b_id = sample_bus AND run_no = 1 ORDER BY sim_ts;
    PERFORM DISTINCT p.b_id FROM silver.position p, (SELECT geom_utm AS gate_utm FROM ref.zone WHERE zone_kind = 'entrance' ORDER BY zone_id LIMIT 1) g
    WHERE ST_DWithin(ST_Transform(p.geom, 32637), g.gate_utm, 200);
    PERFORM b_id, COUNT(*) FROM silver.position WHERE speed_kmh > 5 GROUP BY b_id;

    FOR i IN 1..5 LOOP
        t0 := clock_timestamp();
        PERFORM sim_ts, geom FROM silver.position WHERE b_id = sample_bus AND run_no = 1 ORDER BY sim_ts;
        q1_times := array_append(q1_times, EXTRACT(EPOCH FROM (clock_timestamp() - t0)) * 1000);

        t0 := clock_timestamp();
        PERFORM DISTINCT p.b_id FROM silver.position p, (SELECT geom_utm AS gate_utm FROM ref.zone WHERE zone_kind = 'entrance' ORDER BY zone_id LIMIT 1) g
        WHERE ST_DWithin(ST_Transform(p.geom, 32637), g.gate_utm, 200);
        q2_times := array_append(q2_times, EXTRACT(EPOCH FROM (clock_timestamp() - t0)) * 1000);

        t0 := clock_timestamp();
        PERFORM b_id, COUNT(*) FROM silver.position WHERE speed_kmh > 5 GROUP BY b_id;
        q3_times := array_append(q3_times, EXTRACT(EPOCH FROM (clock_timestamp() - t0)) * 1000);
    END LOOP;

    RAISE NOTICE 'Q1 (B-Tree) 5 runs (ms): % | Median: % ms', q1_times, (SELECT unnest(q1_times) ORDER BY 1 OFFSET 2 LIMIT 1);
    RAISE NOTICE 'Q2 (GiST)   5 runs (ms): % | Median: % ms', q2_times, (SELECT unnest(q2_times) ORDER BY 1 OFFSET 2 LIMIT 1);
    RAISE NOTICE 'Q3 (Speed)  5 runs (ms): % | Median: % ms', q3_times, (SELECT unnest(q3_times) ORDER BY 1 OFFSET 2 LIMIT 1);
END $$;