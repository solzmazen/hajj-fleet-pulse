INSERT INTO ref.company (company_name)
SELECT DISTINCT owner_company_name FROM ref.plan WHERE owner_company_name IS NOT NULL
ON CONFLICT DO NOTHING;

INSERT INTO ref.office (company_id, office_number)
SELECT DISTINCT c.company_id, NULLIF(btrim(p.owner_office_number), '')::int
FROM ref.plan p
JOIN ref.company c ON p.owner_company_name = c.company_name
WHERE NULLIF(btrim(p.owner_office_number), '') IS NOT NULL
ON CONFLICT DO NOTHING;

INSERT INTO ref.carrier (carrier_name)
SELECT DISTINCT btrim(carrier_name_en) FROM ref.bus WHERE NULLIF(btrim(carrier_name_en), '') IS NOT NULL
ON CONFLICT DO NOTHING;

INSERT INTO ref.plan_type (plan_type_name)
SELECT DISTINCT plan_type_name FROM ref.plan WHERE plan_type_name IS NOT NULL
ON CONFLICT DO NOTHING;

INSERT INTO ref.transport_type (transport_type_name)
SELECT DISTINCT transport_type_name FROM ref.plan WHERE transport_type_name IS NOT NULL
ON CONFLICT DO NOTHING;

INSERT INTO ref.plan_3nf (plan_id, company_id, office_number, plan_type_id, transport_type_id)
SELECT p.plan_id, c.company_id, NULLIF(btrim(p.owner_office_number), '')::int, pt.plan_type_id, tt.transport_type_id
FROM ref.plan p
LEFT JOIN ref.company c ON p.owner_company_name = c.company_name
LEFT JOIN ref.plan_type pt ON p.plan_type_name = pt.plan_type_name
LEFT JOIN ref.transport_type tt ON p.transport_type_name = tt.transport_type_name
ON CONFLICT DO NOTHING;

-- استخراج المناطق وتوحيدها بدون تكرار
WITH raw_zones AS (
    SELECT plan_id, 'pickup' AS role, ST_GeomFromText(btrim(start_point_geom), 4326) AS geom
    FROM ref.plan WHERE btrim(COALESCE(start_point_geom, '')) <> ''
    UNION ALL
    SELECT plan_id, 'entrance', ST_GeomFromText(btrim(COALESCE(NULLIF(btrim(entrance_polygon), ''), entrance_point_geom)), 4326)
    FROM ref.plan WHERE btrim(COALESCE(NULLIF(btrim(entrance_polygon), ''), entrance_point_geom, '')) <> ''
    UNION ALL
    SELECT plan_id, 'dropoff', ST_GeomFromText(btrim(end_geom), 4326)
    FROM ref.plan WHERE btrim(COALESCE(end_geom, '')) <> ''
    UNION ALL
    SELECT plan_id, 'get_parking', ST_GeomFromText(btrim(get_parking_geom), 4326)
    FROM ref.plan WHERE btrim(COALESCE(get_parking_geom, '')) <> ''
    UNION ALL
    SELECT plan_id, 'set_parking', ST_GeomFromText(btrim(set_parking_geom), 4326)
    FROM ref.plan WHERE btrim(COALESCE(set_parking_geom, '')) <> ''
)
INSERT INTO ref.zone (zone_kind, geom, geom_utm)
SELECT DISTINCT role, geom, ST_Transform(geom, 32637)
FROM raw_zones rz
WHERE NOT EXISTS (
    SELECT 1 FROM ref.zone z WHERE z.zone_kind = rz.role AND ST_AsBinary(z.geom) = ST_AsBinary(rz.geom)
);

WITH raw_zones AS (
    SELECT plan_id, 'pickup' AS role, ST_GeomFromText(btrim(start_point_geom), 4326) AS geom
    FROM ref.plan WHERE btrim(COALESCE(start_point_geom, '')) <> ''
    UNION ALL
    SELECT plan_id, 'entrance', ST_GeomFromText(btrim(COALESCE(NULLIF(btrim(entrance_polygon), ''), entrance_point_geom)), 4326)
    FROM ref.plan WHERE btrim(COALESCE(NULLIF(btrim(entrance_polygon), ''), entrance_point_geom, '')) <> ''
    UNION ALL
    SELECT plan_id, 'dropoff', ST_GeomFromText(btrim(end_geom), 4326)
    FROM ref.plan WHERE btrim(COALESCE(end_geom, '')) <> ''
    UNION ALL
    SELECT plan_id, 'get_parking', ST_GeomFromText(btrim(get_parking_geom), 4326)
    FROM ref.plan WHERE btrim(COALESCE(get_parking_geom, '')) <> ''
    UNION ALL
    SELECT plan_id, 'set_parking', ST_GeomFromText(btrim(set_parking_geom), 4326)
    FROM ref.plan WHERE btrim(COALESCE(set_parking_geom, '')) <> ''
)
INSERT INTO ref.plan_zone (plan_id, zone_id, role)
SELECT DISTINCT rz.plan_id, z.zone_id, rz.role
FROM raw_zones rz
JOIN ref.zone z ON rz.role = z.zone_kind AND ST_AsBinary(rz.geom) = ST_AsBinary(z.geom)
ON CONFLICT DO NOTHING;

INSERT INTO ref.bus_3nf (b_id, plate, category, seats, carrier_id)
SELECT b.bus_id::int, b.plate, b.category, b.seats, c.carrier_id
FROM ref.bus b
LEFT JOIN ref.carrier c ON btrim(b.carrier_name_en) = c.carrier_name
WHERE b.bus_id ~ '^\d+$'
ON CONFLICT DO NOTHING;

INSERT INTO ref.bus_3nf (b_id)
SELECT DISTINCT b_id::int FROM ref.bus_bridge WHERE b_id IS NOT NULL
ON CONFLICT DO NOTHING;

INSERT INTO ref.bus_plan (b_id, plan_id)
SELECT DISTINCT b_id::int, plan_id FROM ref.bus_bridge
WHERE b_id::int IN (SELECT b_id FROM ref.bus_3nf) AND plan_id IN (SELECT plan_id FROM ref.plan_3nf)
ON CONFLICT DO NOTHING;