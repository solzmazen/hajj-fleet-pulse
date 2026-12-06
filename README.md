# Hajj Fleet Pulse — CEN2901 Data Engineering Project

End-to-end spatio-temporal data engineering pipeline for Hajj shuttle bus telemetry in Makkah built with **PostgreSQL 17**, **PostGIS 3.5.2**, **MobilityDB 1.3.0**, and **Python**.

## Repository Structure
- `ingest/` — Reference CSV/API loader (`load_ref.py`), async WebSocket telemetry consumer (`ingest.py`), and `requirements.txt`.
- `sql/ddl/` — Database schemas and table definitions (`01_raw.sql`, `02_ref_3nf.sql`).
- `sql/transform/` — 3NF normalization (`01_load_3nf.sql`), Data Quality validation (`02_raw_to_silver.sql`), and MobilityDB trajectory/zone event pipelines (`03_silver_to_mob.sql`).
- `sql/analytics/` — Fleet speed & bottleneck analysis (`q1_bus_speed.sql`), index benchmarks (`q2_index_benchmark.sql`), and ingestion rate verification (`q3_row_rate.sql`).
- `docs/` — Final technical report (`report.pdf`) and ER diagram (`er.png`).

## Step-by-Step Execution Order

```powershell
# 1. Start PostgreSQL/MobilityDB and Simulator containers
docker compose up -d --build

# 2. Create database tables and constraints (DDL)
Get-Content sql\ddl\01_raw.sql | docker compose exec -T db psql -U student -d transit -v ON_ERROR_STOP=1
Get-Content sql\ddl\02_ref_3nf.sql | docker compose exec -T db psql -U student -d transit -v ON_ERROR_STOP=1

# 3. Load reference CSVs (/buses API) and normalize into 3NF
python ingest\load_ref.py
Get-Content sql\transform\01_load_3nf.sql | docker compose exec -T db psql -U student -d transit -v ON_ERROR_STOP=1

# 4. Start simulator run and ingest live WebSocket stream
curl.exe -X POST http://localhost:8080/simulator/start -H "content-type: application/json" -d "{}"
python ingest\ingest.py

# 5. Run Silver cleansing, MobilityDB trajectories, and Analytics
Get-Content sql\transform\02_raw_to_silver.sql | docker compose exec -T db psql -U student -d transit -v ON_ERROR_STOP=1
Get-Content sql\transform\03_silver_to_mob.sql | docker compose exec -T db psql -U student -d transit -v ON_ERROR_STOP=1
Get-Content sql\analytics\q1_bus_speed.sql | docker compose exec -T db psql -U student -d transit -v ON_ERROR_STOP=1
Get-Content sql\analytics\q2_index_benchmark.sql | docker compose exec -T db psql -U student -d transit -v ON_ERROR_STOP=1
Get-Content sql\analytics\q3_row_rate.sql | docker compose exec -T db psql -U student -d transit -v ON_ERROR_STOP=1