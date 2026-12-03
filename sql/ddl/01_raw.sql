CREATE TABLE IF NOT EXISTS raw.position (
    position_id bigserial PRIMARY KEY,
    b_id        bigint,
    st          bigint,
    dt          bigint,
    lt          double precision,
    ln          double precision,
    sp          real,
    ang         smallint,
    run_no      integer,
    payload     jsonb NOT NULL,
    ingested_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS raw.sim_status (
    status_id    bigserial PRIMARY KEY,
    polled_at    timestamptz NOT NULL DEFAULT now(),
    runs         integer,
    running      boolean,
    finished     boolean,
    window_start bigint,
    window_end   bigint,
    speed_factor real,
    active_buses integer,
    payload      jsonb NOT NULL
);

CREATE TABLE IF NOT EXISTS raw.load_audit (
    batch_id   bigserial PRIMARY KEY,
    batch_time timestamptz NOT NULL DEFAULT now(),
    rows_count integer NOT NULL,
    first_st   bigint,
    last_st    bigint
);