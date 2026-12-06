# Hajj Fleet Pulse — CEN2901 Data Engineering Project

End-to-end spatio-temporal data engineering pipeline for Hajj shuttle bus telemetry in Makkah built with **PostgreSQL 17**, **PostGIS 3.5.2**, **MobilityDB 1.3.0**, and **Python**.

## Repository Structure
- `ingest/ingest.py` & `ingest/load_ref.py` — Reference CSV loader and async WebSocket telemetry consumer using PostgreSQL `COPY`.
- `sql/00-init.sql` & `sql/ddl/` — Database schemas (`raw`, `ref`, `silver`, `dq`, `mob`, `dw`) and 3NF table definitions.
- `sql/transform/` — 3NF normalization (`01_load_3nf.sql`), Data Quality validation (`02_raw_to_silver.sql`), and MobilityDB trajectory/zone event pipelines (`03_silver_to_mob.sql`).
- `sql/analytics/` — Fleet speed & bottleneck analysis (`q1_bus_speed.sql`) and `EXPLAIN ANALYZE` index benchmarks (`q2_index_benchmark.sql`).
- `docs/` — Final technical report (`report.pdf`) and ER diagram (`er.png`).

## Step-by-Step Execution Order

```powershell
# 1. Start PostgreSQL/MobilityDB and Simulator containers
docker compose up -d

# 2. Load 3NF reference tables
Get-Content sql\transform\01_load_3nf.sql | docker compose exec -T db psql -U student -d transit -v ON_ERROR_STOP=1

# 3. Start simulator run and ingest live WebSocket stream
curl.exe -X POST http://localhost:8080/simulator/start -H "content-type: application/json" -d "{}"
python ingest\ingest.py

# 4. Run Silver cleansing, MobilityDB trajectories, and Analytics
Get-Content sql\transform\02_raw_to_silver.sql | docker compose exec -T db psql -U student -d transit -v ON_ERROR_STOP=1
Get-Content sql\transform\03_silver_to_mob.sql | docker compose exec -T db psql -U student -d transit -v ON_ERROR_STOP=1
Get-Content sql\analytics\q1_bus_speed.sql | docker compose exec -T db psql -U student -d transit -v ON_ERROR_STOP=1
Get-Content sql\analytics\q2_index_benchmark.sql | docker compose exec -T db psql -U student -d transit -v ON_ERROR_STOP=1