# Hajj Fleet Pulse: Bus Tracking Data Platform
**Course:** CEN2901 Data Engineering | **Term:** 481 | **Institution:** Umm Al-Qura University

End-to-end spatio-temporal data engineering pipeline for Hajj shuttle bus telemetry in Makkah. Built with **PostgreSQL 17**, **PostGIS 3.5**, **MobilityDB 1.3**, and **Python**, the platform ingests live GPS streams, validates data quality, models moving-object trajectories, and identifies operational bottlenecks across transport plans.

---

## 1. Repository Structure

```text
├── README.md                     # Setup, installation, and step-by-step execution guide
├── docker-compose.yml            # Container definitions for bus simulator (sim) and database (db)
├── data/                         # Reference datasets (plans.csv, buses.csv)
├── ingest/
│   ├── requirements.txt          # Python dependencies (websockets, psycopg, requests)
│   ├── load_ref.py               # Loads reference CSVs and paginates /buses REST API
│   └── ingest.py                 # Async WebSocket consumer with micro-batching & reconnection
├── sql/
│   ├── ddl/
│   │   ├── 01_raw.sql            # Raw landing tables (position, sim_status, load_audit)
│   │   ├── 02_ref_staging.sql    # Reference staging tables (plan, bus, bus_bridge)
│   │   └── 03_ref_3nf.sql        # Normalized 3NF reference schema, Silver & DQ tables
│   ├── transform/
│   │   ├── 01_load_3nf.sql       # Populates 3NF tables and deduplicates spatial zones
│   │   ├── 02_raw_to_silver.sql  # Data quality rules & simulated timestamp conversion
│   │   └── 03_silver_to_mob.sql  # MobilityDB trajectories (EPSG:32637) & zone dwell events
│   └── analytics/
│       ├── q1_bus_speed.sql      # Fleet speeds, 5 slowest plans, and gate dwell analysis
│       ├── q2_index_benchmark.sql# B-Tree and GiST index performance (EXPLAIN ANALYZE)
│       └── q3_row_rate.sql       # Ingestion row-rate validation vs. activeBuses / 5
└── docs/
    ├── er_diagram.pdf            # 3NF Entity-Relationship Diagram
    └── report.pdf                # Final technical report
```

---

## 2. Prerequisites & Installation

Before running the project, ensure the following tools are installed on your machine:

### A. Docker Desktop (Database & Simulator)
1. Download and install **Docker Desktop** (includes Docker Engine and Docker Compose v2).
2. Open Docker Desktop and wait until the engine status shows **Running**.
3. Verify Docker is working in your terminal:
   ```powershell
   docker --version
   docker compose version
   ```

### B. Python 3.10+ & Dependencies (Ingester)
1. Ensure **Python 3.10 or higher** is installed (`python --version`).
2. Clone the repository and navigate into the project folder:
   ```powershell
   git clone [https://github.com/solzmazen/hajj-fleet-pulse](https://github.com/solzmazen/hajj-fleet-pulse)
   cd hajj-fleet-pulse
   ```
3. *(Recommended)* Create and activate a virtual environment, then install the required packages:
   ```powershell
   python -m venv .venv
   .\.venv\Scripts\Activate.ps1
   pip install -r ingest\requirements.txt
   ```

---

## 3. Running the Simulator & Database (Docker)

The `docker-compose.yml` file launches two services:
- **`sim` (Bus Simulator):** REST API at `http://localhost:8080` and live WebSocket stream at `ws://localhost:8080/ws/positions`.
- **`db` (Database):** PostgreSQL 17 + PostGIS 3.5 + MobilityDB 1.3 at `postgresql://student:student@localhost:5432/transit` (pre-configured with UTF-8 encoding and schemas `raw`, `ref`, `silver`, `dq`, `mob`, `dw`).

1. **Build and start both containers:**
   ```powershell
   docker compose up -d --build
   ```
2. **Verify services are healthy:**
   ```powershell
   docker compose ps
   curl.exe -s http://localhost:8080/health
   curl.exe -s http://localhost:8080/status
   ```
   *(Expected output from `/health`: `{"ok":true}`)*

---

## 4. Step-by-Step Pipeline Execution

You can execute the SQL scripts below either via **PowerShell** commands (from the project root directory) or by opening and running the `.sql` files directly in **DBeaver** (`Ctrl+A` then `Ctrl+Enter`):

### Step 1: Create Database Schemas & Tables (DDL)
Run the three DDL files (`sql\ddl\01_raw.sql`, `sql\ddl\02_ref_staging.sql`, and `sql\ddl\03_ref_3nf.sql`) in DBeaver, or execute via PowerShell:
```powershell
Get-Content sql\ddl\01_raw.sql | docker compose exec -T db psql -U student -d transit -v ON_ERROR_STOP=1
Get-Content sql\ddl\02_ref_staging.sql | docker compose exec -T db psql -U student -d transit -v ON_ERROR_STOP=1
Get-Content sql\ddl\03_ref_3nf.sql | docker compose exec -T db psql -U student -d transit -v ON_ERROR_STOP=1
```

### Step 2: Load Reference Data & Normalize into 3NF
1. Load `data/plans.csv` (57 plans), `data/buses.csv` (2,090 buses), and paginate through `GET /buses` (500 records per page) into staging tables:
   ```powershell
   python ingest\load_ref.py
   ```
2. Transform reference data into Third Normal Form (3NF) and deduplicate spatial zones (`EPSG:4326` & `EPSG:32637`) by running `sql\transform\01_load_3nf.sql` in DBeaver, or via PowerShell:
   ```powershell
   Get-Content sql\transform\01_load_3nf.sql | docker compose exec -T db psql -U student -d transit -v ON_ERROR_STOP=1
   ```

### Step 3: Start Simulator Feed & Run Live WebSocket Ingester
Starts the full fleet simulation and runs the Python ingester unattended until `"finished": true`:
```powershell
curl.exe -X POST http://localhost:8080/simulator/start -H "content-type: application/json" -d "{}"
python ingest\ingest.py
```

### Step 4: Run Data Quality & MobilityDB Transformations
1. **Clean Raw Stream into Silver & DQ (`sql\transform\02_raw_to_silver.sql`):**
   Backfills `run_no` from `raw.sim_status`, converts device timestamps to simulated time (`sim_ms = windowStart + (dt - windowStart) * speedFactor`), and filters invalid coordinates, unknown buses, skewed clocks, late records, duplicates, and impossible jumps (>140 km/h). Run the file in DBeaver, or via PowerShell:
   ```powershell
   Get-Content sql\transform\02_raw_to_silver.sql | docker compose exec -T db psql -U student -d transit -v ON_ERROR_STOP=1
   ```
2. **Build Trajectories & Zone Dwell Events (`sql\transform\03_silver_to_mob.sql`):**
   Constructs metric `tgeompoint` trajectories (`EPSG:32637`) splitting gaps > 5 minutes, and calculates entry, exit, and dwell durations within 30 m of assigned plan zones. Run the file in DBeaver, or via PowerShell:
   ```powershell
   Get-Content sql\transform\03_silver_to_mob.sql | docker compose exec -T db psql -U student -d transit -v ON_ERROR_STOP=1
   ```

### Step 5: Execute Analytical Queries
Run the three analytical query files (`sql\analytics\q1_bus_speed.sql`, `q2_index_benchmark.sql`, and `q3_row_rate.sql`) directly in DBeaver, or execute via PowerShell:
```powershell
# Q1: Bus speed summary, 5 slowest plans, and entrance gate dwell analysis
Get-Content sql\analytics\q1_bus_speed.sql | docker compose exec -T db psql -U student -d transit -v ON_ERROR_STOP=1

# Q2: B-Tree and GiST index performance benchmarks (EXPLAIN ANALYZE, BUFFERS)
Get-Content sql\analytics\q2_index_benchmark.sql | docker compose exec -T db psql -U student -d transit -v ON_ERROR_STOP=1

# Q3: Ingestion row-rate verification against activeBuses / 5
Get-Content sql\analytics\q3_row_rate.sql | docker compose exec -T db psql -U student -d transit -v ON_ERROR_STOP=1
```

---

## 5. AI Tools Disclosure
- **Google Gemini:** Used for debugging SQL syntax and WKT geometry parsing issues, optimizing PostGIS/MobilityDB spatial queries, simplifying analytical scripts, and structuring project documentation. All code, schemas, and query outputs were independently tested, verified, and understood by the team.