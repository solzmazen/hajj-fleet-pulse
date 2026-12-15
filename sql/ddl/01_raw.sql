-- Stores raw, unfiltered GPS telemetry packets streamed from the simulator WebSocket (/ws/positions).
CREATE TABLE IF NOT EXISTS raw.position (
    position_id bigserial PRIMARY KEY,               -- Unique auto-incrementing surrogate ID for each raw GPS record
    b_id        bigint,                            -- Bus tracker hardware ID (unvalidated at ingestion)
    st          bigint,                            -- Server timestamp (epoch ms) when the simulator emitted the packet
    dt          bigint,                            -- Device/GPS timestamp (epoch ms) recorded on the bus
    lt          double precision,                  -- Raw latitude coordinate (WGS84)
    ln          double precision,                  -- Raw longitude coordinate (WGS84)
    sp          real,                              -- Reported bus speed in km/h
    ang         smallint,                          -- Compass heading/bearing in degrees (0–359)
    run_no      integer,                           -- Simulation run number (NULL in live stream; backfilled later)
    payload     jsonb NOT NULL,                    -- Full original JSON packet preserved for audit and replay
    ingested_at timestamptz NOT NULL DEFAULT now() -- Database insertion timestamp
);

-- Tracks micro-batch ingestion metrics for throughput monitoring and row-rate verification (Milestone 1).
CREATE TABLE IF NOT EXISTS raw.load_audit ( -- تسجيل إيصال الاستلام
    audit_id  bigserial PRIMARY KEY,               -- Unique auto-incrementing ID for each ingested micro-batch
    batch_ts  timestamptz NOT NULL DEFAULT now(),  -- Timestamp when the batch was committed via COPY
    row_count integer NOT NULL,                    -- Number of GPS records written in this batch
    first_st  bigint,                              -- Earliest simulator timestamp (st) in the batch
    last_st   bigint                               -- Latest simulator timestamp (st) in the batch
);

-- Stores periodic snapshots polled from the simulator's /status endpoint to track simulation time and health.
CREATE TABLE IF NOT EXISTS raw.sim_status ( --
    status_id    bigserial PRIMARY KEY,               -- Unique auto-incrementing ID for each status snapshot
    polled_at    timestamptz NOT NULL DEFAULT now(), -- Timestamp when the status endpoint was polled
    running      boolean,                           -- True if the simulator is actively generating movement
    finished     boolean,                           -- True if the simulation run has completed
    runs         integer,                           -- Current simulation run counter (used to backfill run_no)
    window_start bigint,                            -- Simulation window start epoch (ms) for time-scaling math
    window_end   bigint,                            -- Simulation window end epoch (ms)
    speed_factor real,                              -- Simulation time multiplier (e.g., 10.0 = 10x real-time)
    active_buses integer,                           -- Count of buses actively transmitting during this snapshot
    reports_sent bigint,                            -- Cumulative GPS messages emitted by the simulator
    payload      jsonb NOT NULL                     -- Full raw JSON response from /status
);

