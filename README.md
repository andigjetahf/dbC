# dbC — PostgreSQL 16, Init Scripts, Migracionet & Seed Data (CT 144 — 192.168.200.44)

Kjo repo përmban **të gjitha** konfigurimet e databazës për kontejnerin CT 144:
- `docker-compose.yml` & `.env.example` (PostgreSQL 16 Docker-First)
- `init/01-init-schemas-and-roles.sh` (krijon 4 skemat e izoluara `auth`, `route`, `club`, `core`, 4 përdorues shërbimi dhe `backup_reader` read-only)
- `migrations/` (`001`–`004` skema SQL idempotente)
- `seeds/` (`001`–`004` seed data fillestare)
- `run-migrations.sh` (ekzekuton çdo skemë me përdoruesin pronar të saj)

## Ngritja & Migracionet

```bash
cp .env.example .env
# Plotesoni fjalëkalimet CHANGE_ME_* (AUTH/ROUTE/CLUB/CORE/BACKUP/POSTGRES)
chmod +x init/01-init-schemas-and-roles.sh run-migrations.sh
docker compose up -d
./run-migrations.sh
```

> **Shënim**: `init/01-init-schemas-and-roles.sh` ekzekutohet automatikisht nga entrypoint-i zyrtar i PostgreSQL vetëm kur volume-i `dbc_postgres_data` është bosh, por mund të riekzekutohet edhe manualisht (idempotent). Për lexim nga `backupC`, `backup_reader` merr automatikisht `SELECT` përmes `ALTER DEFAULT PRIVILEGES` (dhe mund të ri-aplikohet duke vendosur `RUN_BACKUP_GRANT_SYNC=true` në `.env`).
