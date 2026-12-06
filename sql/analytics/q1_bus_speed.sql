CREATE OR REPLACE VIEW dw.bus_speed_summary AS
SELECT b_id, run_no,
       ROUND((twAvg(speed(traj)) * 3.6)::numeric, 1) AS avg_kmh,
       ROUND((length(traj) / 1000.0)::numeric, 1)    AS km
FROM mob.bus_run;

-- أبطأ 5 خطط
SELECT bp.plan_id, c.company_name, pt.plan_type_name,
       COUNT(s.b_id) AS active_buses,
       ROUND(AVG(s.avg_kmh), 1) AS plan_avg_kmh,
       ROUND(AVG(s.km), 1)      AS plan_avg_km
FROM dw.bus_speed_summary s
JOIN ref.bus_plan bp       ON s.b_id = bp.b_id
JOIN ref.plan_3nf p        ON bp.plan_id = p.plan_id
LEFT JOIN ref.company c    ON p.company_id = c.company_id
LEFT JOIN ref.plan_type pt ON p.plan_type_id = pt.plan_type_id
GROUP BY 1, 2, 3
ORDER BY plan_avg_kmh ASC
LIMIT 5;

-- أزمنة الانتظار في المناطق لتفسير بطء أبطأ 5 خطط
WITH slowest AS (
    SELECT bp.plan_id
    FROM dw.bus_speed_summary s
    JOIN ref.bus_plan bp ON s.b_id = bp.b_id
    GROUP BY bp.plan_id
    ORDER BY AVG(s.avg_kmh) ASC
    LIMIT 5
)
SELECT ze.plan_id, ze.role, COUNT(*) AS visits,
       ROUND(AVG(EXTRACT(EPOCH FROM ze.dwell))::numeric, 1) AS avg_dwell_sec
FROM mob.zone_event ze
JOIN slowest sl ON ze.plan_id = sl.plan_id
GROUP BY 1, 2
ORDER BY ze.plan_id, avg_dwell_sec DESC;