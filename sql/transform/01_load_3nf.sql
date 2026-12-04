-- 1. تعبئة الشركات والمكاتب والناقلين وأنواع الخطط والنقل
INSERT INTO ref.company (company_name)
SELECT DISTINCT owner_company_name
FROM ref.plan
WHERE owner_company_name IS NOT NULL
ON CONFLICT DO NOTHING;

INSERT INTO ref.office (office_number, company_id)
SELECT DISTINCT p.owner_office_number, c.company_id
FROM ref.plan p
JOIN ref.company c ON p.owner_company_name = c.company_name
WHERE p.owner_office_number IS NOT NULL
ON CONFLICT DO NOTHING;

INSERT INTO ref.carrier (carrier_name)
SELECT DISTINCT carrier
FROM ref.bus_bridge
WHERE carrier IS NOT NULL
ON CONFLICT DO NOTHING;

INSERT INTO ref.plan_type (plan_type_name)
SELECT DISTINCT plan_type_name
FROM ref.plan
WHERE plan_type_name IS NOT NULL
ON CONFLICT DO NOTHING;

INSERT INTO ref.transport_type (transport_type_name)
SELECT DISTINCT transport_type_name
FROM ref.plan
WHERE transport_type_name IS NOT NULL
ON CONFLICT DO NOTHING;

-- 2. تعبئة جدول المناطق الموحد (بدون تكرار) مع نسخة مترية EPSG:32637
INSERT INTO ref.zone (zone_name, zone_kind, geom, geom_utm)
SELECT DISTINCT ON (get_parking_name)
    get_parking_name,
    'parking',
    ST_GeomFromText(get_parking_geom, 4326),
    ST_Buffer(ST_Transform(ST_GeomFromText(get_parking_geom, 4326), 32637), 50)
FROM ref.plan
WHERE get_parking_name IS NOT NULL AND get_parking_geom IS NOT NULL
ON CONFLICT DO NOTHING;

INSERT INTO ref.zone (zone_name, zone_kind, geom, geom_utm)
SELECT DISTINCT ON (set_parking_name)
    set_parking_name,
    'parking',
    ST_GeomFromText(set_parking_geom, 4326),
    ST_Buffer(ST_Transform(ST_GeomFromText(set_parking_geom, 4326), 32637), 50)
FROM ref.plan
WHERE set_parking_name IS NOT NULL AND set_parking_geom IS NOT NULL
ON CONFLICT DO NOTHING;

INSERT INTO ref.zone (zone_name, zone_kind, geom, geom_utm)
SELECT DISTINCT ON (start_point_name)
    start_point_name,
    'pickup',
    ST_GeomFromText(start_point_geom, 4326),
    ST_Buffer(ST_Transform(ST_GeomFromText(start_point_geom, 4326), 32637), 50)
FROM ref.plan
WHERE start_point_name IS NOT NULL AND start_point_geom IS NOT NULL
ON CONFLICT DO NOTHING;

INSERT INTO ref.zone (zone_name, zone_kind, geom, geom_utm)
SELECT DISTINCT ON (entrance_name)
    entrance_name,
    'entrance',
    ST_GeomFromText(COALESCE(entrance_polygon, entrance_point_geom), 4326),
    ST_Buffer(ST_Transform(ST_GeomFromText(COALESCE(entrance_polygon, entrance_point_geom), 4326), 32637), 50)
FROM ref.plan
WHERE entrance_name IS NOT NULL AND COALESCE(entrance_polygon, entrance_point_geom) IS NOT NULL
ON CONFLICT DO NOTHING;

INSERT INTO ref.zone (zone_name, zone_kind, geom, geom_utm)
SELECT DISTINCT ON (end_point_name)
    end_point_name,
    'dropoff',
    ST_GeomFromText(end_geom, 4326),
    ST_Buffer(ST_Transform(ST_GeomFromText(end_geom, 4326), 32637), 50)
FROM ref.plan
WHERE end_point_name IS NOT NULL AND end_geom IS NOT NULL
ON CONFLICT DO NOTHING;

-- 3. تعبئة جدول الخطط المطبّع
INSERT INTO ref.plan_3nf (
    plan_id, office_number, plan_type_id, transport_type_id,
    period, number_of_buses, allocated_haj, path_geom, internal_path
)
SELECT
    p.plan_id,
    p.owner_office_number,
    pt.plan_type_id,
    tt.transport_type_id,
    p.period,
    p.number_of_buses,
    p.allocated_haj,
    CASE WHEN p.path_geom IS NOT NULL THEN ST_GeomFromText(p.path_geom, 4326) END,
    CASE WHEN p.internal_path IS NOT NULL THEN ST_GeomFromText(p.internal_path, 4326) END
FROM ref.plan p
LEFT JOIN ref.plan_type pt      ON p.plan_type_name = pt.plan_type_name
LEFT JOIN ref.transport_type tt ON p.transport_type_name = tt.transport_type_name
ON CONFLICT DO NOTHING;

-- 4. ربط كل خطة بمناطقها الخمسة (ref.plan_zone)
INSERT INTO ref.plan_zone (plan_id, zone_id, role)
SELECT p.plan_id, z.zone_id, 'get_parking'
FROM ref.plan p
JOIN ref.zone z ON p.get_parking_name = z.zone_name AND z.zone_kind = 'parking'
ON CONFLICT DO NOTHING;

INSERT INTO ref.plan_zone (plan_id, zone_id, role)
SELECT p.plan_id, z.zone_id, 'set_parking'
FROM ref.plan p
JOIN ref.zone z ON p.set_parking_name = z.zone_name AND z.zone_kind = 'parking'
ON CONFLICT DO NOTHING;

INSERT INTO ref.plan_zone (plan_id, zone_id, role)
SELECT p.plan_id, z.zone_id, 'pickup'
FROM ref.plan p
JOIN ref.zone z ON p.start_point_name = z.zone_name AND z.zone_kind = 'pickup'
ON CONFLICT DO NOTHING;

INSERT INTO ref.plan_zone (plan_id, zone_id, role)
SELECT p.plan_id, z.zone_id, 'entrance'
FROM ref.plan p
JOIN ref.zone z ON p.entrance_name = z.zone_name AND z.zone_kind = 'entrance'
ON CONFLICT DO NOTHING;

INSERT INTO ref.plan_zone (plan_id, zone_id, role)
SELECT p.plan_id, z.zone_id, 'dropoff'
FROM ref.plan p
JOIN ref.zone z ON p.end_point_name = z.zone_name AND z.zone_kind = 'dropoff'
ON CONFLICT DO NOTHING;

-- 5. تعبئة جدول الحافلات المطبّع وربطها بالخطط
INSERT INTO ref.bus_3nf (b_id, bus_id, plate, seats, category, carrier_id)
SELECT
    b.b_id,
    b.bus_id,
    b.plate,
    b.seats,
    b.category,
    c.carrier_id
FROM ref.bus_bridge b
LEFT JOIN ref.carrier c ON b.carrier = c.carrier_name
ON CONFLICT DO NOTHING;

INSERT INTO ref.bus_plan (b_id, plan_id, trips)
SELECT b.b_id, b.plan_id, COALESCE(b.trips, 1)
FROM ref.bus_bridge b
JOIN ref.plan_3nf p ON b.plan_id = p.plan_id
ON CONFLICT DO NOTHING;