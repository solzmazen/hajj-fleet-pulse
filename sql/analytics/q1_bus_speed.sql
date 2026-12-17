SET search_path TO public, ref, raw, silver, dq, mob, dw;

-- 1. عرض يلخص المسافة ومتوسط السرعة لكل حافلة في كل جولة
CREATE OR REPLACE VIEW dw.bus_speed_summary AS
SELECT
    mob.bus_run.b_id,
    mob.bus_run.run_no,
    ROUND((twAvg(speed(mob.bus_run.traj)) * 3.6)::numeric, 1) AS avg_kmh,
    ROUND((length(mob.bus_run.traj) / 1000.0)::numeric, 1)    AS km
FROM mob.bus_run;

-- 2. متوسط السرعة والمسافة لكل خطة واستخراج ابطا 5 خطط
SELECT
    ref.bus_plan.plan_id,
    ref.company.company_name,
    ref.plan_type.plan_type_name,
    COUNT(dw.bus_speed_summary.b_id)     AS active_buses,
    ROUND(AVG(dw.bus_speed_summary.avg_kmh), 1) AS plan_avg_kmh,
    ROUND(AVG(dw.bus_speed_summary.km), 1)      AS plan_avg_km
FROM dw.bus_speed_summary
JOIN ref.bus_plan       ON dw.bus_speed_summary.b_id = ref.bus_plan.b_id
JOIN ref.plan_3nf       ON ref.bus_plan.plan_id = ref.plan_3nf.plan_id
LEFT JOIN ref.company   ON ref.plan_3nf.company_id = ref.company.company_id
LEFT JOIN ref.plan_type ON ref.plan_3nf.plan_type_id = ref.plan_type.plan_type_id
GROUP BY ref.bus_plan.plan_id, ref.company.company_name, ref.plan_type.plan_type_name
ORDER BY plan_avg_kmh ASC
LIMIT 5;

-- 3. ازمنة الانتظار في المناطق لتفسير بطء ابطا 5 خطط
WITH slowest_plans AS (
    SELECT bp.plan_id
    FROM dw.bus_speed_summary s
    JOIN ref.bus_plan bp ON s.b_id = bp.b_id
    GROUP BY bp.plan_id
    ORDER BY AVG(s.avg_kmh) ASC
    LIMIT 5
)
SELECT DISTINCT ON (z.plan_id)
    z.plan_id,
    z.role AS top_delay_role,
    COUNT(*) AS visits,
    ROUND(AVG(EXTRACT(EPOCH FROM z.dwell))::numeric, 1) AS avg_dwell_sec
FROM mob.zone_event z
JOIN slowest_plans sp ON z.plan_id = sp.plan_id
GROUP BY z.plan_id, z.role
ORDER BY z.plan_id, avg_dwell_sec DESC;