-- ==========================================
-- 2. NORMALIZED 3NF REFERENCE LAYER (Populated by 01_load_3nf.sql)
-- ==========================================

-- Lookup table storing unique Hajj service operating companies (eliminates text duplication).
CREATE TABLE IF NOT EXISTS ref.company (
    company_id   serial PRIMARY KEY,
    company_name text NOT NULL UNIQUE
);

-- Lookup table storing field service offices uniquely identified by their parent company and office number.
CREATE TABLE IF NOT EXISTS ref.office (
    company_id    int REFERENCES ref.company(company_id),
    office_number int NOT NULL,
    PRIMARY KEY (company_id, office_number)
);

-- Lookup table storing unique bus transport carrier companies.
CREATE TABLE IF NOT EXISTS ref.carrier (
    carrier_id   serial PRIMARY KEY,
    carrier_name text NOT NULL UNIQUE
);

-- Lookup table storing unique operational plan categories (e.g., Taraddudiya, Mashair).
CREATE TABLE IF NOT EXISTS ref.plan_type (
    plan_type_id   serial PRIMARY KEY,
    plan_type_name text NOT NULL UNIQUE
);

-- Lookup table storing unique transportation modes/types.
CREATE TABLE IF NOT EXISTS ref.transport_type (
    transport_type_id   serial PRIMARY KEY,
    transport_type_name text NOT NULL UNIQUE
);

-- Core 3NF transport plan entity linking each plan_id to its company, office, plan type, and transport type.
CREATE TABLE IF NOT EXISTS ref.plan_3nf (
    plan_id           text PRIMARY KEY,
    company_id        int,
    office_number     int,
    plan_type_id      int REFERENCES ref.plan_type(plan_type_id),
    transport_type_id int REFERENCES ref.transport_type(transport_type_id),
    FOREIGN KEY (company_id, office_number) REFERENCES ref.office(company_id, office_number)
);

-- Deduplicated spatial geofences storing WGS84 (4326) and metric Makkah UTM (32637) geometries with a GiST index.
CREATE TABLE IF NOT EXISTS ref.zone (
    zone_id   serial PRIMARY KEY,
    zone_kind text NOT NULL CHECK (zone_kind IN ('pickup', 'entrance', 'dropoff', 'get_parking', 'set_parking')),
    geom      geometry(Geometry, 4326) NOT NULL,
    geom_utm  geometry(Geometry, 32637) NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_ref_zone_utm ON ref.zone USING GIST (geom_utm);

-- Many-to-many junction table assigning spatial zones to transport plans by operational role.
CREATE TABLE IF NOT EXISTS ref.plan_zone (
    plan_id text REFERENCES ref.plan_3nf(plan_id),
    zone_id int REFERENCES ref.zone(zone_id),
    role    text NOT NULL,
    PRIMARY KEY (plan_id, zone_id, role)
);

-- Core 3NF bus entity storing validated fleet attributes and carrier foreign key.
CREATE TABLE IF NOT EXISTS ref.bus_3nf (
    b_id       int PRIMARY KEY,
    plate      text,
    category   text,
    seats      int CHECK (seats > 0),
    carrier_id int REFERENCES ref.carrier(carrier_id)
);

-- Many-to-many assignment table linking buses (b_id) to their scheduled transport plans (plan_id).
CREATE TABLE IF NOT EXISTS ref.bus_plan (
    b_id    int REFERENCES ref.bus_3nf(b_id),
    plan_id text REFERENCES ref.plan_3nf(plan_id),
    PRIMARY KEY (b_id, plan_id)
);

-- ==========================================
-- 3. SILVER & DATA QUALITY LAYERS (Populated by 02_raw_to_silver.sql)
-- ==========================================

-- Cleansed, deduplicated, and domain-validated GPS telemetry points with scaled simulation timestamps.
CREATE TABLE IF NOT EXISTS silver.position (
    position_id bigint PRIMARY KEY,
    b_id        int NOT NULL REFERENCES ref.bus_3nf(b_id),
    run_no      int NOT NULL,
    st          bigint NOT NULL,
    dt          bigint NOT NULL,
    sim_ts      timestamptz NOT NULL,
    geom        geometry(Point, 4326) NOT NULL,
    speed_kmh   real CHECK (speed_kmh >= 0 AND speed_kmh <= 140),
    heading_deg smallint CHECK (heading_deg BETWEEN 0 AND 359),
    UNIQUE (b_id, run_no, sim_ts)
);

-- Quarantine table logging rejected raw GPS records along with the specific data quality violation reason.
CREATE TABLE IF