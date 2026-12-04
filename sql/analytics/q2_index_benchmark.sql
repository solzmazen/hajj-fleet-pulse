DROP INDEX IF EXISTS silver.idx_pos_bus_run_ts;
DROP INDEX IF EXISTS silver.idx_pos_geom_utm;
DROP INDEX IF EXISTS silver.idx_pos_speed;

-- 1) BEFORE INDEXES (Inside Transaction for true Seq Scan)
BEGIN;
ALTER TABLE silver.position DROP CONSTRAINT IF EXISTS position_b_id_run_no_sim_ts_key;

\echo '=== BEFORE INDEXES: Q1 (Bus Trajectory Lookup) ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT sim_ts, geom FROM silver.position WHERE b_id = 100232 AND run_no = 1 ORDER BY sim_ts;

\echo '=== BEFORE INDEXES: Q2 (Spatial Proximity 200m to Entrances) ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT DISTINCT p.b_id
FROM silver.position p
JOIN ref.zone z ON z.zone_kind = 'entrance'
WHERE ST_DWithin(ST_Transform(p.geom, 32637), z.geom_utm, 200);

\echo '=== BEFORE INDEXES: Q3 (Low-Selectivity Speed Filter > 5 km/h) ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT b_id, COUNT(*) FROM silver.position WHERE speed_kmh > 5 GROUP BY b_id;
ROLLBACK;

-- 2) CREATE INDEXES & MEASURE BUILD TIME + SIZE
\timing on
CREATE INDEX idx_pos_bus_run_ts ON silver.position (b_id, run_no, sim_ts);
CREATE INDEX idx_pos_geom_utm ON silver.position USING GIST (ST_Transform(geom, 32637));
CREATE INDEX idx_pos_speed ON silver.position (speed_kmh);
\timing off

SELECT indexrelname AS index_name, pg_size_pretty(pg_relation_size(indexrelid)) AS index_size
FROM pg_stat_user_indexes WHERE schemaname = 'silver';

-- 3) AFTER INDEXES (Warm-up + Median of 5 Runs)
DO $$
DECLARE
    t0 timestamptz;
    q1_times numeric[] := '{}';
    q2_times numeric[] := '{}';
    q3_times numeric[] := '{}';
    i int;
BEGIN
    PERFORM sim_ts, geom FROM silver.position WHERE b_id = 100232 AND run_no = 1 ORDER BY sim_ts;
    PERFORM DISTINCT p.b_id FROM silver.position p JOIN ref.zone z ON z.zone_kind = 'entrance'
    WHERE ST_DWithin(ST_Transform(p.geom, 32637), z.geom_utm, 200);
    PERFORM b_id, COUNT(*) FROM silver.position WHERE speed_kmh > 5 GROUP BY b_id;

    FOR i IN 1..5 LOOP
        t0 := clock_timestamp();
        PERFORM sim_ts, geom FROM silver.position WHERE b_id = 100232 AND run_no = 1 ORDER BY sim_ts;
        q1_times := array_append(q1_times, EXTRACT(EPOCH FROM (clock_timestamp() - t0)) * 1000);

        t0 := clock_timestamp();
        PERFORM DISTINCT p.b_id FROM silver.position p JOIN ref.zone z ON z.zone_kind = 'entrance'
        WHERE ST_DWithin(ST_Transform(p.geom, 32637), z.geom_utm, 200);
        q2_times := array_append(q2_times, EXTRACT(EPOCH FROM (clock_timestamp() - t0)) * 1000);

        t0 := clock_timestamp();
        PERFORM b_id, COUNT(*) FROM silver.position WHERE speed_kmh > 5 GROUP BY b_id;
        q3_times := array_append(q3_times, EXTRACT(EPOCH FROM (clock_timestamp() - t0)) * 1000);
    END LOOP;

    RAISE NOTICE 'Q1 (B-Tree) 5 runs (ms): % | Median: % ms', q1_times, (SELECT unnest(q1_times) ORDER BY 1 OFFSET 2 LIMIT 1);
    RAISE NOTICE 'Q2 (GiST)   5 runs (ms): % | Median: % ms', q2_times, (SELECT unnest(q2_times) ORDER BY 1 OFFSET 2 LIMIT 1);
    RAISE NOTICE 'Q3 (Speed)  5 runs (ms): % | Median: % ms', q3_times, (SELECT unnest(q3_times) ORDER BY 1 OFFSET 2 LIMIT 1);
END $$;
OUNT(*)
FROM silver.position
WHERE speed_kmh > 5
GROUP BY b_id;