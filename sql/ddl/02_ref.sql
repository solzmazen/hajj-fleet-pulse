-- 1. جدول خطط التفويج من plans.csv
CREATE TABLE IF NOT EXISTS ref.plan (
    plan_id               text PRIMARY KEY,
    owner_company_name    text,
    owner_office_number   text,
    plan_type_name        text,
    period                text,
    transport_type_name   text,
    number_of_buses       int,
    allocated_haj         int,
    timing_start_at       timestamptz,
    timing_start_at_hijri text,
    timing_end_at         timestamptz,
    timing_end_at_hijri   text,
    get_parking_name      text,
    get_parking_geom      text,
    set_parking_name      text,
    set_parking_geom      text,
    start_point_name      text,
    start_point_geom      text,
    entrance_name         text,
    entrance_point_geom   text,
    entrance_polygon      text,
    end_point_name        text,
    end_geom              text,
    path_geom             text,
    internal_path         text,
    updated_at            timestamptz
);

-- 2. جدول الحافلات الثابت من buses.csv
CREATE TABLE IF NOT EXISTS ref.bus (
    bus_id          text PRIMARY KEY,
    service_company text,
    carrier_code    text,
    carrier_name_en text,
    plate           text,
    category        text,
    seats           int
);

-- 3. جدول الربط الحي من /buses (يربط b_id الرقمي بـ bus_id و plan_id)
CREATE TABLE IF NOT EXISTS ref.bus_bridge (
    b_id                int PRIMARY KEY,
    bus_id              text ,
    plan_id             text ,
    plate               text,
    seats               int,
    category            text,
    carrier             text,
    company             text,
    owner_office_number text,
    plan_type           text,
    phase               text,
    transport_type      text,
    trips               int,
    synthetic           boolean,
    loaded_at           timestamptz NOT NULL DEFAULT now()
);