SELECT date_trunc('minute', polled_at) AS minute_bucket,
       MAX(active_buses) AS active_buses,
       ROUND((MAX(active_buses) * 12.0)::numeric, 1) AS expected_rows_per_min,
       MAX(reports_sent) AS cumulative_reports
FROM raw.sim_status
GROUP BY 1
ORDER BY 1 DESC
LIMIT 15;