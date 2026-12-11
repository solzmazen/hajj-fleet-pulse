SELECT date_trunc('minute', s.polled_at) AS minute_bucket,
       MAX(s.active_buses) AS active_buses,
       ROUND((MAX(s.active_buses) * 12.0)::numeric, 1) AS expected_rows_per_min,
    COALESCE(SUM(a.rows_count), 0) AS actual_ingested_rows,
       MAX(s.reports_sent) AS cumulative_reports
FROM raw.sim_status s
LEFT JOIN raw.load_audit a
  ON date_trunc('minute', s.polled_at) = date_trunc('minute', a.batch_ts)
WHERE s.active_buses > 0
GROUP BY 1
ORDER BY 1 ASC
LIMIT 10;


