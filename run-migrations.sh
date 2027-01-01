#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# run-migrations.sh (dbC)
# Ekzekuton migracionet dhe seed data secilen me perdoruesin pronar te skemes
# se vet (auth_user, route_user, club_user, core_user), duke ruajtur pronesine
# dhe izolimin strikt nder-skema.
# ==============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ -f "${SCRIPT_DIR}/.env" ]]; then
  set -a
  # shellcheck disable=SC1091
  source "${SCRIPT_DIR}/.env"
  set +a
fi

DB_HOST="${DB_HOST:-192.168.200.44}"
DB_PORT="${DB_PORT:-5432}"
DB_NAME="${DB_NAME:-school_clubs}"

run_as_role() {
  local role="$1"
  local password="$2"
  local schema="$3"
  local migration_file="$4"
  local seed_file="$5"

  echo "[dbC] === Skema: ${schema} (user: ${role}) ==="
  PGHOST="$DB_HOST" PGPORT="$DB_PORT" PGDATABASE="$DB_NAME" \
    PGUSER="$role" PGPASSWORD="$password" \
    psql -v ON_ERROR_STOP=1 -f "$migration_file"

  PGHOST="$DB_HOST" PGPORT="$DB_PORT" PGDATABASE="$DB_NAME" \
    PGUSER="$role" PGPASSWORD="$password" \
    psql -v ON_ERROR_STOP=1 -f "$seed_file"
}

run_as_role "${AUTH_DB_USER:-auth_user}"  "$AUTH_DB_PASSWORD"  "auth" \
  "${SCRIPT_DIR}/migrations/001_schema_auth.sql" "${SCRIPT_DIR}/seeds/001_seed_auth.sql"

# Migracion shtese idempotent per active_role ne sesione dhe eventin audit 'role_switch'
echo "[dbC] === Skema: auth — migracioni 006_session_active_role (user: ${AUTH_DB_USER:-auth_user}) ==="
PGHOST="$DB_HOST" PGPORT="$DB_PORT" PGDATABASE="$DB_NAME" \
  PGUSER="${AUTH_DB_USER:-auth_user}" PGPASSWORD="$AUTH_DB_PASSWORD" \
  psql -v ON_ERROR_STOP=1 -f "${SCRIPT_DIR}/migrations/006_session_active_role.sql"

run_as_role "${ROUTE_DB_USER:-route_user}" "$ROUTE_DB_PASSWORD" "route" \
  "${SCRIPT_DIR}/migrations/002_schema_route.sql" "${SCRIPT_DIR}/seeds/002_seed_route.sql"

run_as_role "${CLUB_DB_USER:-club_user}"  "$CLUB_DB_PASSWORD"  "club" \
  "${SCRIPT_DIR}/migrations/003_schema_club.sql" "${SCRIPT_DIR}/seeds/003_seed_club.sql"

# Migracion shtese idempotent per target_visibility te materialeve scheduled
echo "[dbC] === Skema: club — migracioni 005_scheduled_target_visibility (user: ${CLUB_DB_USER:-club_user}) ==="
PGHOST="$DB_HOST" PGPORT="$DB_PORT" PGDATABASE="$DB_NAME" \
  PGUSER="${CLUB_DB_USER:-club_user}" PGPASSWORD="$CLUB_DB_PASSWORD" \
  psql -v ON_ERROR_STOP=1 -f "${SCRIPT_DIR}/migrations/005_scheduled_target_visibility.sql"

run_as_role "${CORE_DB_USER:-core_user}"  "$CORE_DB_PASSWORD"  "core" \
  "${SCRIPT_DIR}/migrations/004_schema_core.sql" "${SCRIPT_DIR}/seeds/004_seed_core.sql"

# Migracion nder-skema idempotent (rolet e reja + miratimi i klubeve) ekzekutohet si superuser
echo "[dbC] === Te gjitha skemat — migracioni 007_new_roles_and_club_approval (user: ${POSTGRES_USER:-postgres}) ==="
PGHOST="$DB_HOST" PGPORT="$DB_PORT" PGDATABASE="$DB_NAME" \
  PGUSER="${POSTGRES_USER:-postgres}" PGPASSWORD="$POSTGRES_PASSWORD" \
  psql -v ON_ERROR_STOP=1 -f "${SCRIPT_DIR}/migrations/007_new_roles_and_club_approval.sql"

# Migracion nder-skema idempotent (Faza 2A: miratimi i materialeve/projekteve, mentoret ne projekt & kuotat)
echo "[dbC] === Te gjitha skemat — migracioni 008_phase2_approvals_mentors_quotas (user: ${POSTGRES_USER:-postgres}) ==="
PGHOST="$DB_HOST" PGPORT="$DB_PORT" PGDATABASE="$DB_NAME" \
  PGUSER="${POSTGRES_USER:-postgres}" PGPASSWORD="$POSTGRES_PASSWORD" \
  psql -v ON_ERROR_STOP=1 -f "${SCRIPT_DIR}/migrations/008_phase2_approvals_mentors_quotas.sql"

# Migracion nder-skema idempotent (cikli vjetor/rollover, pajisjet, raportet periodike & baza didaktike 2-shtresore)
echo "[dbC] === Te gjitha skemat — migracioni 009_club_lifecycle_equipment_didactics (user: ${POSTGRES_USER:-postgres}) ==="
PGHOST="$DB_HOST" PGPORT="$DB_PORT" PGDATABASE="$DB_NAME" \
  PGUSER="${POSTGRES_USER:-postgres}" PGPASSWORD="$POSTGRES_PASSWORD" \
  psql -v ON_ERROR_STOP=1 -f "${SCRIPT_DIR}/migrations/009_club_lifecycle_equipment_didactics.sql"

# Migracion nder-skema idempotent (Blloku 1: kuizet 2-shtresore, motori i niveleve & project_tier)
echo "[dbC] === Te gjitha skemat — migracioni 010_quizzes_levels_progression (user: ${POSTGRES_USER:-postgres}) ==="
PGHOST="$DB_HOST" PGPORT="$DB_PORT" PGDATABASE="$DB_NAME" \
  PGUSER="${POSTGRES_USER:-postgres}" PGPASSWORD="$POSTGRES_PASSWORD" \
  psql -v ON_ERROR_STOP=1 -f "${SCRIPT_DIR}/migrations/010_quizzes_levels_progression.sql"

# Migracion nder-skema idempotent (Blloku 2: Flete-Porosite, Rezervimi i Pajisjeve & Katalogu Publik Match)
echo "[dbC] === Te gjitha skemat — migracioni 011_purchase_orders_reservations_catalog (user: ${POSTGRES_USER:-postgres}) ==="
PGHOST="$DB_HOST" PGPORT="$DB_PORT" PGDATABASE="$DB_NAME" \
  PGUSER="${POSTGRES_USER:-postgres}" PGPASSWORD="$POSTGRES_PASSWORD" \
  psql -v ON_ERROR_STOP=1 -f "${SCRIPT_DIR}/migrations/011_purchase_orders_reservations_catalog.sql"

# Migracion nder-skema idempotent (Perditesimi #40: equipment.reservation_return, catalog per rolet e klubit & indeksi PO)
echo "[dbC] === Te gjitha skemat — migracioni 012_audit_fixes_and_permissions (user: ${POSTGRES_USER:-postgres}) ==="
PGHOST="$DB_HOST" PGPORT="$DB_PORT" PGDATABASE="$DB_NAME" \
  PGUSER="${POSTGRES_USER:-postgres}" PGPASSWORD="$POSTGRES_PASSWORD" \
  psql -v ON_ERROR_STOP=1 -f "${SCRIPT_DIR}/migrations/012_audit_fixes_and_permissions.sql"

# Migracion nder-skema idempotent (Blloku 3: Manuali Zyrtar i Projekteve G1-G6, Alfa-Beta-Release, 3+n, Di-Ben-Reklamon & Komisioni)
echo "[dbC] === Te gjitha skemat — migracioni 013_official_project_manual_gates_commission (user: ${POSTGRES_USER:-postgres}) ==="
PGHOST="$DB_HOST" PGPORT="$DB_PORT" PGDATABASE="$DB_NAME" \
  PGUSER="${POSTGRES_USER:-postgres}" PGPASSWORD="$POSTGRES_PASSWORD" \
  psql -v ON_ERROR_STOP=1 -f "${SCRIPT_DIR}/migrations/013_official_project_manual_gates_commission.sql"

# Migracion nder-skema idempotent (Perditesimi #43: club.departments, kufijte dinamike & department_id)
echo "[dbC] === Te gjitha skemat — migracioni 014_departments_and_dynamic_limits (user: ${POSTGRES_USER:-postgres}) ==="
PGHOST="$DB_HOST" PGPORT="$DB_PORT" PGDATABASE="$DB_NAME" \
  PGUSER="${POSTGRES_USER:-postgres}" PGPASSWORD="$POSTGRES_PASSWORD" \
  psql -v ON_ERROR_STOP=1 -f "${SCRIPT_DIR}/migrations/014_departments_and_dynamic_limits.sql"

if [[ "${RUN_BACKUP_GRANT_SYNC:-false}" == "true" ]]; then
  echo "[dbC] Po ri-konfirmoj lejet read-only per ${BACKUP_DB_USER:-backup_reader}..."
  PGHOST="$DB_HOST" PGPORT="$DB_PORT" PGDATABASE="$DB_NAME" \
    PGUSER="${POSTGRES_USER:-postgres}" PGPASSWORD="$POSTGRES_PASSWORD" \
    psql -v ON_ERROR_STOP=1 -v backup_user="${BACKUP_DB_USER:-backup_reader}" <<'EOSQL'
GRANT USAGE ON SCHEMA auth, route, club, core TO :"backup_user";
GRANT SELECT ON ALL TABLES IN SCHEMA auth, route, club, core TO :"backup_user";
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA auth, route, club, core TO :"backup_user";
EOSQL
fi

echo "[dbC] Te gjitha migracionet dhe seed data perfunduan me sukses."
