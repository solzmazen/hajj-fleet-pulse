/*
  هذا الاستعلام يراقب أداء عملية سحب البيانات (Ingestion) كل دقيقة،
  ويعرض عدد الحافلات النشطة ويقارن عدد الصفوف المتوقع وصولها من المحاكي
  بعدد الصفوف المحقونة فعلياً في قاعدة البيانات، مع العدد التراكمي للتقارير
  (لأول 10 دقائق فقط فيها نشاط).
*/
SET search_path TO public, ref, raw, silver, dq, mob, dw;

SELECT
    date_trunc('minute', raw.sim_status.polled_at)               AS minute_bucket,
    MAX(raw.sim_status.active_buses)                             AS active_buses,
    ROUND((MAX(raw.sim_status.active_buses) * 12.0)::numeric, 1) AS expected_rows_per_min,
    COALESCE(SUM(raw.load_audit.row_count), 0)                   AS actual_ingested_rows,
    MAX(raw.sim_status.reports_sent)                             AS cumulative_reports
FROM raw.sim_status
LEFT JOIN raw.load_audit
    ON date_trunc('minute', raw.sim_status.polled_at) = date_trunc('minute', raw.load_audit.batch_ts)
WHERE raw.sim_status.active_buses > 0
GROUP BY date_trunc('minute', raw.sim_status.polled_at)
ORDER BY minute_bucket ASC
LIMIT 10;