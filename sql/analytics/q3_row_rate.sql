-- التحقق من معدل استقبال السجلات في الدقيقة مقابل (activeBuses / 5)
SELECT
    date_trunc('minute', polled_at) AS minute_bucket,
    MAX(active_buses) AS active_buses,
    ROUND((MAX(active_buses) / 5.0)::numeric, 1) AS expected_rows_per_sec,
    ROUND((MAX(active_buses) * 12.0)::numeric, 1) AS expected_rows_per_min,
    MAX(reports_last_min) AS observed_rows_per_min
FROM raw.sim_status
GROUP BY 1
ORDER BY 1 DESC
LIMIT 15;
