# Hajj Fleet Pulse: Bus Tracking Data Platform

**Course:** CEN2901 Data Engineering | **Term:** 481 | **Institution:** Umm Al-Qura University

End-to-end spatio-temporal data engineering pipeline for Hajj shuttle bus telemetry in Makkah. Built with **PostgreSQL 17**, **PostGIS 3.5**, **MobilityDB 1.3**, and **Python**, the platform ingests live GPS streams, validates data quality, models moving-object trajectories, and identifies operational bottlenecks across transport plans.

\---

## 1\. Repository Structure

```text
├── README.md                     # Setup, installation, and step-by-step execution guide
├── docker-compose.yml            # Container definitions for bus simulator (sim) and database (db)
├── data/                         # Reference datasets (plans.csv, buses.csv)
├── ingest/
│   ├── requirements.txt          # Python dependencies (websockets, psycopg, requests)
│   ├── load\\\_ref.py               # Loads reference CSVs and paginates /buses REST API
│   └── ingest.py                 # Async WebSocket consumer with micro-batching \\\& reconnection
├── sql/
│   ├── ddl/
│   │   ├── 01\\\_raw.sql            # Raw landing tables (position, sim\\\_status, load\\\_audit)
│   │   └── 02\\\_ref\\\_3nf.sql        # Normalized 3NF reference schema, Silver \\\& DQ tables
│   ├── transform/
│   │   ├── 01\\\_load\\\_3nf.sql       # Populates 3NF tables and deduplicates spatial zones
│   │   ├── 02\\\_raw\\\_to\\\_silver.sql  # Data quality rules \\\& simulated timestamp conversion
│   │   └── 03\\\_silver\\\_to\\\_mob.sql  # MobilityDB trajectories (EPSG:32637) \\\& zone dwell events
│   └── analytics/
│       ├── q1\\\_bus\\\_speed.sql      # Fleet speeds, 5 slowest plans, and gate dwell analysis
│       ├── q2\\\_index\\\_benchmark.sql# B-Tree and GiST index performance (EXPLAIN ANALYZE)
│       └── q3\\\_row\\\_rate.sql       # Ingestion row-rate validation vs. activeBuses / 5
└── docs/
    ├── er\\\_diagram.pdf            # 3NF Entity-Relationship Diagram
    └── report.pdf                # Final technical report
```

\---

## 2\. Prerequisites \& Installation

Before running the project, ensure the following tools are installed on your machine:

### A. Docker Desktop (Database \& Simulator)

1. Download and install **Docker Desktop** (includes Docker Engine and Docker Compose v2).
2. Open Docker Desktop and wait until the engine status shows **Running**.
3. Verify Docker is working in your terminal:

```powershell
   docker --version
   docker compose version
   ```

### B. Python 3.10+ \& Dependencies (Ingester)

1. Ensure **Python 3.10 or higher** is installed (`python --version`).
2. Clone the repository and navigate into the project folder:
<<<<<<< HEAD

```powershell
   git clone <YOUR\\\_GITHUB\\\_REPO\\\_URL>
   cd hajj-fleet-pulse
   ```

3. *(Recommended)* Create and activate a virtual environment, then install the required packages:

```powershell
   python -m venv .venv
   .\\\\.venv\\\\Scripts\\\\Activate.ps1
   pip install -r ingest\\\\requirements.txt
   ```
=======
   ```powershell
   git clone https://github.com/solzmazen/hajj-fleet-pulse
   cd hajj-fleet-pulse
   ```

>>>>>>> 21ef9a1a5af614dcab1da050589a2486105b76ca

\---

## 3\. Running the Simulator \& Database (Docker)

The `docker-compose.yml` file launches two services:

* **`sim` (Bus Simulator):** REST API at `http://localhost:8080` and live WebSocket stream at `ws://localhost:8080/ws/positions`.
* **`db` (Database):** PostgreSQL 17 + PostGIS 3.5 + MobilityDB 1.3 at `postgresql://student:student@localhost:5432/transit` (pre-configured with UTF-8 encoding and schemas `raw`, `ref`, `silver`, `dq`, `mob`, `dw`).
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

\---

## 4\. Step-by-Step Pipeline Execution

Run all commands below in **PowerShell** from the project root directory in exact order:

### Step 1: Create Database Schemas \& Tables (DDL)

```powershell
Get-Content sql\\\\ddl\\\\01\\\_raw.sql | docker compose exec -T db psql -U student -d transit -v ON\\\_ERROR\\\_STOP=1
Get-Content sql\\\\ddl\\\\02\\\_ref\\\_3nf.sql | docker compose exec -T db psql -U student -d transit -v ON\\\_ERROR\\\_STOP=1
```

### Step 2: Load Reference Data \& Normalize into 3NF

1. Load `data/plans.csv` (57 plans), `data/buses.csv` (2,090 buses), and paginate through `GET /buses` (5,000 per page):

```powershell
   python ingest\\\\load\\\_ref.py
   ```

2. Transform reference data into Third Normal Form (3NF) and deduplicate zones (`EPSG:4326` \& `EPSG:32637`):

```powershell
   Get-Content sql\\\\transform\\\\01\\\_load\\\_3nf.sql | docker compose exec -T db psql -U student -d transit -v ON\\\_ERROR\\\_STOP=1
   ```

### Step 3: Start Simulator Feed \& Run Live WebSocket Ingester

* Starts the entire fleet simulation and runs the Python ingester unattended until `"finished": true`:

```powershell
  curl.exe -X POST http://localhost:8080/simulator/start -H "content-type: application/json" -d "{}"
  python ingest\\\\\\\\ingest.py
  ```


  ```

### Step 4: Run Data Quality \& MobilityDB Transformations

1. **Clean Raw Stream into Silver \& DQ (`02\\\_raw\\\_to\\\_silver.sql`):**
Converts device timestamps to simulated time (`sim\\\_ms = windowStart + (dt - windowStart) \\\* speedFactor`) and filters invalid coordinates, unknown buses, skewed clocks, late records, duplicates, and impossible jumps (>140 km/h):

```powershell
   Get-Content sql\\\\transform\\\\02\\\_raw\\\_to\\\_silver.sql | docker compose exec -T db psql -U student -d transit -v ON\\\_ERROR\\\_STOP=1
   ```

2. **Build Trajectories \& Zone Dwell Events (`03\\\_silver\\\_to\\\_mob.sql`):**
Constructs metric `tgeompoint` trajectories (`EPSG:32637`) splitting gaps > 5 minutes, and calculates entry, exit, and dwell durations within 30 m of assigned plan zones:

```powershell
   Get-Content sql\\\\transform\\\\03\\\_silver\\\_to\\\_mob.sql | docker compose exec -T db psql -U student -d transit -v ON\\\_ERROR\\\_STOP=1
   ```

### Step 5: Execute Analytical Queries

```powershell
# Q1: Bus speed summary, 5 slowest plans, and entrance gate dwell analysis
Get-Content sql\\\\analytics\\\\q1\\\_bus\\\_speed.sql | docker compose exec -T db psql -U student -d transit -v ON\\\_ERROR\\\_STOP=1

# Q2: B-Tree and GiST index performance benchmarks (EXPLAIN ANALYZE, BUFFERS)
Get-Content sql\\\\analytics\\\\q2\\\_index\\\_benchmark.sql | docker compose exec -T db psql -U student -d transit -v ON\\\_ERROR\\\_STOP=1

# Q3: Ingestion row-rate verification against activeBuses / 5
Get-Content sql\\\\analytics\\\\q3\\\_row\\\_rate.sql | docker compose exec -T db psql -U student -d transit -v ON\\\_ERROR\\\_STOP=1
```

\---

## 5\. AI Tools Disclosure

* **Google Gemini:** Used for debugging SQL syntax and WKT geometry parsing issues, optimizing PostGIS/MobilityDB spatial queries, simplifying analytical scripts, and structuring project documentation. All code, schemas, and query outputs were independently tested, verified, and understood by the team.

<<<<<<< HEAD
=======
## 5. AI Tools Disclosure
- **Google Gemini:** Used for debugging SQL syntax and WKT geometry parsing issues, optimizing PostGIS/MobilityDB spatial queries, simplifying analytical scripts, and structuring project documentation. All code, schemas, and query outputs were independently tested, verified, and understood by the team.
>>>>>>> 21ef9a1a5af614dcab1da050589a2486105b76ca
