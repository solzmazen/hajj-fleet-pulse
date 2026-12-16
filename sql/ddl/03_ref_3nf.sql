CREATE EXTENSION IF NOT EXISTS postgis;
CREATE EXTENSION IF NOT EXISTS mobilitydb CASCADE;
SET search_path TO public, ref, raw, silver, dq, mob, dw;
-- الي فوق مهم عشان الاضافات تشتغل


CREATE TABLE IF NOT EXISTS ref.company (
    company_id   serial PRIMARY KEY,
    company_name text NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS ref.office (
    company_id    int REFERENCES ref.company(company_id),
    office_number int NOT NULL,
    PRIMARY KEY (company_id, office_number)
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
CREATE TABLE IF NOT EXISTS ref.plan_3nf (
    plan_id           text PRIMARY KEY,
    company_id        int,
    office_number     int,
    plan_type_id      int REFERENCES ref.plan_type(plan_type_id),
    transport_type_id int REFERENCES ref.transport_type(transport_type_id),
    FOREIGN KEY (company_id, office_number) REFERENCES ref.office(company_id, office_number)
);


CREATE TABLE IF NOT EXISTS ref.zone (
    zone_id   serial PRIMARY KEY,
    zone_kind text NOT NULL CHECK (zone_kind IN ('pickup', 'entrance', 'dropoff', 'get_parking', 'set_parking')),
    geom      geometry(Geometry, 4326) NOT NULL,
    geom_utm  geometry(Geometry, 32637) NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_ref_zone_utm ON ref.zone USING GIST (geom_utm);

CREATE TABLE IF NOT EXISTS ref.plan_zone (
    plan_id text REFERENCES ref.plan_3nf(plan_id),
    zone_id int REFERENCES ref.zone(zone_id),
    role    text NOT NULL,
    PRIMARY KEY (plan_id, zone_id, role)
);

CREATE TABLE IF NOT EXISTS ref.bus_3nf (
    b_id       int PRIMARY KEY,
    plate      text,
    category   text,
    seats      int CHECK (seats > 0),
    carrier_id int REFERENCES ref.carrier(carrier_id)
);

CREATE TABLE IF NOT EXISTS ref.bus_plan (
    b_id    int REFERENCES ref.bus_3nf(b_id),
    plan_id text REFERENCES ref.plan_3nf(plan_id),
    PRIMARY KEY (b_id, plan_id)
);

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

CREATE TABLE IF NOT EXISTS dq.rejected_position (
    position_id bigint NOT NULL,
    reason      text NOT NULL,
    rejected_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (position_id, reason)
);