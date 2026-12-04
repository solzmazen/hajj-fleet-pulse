-- تنظيف أي جدول تجريبي سابق
DROP TABLE IF EXISTS silver.bus_position CASCADE;

-- ==========================================
-- 1. جداول المرجع المطبّعة (3NF Reference Schema)
-- ==========================================

CREATE TABLE IF NOT EXISTS ref.company (
    company_id   serial PRIMARY KEY,
    company_name text NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS ref.office (
    office_number text PRIMARY KEY,
    company_id    integer NOT NULL REFERENCES ref.company(company_id)
);

CREATE TABLE IF NOT EXISTS ref.carrier (
    carrier_id   serial PRIMARY KEY,
    carrier_name text NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS ref.plan_type (
    plan_type_id   serial PRIMARY KEY,
    plan_type_name text NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS ref.transport_type (
    transport_type_id   serial PRIMARY KEY,
    transport_type_name text NOT NULL UNIQUE
);

-- جدول المناطق الموحد (بدون تكرار، مع نسخة مترية EPSG:32637 جاهزة للتحليل)
CREATE TABLE IF NOT EXISTS ref.zone (
    zone_id   serial PRIMARY KEY,
    zone_name text NOT NULL,
    zone_kind text NOT NULL CHECK (zone_kind IN ('parking', 'pickup', 'entrance', 'dropoff')),
    geom      geometry(Geometry, 4326) NOT NULL,
    geom_utm  geometry(Geometry, 32637) NOT NULL,
    UNIQUE (zone_name, zone_kind)
);

CREATE INDEX IF NOT EXISTS idx_ref_zone_utm ON ref.zone USING GIST (geom_utm);

-- جدول الخطط المطبّع
CREATE TABLE IF NOT EXISTS ref.plan_3nf (
    plan_id           text PRIMARY KEY,
    office_number     text REFERENCES ref.office(office_number),
    plan_type_id      integer REFERENCES ref.plan_type(plan_type_id),
    transport_type_id integer REFERENCES ref.transport_type(transport_type_id),
    period            text,
    number_of_buses   integer CHECK (number_of_buses >= 0),
    allocated_haj     integer CHECK (allocated_haj >= 0),
    path_geom         geometry(Geometry, 4326),
    internal_path     geometry(Geometry, 4326)
);

-- جدول ربط الخطة بالمناطق (مواقف، تحميل، بوابة دخول، تنزيل)
CREATE TABLE IF NOT EXISTS ref.plan_zone (
    plan_id text NOT NULL REFERENCES ref.plan_3nf(plan_id),
    zone_id integer NOT NULL REFERENCES ref.zone(zone_id),
    role    text NOT NULL CHECK (role IN ('get_parking', 'set_parking', 'pickup', 'entrance', 'dropoff')),
    PRIMARY KEY (plan_id, role)
);

-- جدول الحافلات المطبّع
CREATE TABLE IF NOT EXISTS ref.bus_3nf (
    b_id       integer PRIMARY KEY,
    bus_id     text NOT NULL UNIQUE,
    plate      text NOT NULL,
    seats      integer CHECK (seats > 0),
    category   text,
    carrier_id integer REFERENCES ref.carrier(carrier_id)
);

-- جدول ربط الحافلة بالخطة
CREATE TABLE IF NOT EXISTS ref.bus_plan (
    b_id    integer PRIMARY KEY REFERENCES ref.bus_3nf(b_id),
    plan_id text NOT NULL REFERENCES ref.plan_3nf(plan_id),
    trips   integer DEFAULT 1 CHECK (trips >= 1)
);

-- ==========================================
-- 2. جداول طبقة التنظيف وجودة البيانات (Silver & DQ)
-- ==========================================

CREATE TABLE IF NOT EXISTS silver.position (
    position_id bigint PRIMARY KEY,
    b_id        integer NOT NULL REFERENCES ref.bus_3nf(b_id),
    run_no      integer NOT NULL,
    st          bigint NOT NULL,
    dt          bigint NOT NULL,
    sim_ts      timestamptz NOT NULL,
    geom        geometry(Point, 4326) NOT NULL,
    speed_kmh   real CHECK (speed_kmh >= 0 AND speed_kmh <= 140),
    heading_deg smallint CHECK (heading_deg BETWEEN 0 AND 359),
    UNIQUE (b_id, run_no, sim_ts)
);

CREATE TABLE IF NOT EXISTS dq.rejected_position (
    position_id bigint NOT NULL,
    reason      text NOT NULL,
    rejected_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (position_id, reason)
);