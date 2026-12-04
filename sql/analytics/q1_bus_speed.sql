-- 1. View لسرعة ومسافة كل حافلة في كل جولة
CREATE OR REPLACE VIEW dw.bus_speed_summary AS
SELECT
    b_id,
    run_no,
    round((twAvg(speed(traj)) * 3.6)::numeric, 1) AS avg_kmh,
    round((length(traj) / 1000)::numeric, 1)       AS km
FROM mob.bus_run;

-- 2. متوسط السرعة والمسافة لكل خطة واستخراج أبطأ 5 خطط
SELECT
    bp.plan_id,
    c.company_name,
    pt.plan_type_name,
    COUNT(s.b_id) AS active_buses,
    round(AVG(s.avg_kmh), 1) AS plan_avg_kmh,
    round(AVG(s.km), 1)      AS plan_avg_km
FROM dw.bus_speed_summary s
JOIN ref.bus_plan bp       ON s.b_id = bp.b_id
JOIN ref.plan_3nf p        ON bp.plan_id = p.plan_id
LEFT JOIN ref.office o     ON p.office_number = o.office_number
LEFT JOIN ref.company c    ON o.company_id = c.company_id
LEFT JOIN ref.plan_type pt ON p.plan_type_id = pt.plan_type_id
GROUP BY bp.plan_id, c.company_name, pt.plan_type_name
HAVING COUNT(s.b_id) > 0
ORDER BY plan_avg_kmh ASC
LIMIT 5;

-- 3. تفسير سبب بطء أبطأ 5 خطط من خلال توزيع وقت الانتظار (Dwell) في المناطق
WITH slowest_plans AS (
    SELECT bp.plan_id
    FROM dw.bus_speed_summary s
    JOIN ref.bus_plan bp ON s.b_id = bp.b_id
    GROUP BY bp.plan_id
    ORDER BY AVG(s.avg_kmh) ASC
    LIMIT 5
)
SELECT
    bp.plan_id,
    ze.role,
    COUNT(*) AS visits,
    round(AVG(EXTRACT(EPOCH FROM ze.dwell))::numeric, 1) AS avg_dwell_sec,
    round(SUM(EXTRACT(EPOCH FROM ze.dwell))::numeric, 1) AS total_dwell_sec
FROM mob.zone_event ze
JOIN ref.bus_plan bp    ON ze.b_id = bp.b_id
JOIN slowest_plans sp   ON bp.plan_id = sp.plan_id
GROUP BY bp.plan_id, ze.role
ORDER BY bp.plan_id, total_dwell_sec DESC;