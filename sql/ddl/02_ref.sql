DROP TABLE IF EXISTS ref.bus_bridge, ref.bus, ref.plan CASCADE;

CREATE TABLE ref.plan (
    plan_id text PRIMARY KEY,
    plan_type_id int,
    plan_type_name text,
    transport_type_id int,
    transport_type_name text,
    company_id int,
    company_name text,
    office_number int,
    carrier_id int,
    carrier_name text,
    timing_start_at time,
    timing_end_at time,
    start_point_name text,
    start_point_geom geometry(Geometry, 4326),
    entrance_name text,
    entrance_geom geometry(Geometry, 4326),
    end_point_name text,
    end_point_geom geometry(Geometry, 4326),
    get_parking_name text,
    get_parking_geom geometry(Geometry, 4326),
    set_parking_name text,
    set_parking_geom geometry(Geometry, 4326)
);

CREATE TABLE ref.bus (
    b_id int PRIMARY KEY,
    plate text,
    category text,
    seats int,
    carrier_id int,
    carrier_name text
);

CREATE TABLE ref.bus_bridge (
    b_id int,
    plan_id text,
    PRIMARY KEY (b_id, plan_id)
);
