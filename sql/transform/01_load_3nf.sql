CREATE TABLE IF NOT EXISTS ref.company (
    company_id int PRIMARY KEY,
    company_name text UNIQUE NOT NULL
);

CREATE TABLE IF NOT EXISTS ref.office (
    company_id int REFERENCES ref.company(company_id),
    office_number int NOT NULL,
    PRIMARY KEY (company_id, office_number)
);

CREATE TABLE IF NOT EXISTS ref.carrier (
    carrier_id int PRIMARY KEY,
    carrier_name text NOT NULL
);

CREATE TABLE IF NOT EXISTS ref.plan_type (
    plan_type_id int PRIMARY KEY,
    plan_type_name text UNIQUE NOT NULL
);

CREATE TABLE IF NOT EXISTS ref.transport_type (
    transport_type_id int PRIMARY KEY,
    transport_type_name text UNIQUE NOT NULL
);

CREATE TABLE IF NOT EXISTS ref.plan_3nf (
    plan_id text PRIMARY KEY,
    plan_type_id int REFERENCES ref.plan_type(plan_type_id),
    transport_type_id int REFERENCES ref.transport_type(transport_type_id),
    company_id int,
    office_number int,
    carrier_id int REFERENCES ref.carrier(carrier_id),
    timing_start_at time,
    timing_end_at time,
    FOREIGN KEY (company_id, office_number) REFERENCES ref.office(company_id, office_number)
);

CREATE TABLE IF NOT EXISTS ref.zone (
    zone_id serial PRIMARY KEY,
    zone_kind text NOT NULL,
    zone_name text,
    geom geometry(Geometry, 4326) NOT NULL,
    geom_utm geometry(Geometry, 32637) NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_ref_zone_utm ON ref.zone USING GIST (geom_utm);

CREATE TABLE IF NOT EXISTS ref.plan_zone (
    plan_id text REFERENCES ref.plan_3nf(plan_id),
    zone_id int REFERENCES ref.zone(zone_id),
    role text NOT NULL,
    PRIMARY KEY (plan_id, zone_id, role)
);

CREATE TABLE IF NOT EXISTS ref.bus_3nf (
    b_id int PRIMARY KEY,
    plate text,
    category text,
    seats int,
    carrier_id int REFERENCES ref.carrier(carrier_id)
);

CREATE TABLE IF NOT EXISTS ref.bus_plan (
    b_id int REFERENCES ref.bus_3nf(b_id),
    plan_id text REFERENCES ref.plan_3nf(plan_id),
    PRIMARY KEY (b_id, plan_id)
);

WITH distinct_companies AS (
    SELECT DISTINCT owner_company_name AS company_name
    FROM ref.plan WHERE owner_company_name IS NOT NULL
)
INSERT INTO ref.company (company_id, company_name)
SELECT COALESCE((SELECT MAX(company_id) FROM ref.company), 0) + ROW_NUMBER() OVER (ORDER BY company_name),
       company_name
FROM distinct_companies
WHERE company_name NOT IN (SELECT company_name FROM ref.company)
ON CONFLICT DO NOTHING;

INSERT INTO ref.office (company_id, office_number)
SELECT DISTINCT c.company_id, NULLIF(btrim(p.owner_office_number), '')::int
FROM ref.plan p
JOIN ref.company c ON p.owner_company_name = c.company_name
WHERE NULLIF(btrim(p.owner_office_number), '') IS NOT NULL
ON CONFLICT DO NOTHING;

WITH distinct_carriers AS (
    SELECT DISTINCT carrier_name_en AS carrier_name
    FROM ref.bus WHERE carrier_name_en IS NOT NULL AND btrim(carrier_name_en) <> ''
)
INSERT INTO ref.carrier (carrier_id, carrier_name)
SELECT COALESCE((SELECT MAX(carrier_id) FROM ref.carrier), 0) + ROW_NUMBER() OVER (ORDER BY carrier_name),
       carrier_name
FROM distinct_carriers
WHERE carrier_name NOT IN (SELECT carrier_name FROM ref.carrier)
ON CONFLICT DO NOTHING;

WITH distinct_pt AS (
    SELECT DISTINCT plan_type_name FROM ref.plan WHERE plan_type_name IS NOT NULL
)
INSERT INTO ref.plan_type (plan_type_id, plan_type_name)
SELECT COALESCE((SELECT MAX(plan_type_id) FROM ref.plan_type), 0) + ROW_NUMBER() OVER (ORDER BY plan_type_name),
       plan_type_name
FROM distinct_pt
WHERE plan_type_name NOT IN (SELECT plan_type_name FROM ref.plan_type)
ON CONFLICT DO NOTHING;

WITH distinct_tt AS (
    SELECT DISTINCT transport_type_name FROM ref.plan WHERE transport_type_name IS NOT NULL
)
INSERT INTO ref.transport_type (transport_type_id, transport_type_name)
SELECT COALESCE((SELECT MAX(transport_type_id) FROM ref.transport_type), 0) + ROW_NUMBER() OVER (ORDER BY transport_type_name),
       transport_type_name
FROM distinct_tt
WHERE transport_type_name NOT IN (SELECT transport_type_name FROM ref.transport_type)
ON CONFLICT DO NOTHING;

INSERT INTO ref.plan_3nf (plan_id, plan_type_id, transport_type_id, company_id, office_number, timing_start_at, timing_end_at)
SELECT p.plan_id, pt.plan_type_id, tt.transport_type_id, c.company_id, NULLIF(btrim(p.owner_office_number), '')::int,
       p.timing_start_at, p.timing_end_at
FROM ref.plan p
LEFT JOIN ref.plan_type pt ON p.plan_type_name = pt.plan_type_name
LEFT JOIN ref.transport_type tt ON p.transport_type_name = tt.transport_type_name
LEFT JOIN ref.company c ON p.owner_company_name = c.company_name
ON CONFLICT (plan_id) DO NOTHING;

WITH raw_zones AS (
    SELECT plan_id, 'pickup' AS role, start_point_name AS zone_name, ST_GeomFromText(btrim(start_point_geom), 4326) AS geom
    FROM ref.plan WHERE btrim(COALESCE(start_point_geom, '')) <> ''
    UNION ALL
    SELECT plan_id, 'entrance', entrance_name, ST_GeomFromText(btrim(COALESCE(NULLIF(btrim(entrance_polygon), ''), entrance_point_geom)), 4326)
    FROM ref.plan WHERE btrim(COALESCE(NULLIF(btrim(entrance_polygon), ''), entrance_point_geom, '')) <> ''
    UNION ALL
    SELECT plan_id, 'dropoff', end_point_name, ST_GeomFromText(btrim(end_geom), 4326)
    FROM ref.plan WHERE btrim(COALESCE(end_geom, '')) <> ''
    UNION ALL
    SELECT plan_id, 'get_parking', get_parking_name, ST_GeomFromText(btrim(get_parking_geom), 4326)
    FROM ref.plan WHERE btrim(COALESCE(get_parking_geom, '')) <> ''
    UNION ALL
    SELECT plan_id, 'set_parking', set_parking_name, ST_GeomFromText(btrim(set_parking_geom), 4326)
    FROM ref.plan WHERE btrim(COALESCE(set_parking_geom, '')) <> ''
),
dedup_zones AS (
    SELECT DISTINCT ON (role, ST_AsBinary(geom)) role AS zone_kind, zone_name, geom
    FROM raw_zones
)
INSERT INTO ref.zone (zone_kind, zone_name, geom, geom_utm)
SELECT zone_kind, zone_name, geom, ST_Transform(geom, 32637)
FROM dedup_zones
WHERE NOT EXISTS (
    SELECT 1 FROM ref.zone z WHERE z.zone_kind = dedup_zones.zone_kind AND ST_AsBinary(z.geom) = ST_AsBinary(dedup_zones.geom)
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
LEFT JOIN ref.carrier c ON b.carrier_name_en = c.carrier_name
WHERE b.bus_id ~ '^\d+$'
ON CONFLICT (b_id) DO NOTHING;

INSERT INTO ref.bus_3nf (b_id)
SELECT DISTINCT b_id::int FROM ref.bus_bridge
WHERE b_id IS NOT NULL
ON CONFLICT (b_id) DO NOTHING;

INSERT INTO ref.bus_plan (b_id, plan_id)
SELECT DISTINCT b_id::int, plan_id FROM ref.bus_bridge
WHERE b_id::int IN (SELECT b_id FROM ref.bus_3nf) AND plan_id IN (SELECT plan_id FROM ref.plan_3nf)
ON CONFLICT DO NOTHING;