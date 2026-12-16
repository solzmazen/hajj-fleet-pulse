CREATE EXTENSION IF NOT EXISTS postgis;
CREATE EXTENSION IF NOT EXISTS mobilitydb CASCADE;
SET search_path TO public, ref, raw, silver, dq, mob, dw;

-- ------------------------------------------------------------
-- [1] الشركات
-- ------------------------------------------------------------
INSERT INTO ref.company (company_name)
SELECT DISTINCT btrim(owner_company_name)
FROM   ref.plan
WHERE  NULLIF(btrim(owner_company_name), '') IS NOT NULL
ON CONFLICT DO NOTHING;


-- ------------------------------------------------------------
-- [2] المكاتب (رقم الشركة + رقم المكتب)
-- ------------------------------------------------------------
INSERT INTO ref.office (company_id, office_number)
SELECT DISTINCT
       ref.company.company_id,
       btrim(ref.plan.owner_office_number)::int
FROM   ref.plan
JOIN   ref.company
       ON ref.company.company_name = btrim(ref.plan.owner_company_name)
WHERE  NULLIF(btrim(ref.plan.owner_office_number), '') IS NOT NULL
ON CONFLICT DO NOTHING;


-- ------------------------------------------------------------
-- [3] الناقلون
-- ------------------------------------------------------------
INSERT INTO ref.carrier (carrier_name)
SELECT DISTINCT btrim(carrier_name_en)
FROM   ref.bus
WHERE  NULLIF(btrim(carrier_name_en), '') IS NOT NULL
ON CONFLICT DO NOTHING;


-- ------------------------------------------------------------
-- [4] انواع الخطط
-- ------------------------------------------------------------
INSERT INTO ref.plan_type (plan_type_name)
SELECT DISTINCT btrim(plan_type_name)
FROM   ref.plan
WHERE  NULLIF(btrim(plan_type_name), '') IS NOT NULL
ON CONFLICT DO NOTHING;


-- ------------------------------------------------------------
-- [5] انواع النقل
-- ------------------------------------------------------------
INSERT INTO ref.transport_type (transport_type_name)
SELECT DISTINCT btrim(transport_type_name)
FROM   ref.plan
WHERE  NULLIF(btrim(transport_type_name), '') IS NOT NULL
ON CONFLICT DO NOTHING;


-- ------------------------------------------------------------
-- [6] الخطط (مفاتيح بدل النصوص)
-- ------------------------------------------------------------
INSERT INTO ref.plan_3nf
       (plan_id, company_id, office_number, plan_type_id, transport_type_id)
SELECT ref.plan.plan_id,
       ref.company.company_id,
       NULLIF(btrim(ref.plan.owner_office_number), '')::int,
       ref.plan_type.plan_type_id,
       ref.transport_type.transport_type_id
FROM   ref.plan
LEFT JOIN ref.company
       ON ref.company.company_name = btrim(ref.plan.owner_company_name)
LEFT JOIN ref.plan_type
       ON ref.plan_type.plan_type_name = btrim(ref.plan.plan_type_name)
LEFT JOIN ref.transport_type
       ON ref.transport_type.transport_type_name = btrim(ref.plan.transport_type_name)
ON CONFLICT DO NOTHING;


-- ------------------------------------------------------------
-- [7] جدول مؤقت: مناطق كل الخطط (نحذفه بعد الخطوة 9)
--     الاعمدة: الخطة - نوع المنطقة - الشكل
-- ------------------------------------------------------------
DROP TABLE IF EXISTS tmp_zone;

CREATE TEMP TABLE tmp_zone AS
SELECT plan_id, 'pickup'::text AS zone_role,
       ST_GeomFromText(btrim(start_point_geom), 4326) AS geom
FROM   ref.plan
WHERE  NULLIF(btrim(start_point_geom), '') IS NOT NULL
UNION ALL   -- البوابة: البوليقون اولاً، وإذا فاضي النقطة
SELECT plan_id, 'entrance',
       ST_GeomFromText(COALESCE(NULLIF(btrim(entrance_polygon), ''),
                                NULLIF(btrim(entrance_point_geom), '')), 4326)
FROM   ref.plan
WHERE  COALESCE(NULLIF(btrim(entrance_polygon), ''),
                NULLIF(btrim(entrance_point_geom), '')) IS NOT NULL
UNION ALL   -- النزول
SELECT plan_id, 'dropoff',
       ST_GeomFromText(btrim(end_geom), 4326)
FROM   ref.plan
WHERE  NULLIF(btrim(end_geom), '') IS NOT NULL
UNION ALL   -- موقف الانطلاق
SELECT plan_id, 'get_parking',
       ST_GeomFromText(btrim(get_parking_geom), 4326)
FROM   ref.plan
WHERE  NULLIF(btrim(get_parking_geom), '') IS NOT NULL
UNION ALL   -- موقف العودة
SELECT plan_id, 'set_parking',
       ST_GeomFromText(btrim(set_parking_geom), 4326)
FROM   ref.plan
WHERE  NULLIF(btrim(set_parking_geom), '') IS NOT NULL;


-- ------------------------------------------------------------
-- [8] المناطق بدون تكرار
--     النزول والمواقف: نضيف دائرة 50م حول المنتصف
--     (نقطة التوقف احياناً تطلع برا البوليقون)
-- ------------------------------------------------------------
INSERT INTO ref.zone (zone_kind, geom, geom_utm)
SELECT DISTINCT ON (tmp_zone.zone_role, ST_AsBinary(tmp_zone.geom))
       tmp_zone.zone_role,
       tmp_zone.geom,
       CASE
         WHEN tmp_zone.zone_role IN ('dropoff', 'get_parking', 'set_parking')
         THEN ST_Union(
                ST_Transform(tmp_zone.geom, 32637),
                ST_Buffer(ST_Centroid(ST_Transform(tmp_zone.geom, 32637)), 50))
         ELSE ST_Transform(tmp_zone.geom, 32637)
       END
FROM   tmp_zone
WHERE  NOT EXISTS (
         SELECT 1
         FROM   ref.zone
         WHERE  ref.zone.zone_kind = tmp_zone.zone_role
           AND  ST_AsBinary(ref.zone.geom) = ST_AsBinary(tmp_zone.geom)
       );


-- ------------------------------------------------------------
-- [9] ربط الخطة بمناطقها
-- ------------------------------------------------------------
INSERT INTO ref.plan_zone (plan_id, zone_id, role)
SELECT DISTINCT
       tmp_zone.plan_id,
       ref.zone.zone_id,
       tmp_zone.zone_role
FROM   tmp_zone
JOIN   ref.zone
       ON  ref.zone.zone_kind = tmp_zone.zone_role
       AND ST_AsBinary(ref.zone.geom) = ST_AsBinary(tmp_zone.geom)
ON CONFLICT DO NOTHING;


DROP TABLE tmp_zone;


-- ------------------------------------------------------------
-- [10] الباصات من buses.csv (نتجاهل اي bus_id مو رقم)
-- ------------------------------------------------------------
INSERT INTO ref.bus_3nf (b_id, plate, category, seats, carrier_id)
SELECT ref.bus.bus_id::int,
       ref.bus.plate,
       ref.bus.category,
       ref.bus.seats,
       ref.carrier.carrier_id
FROM   ref.bus
LEFT JOIN ref.carrier
       ON ref.carrier.carrier_name = btrim(ref.bus.carrier_name_en)
WHERE  ref.bus.bus_id ~ '^[0-9]+$'
ON CONFLICT DO NOTHING;


-- ------------------------------------------------------------
-- [11] باصات موجودة في /buses وغير موجودة في CSV (رقمها فقط)
-- ------------------------------------------------------------
INSERT INTO ref.bus_3nf (b_id)
SELECT b_id
FROM   ref.bus_bridge
ON CONFLICT DO NOTHING;


-- ------------------------------------------------------------
-- [12] ربط الباص بخطته
-- ------------------------------------------------------------
INSERT INTO ref.bus_plan (b_id, plan_id)
SELECT b_id, plan_id
FROM   ref.bus_bridge
WHERE  plan_id IN (SELECT plan_id FROM ref.plan_3nf)
ON CONFLICT DO NOTHING;

-- ------------------------------------------------------------
-- فحص سريع: عدد الصفوف (plan_3nf المتوقع 57)
-- ------------------------------------------------------------
SELECT 'company'   AS table_name, count(*) FROM ref.company
UNION ALL SELECT 'office',    count(*) FROM ref.office
UNION ALL SELECT 'carrier',   count(*) FROM ref.carrier
UNION ALL SELECT 'plan_3nf',  count(*) FROM ref.plan_3nf
UNION ALL SELECT 'zone',      count(*) FROM ref.zone
UNION ALL SELECT 'plan_zone', count(*) FROM ref.plan_zone
UNION ALL SELECT 'bus_3nf',   count(*) FROM ref.bus_3nf
UNION ALL SELECT 'bus_plan',  count(*) FROM ref.bus_plan;