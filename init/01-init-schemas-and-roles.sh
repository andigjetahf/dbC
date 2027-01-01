#!/bin/sh
set -eu

# ==============================================================================
# 01-init-schemas-and-roles.sh (dbC — PostgreSQL 16)
# Krijon 4 skema te izoluara (auth, route, club, core), 4 perdorues sherbimi
# me leje strikte vetem mbi skemen perkatese, dhe 1 perdorues read-only per
# backupC (backup_reader) pa pasur nevoje per superuser password.
#
# Ekzekutohet automatikisht nga entrypoint-i zyrtar postgres vetem kur volume
# eshte bosh. Mund te riekzekutohet edhe manualisht (eshte idempotent).
# ==============================================================================

psql -v ON_ERROR_STOP=1 \
  --username "$POSTGRES_USER" \
  --dbname "$POSTGRES_DB" \
  -v db_name="$POSTGRES_DB" \
  -v auth_user="${AUTH_DB_USER:-auth_user}" \
  -v auth_pw="$AUTH_DB_PASSWORD" \
  -v route_user="${ROUTE_DB_USER:-route_user}" \
  -v route_pw="$ROUTE_DB_PASSWORD" \
  -v club_user="${CLUB_DB_USER:-club_user}" \
  -v club_pw="$CLUB_DB_PASSWORD" \
  -v core_user="${CORE_DB_USER:-core_user}" \
  -v core_pw="$CORE_DB_PASSWORD" \
  -v backup_user="${BACKUP_DB_USER:-backup_reader}" \
  -v backup_pw="$BACKUP_DB_PASSWORD" <<'EOSQL'

-- Extension baze per UUID/crypto (PostgreSQL 16 ka edhe gen_random_uuid() nativ)
CREATE EXTENSION IF NOT EXISTS pgcrypto SCHEMA public;

-- Hiq privilegjet e tepërta nga PUBLIC
REVOKE ALL ON DATABASE :"db_name" FROM PUBLIC;
REVOKE CREATE ON SCHEMA public FROM PUBLIC;

-- Krijo ose perditeso rolet ne menyre idempotente
SELECT NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = :'auth_user') AS create_auth \gset
\if :create_auth
  CREATE ROLE :"auth_user" LOGIN PASSWORD :'auth_pw' NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT;
\else
  ALTER ROLE :"auth_user" WITH LOGIN PASSWORD :'auth_pw';
\endif

SELECT NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = :'route_user') AS create_route \gset
\if :create_route
  CREATE ROLE :"route_user" LOGIN PASSWORD :'route_pw' NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT;
\else
  ALTER ROLE :"route_user" WITH LOGIN PASSWORD :'route_pw';
\endif

SELECT NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = :'club_user') AS create_club \gset
\if :create_club
  CREATE ROLE :"club_user" LOGIN PASSWORD :'club_pw' NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT;
\else
  ALTER ROLE :"club_user" WITH LOGIN PASSWORD :'club_pw';
\endif

SELECT NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = :'core_user') AS create_core \gset
\if :create_core
  CREATE ROLE :"core_user" LOGIN PASSWORD :'core_pw' NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT;
\else
  ALTER ROLE :"core_user" WITH LOGIN PASSWORD :'core_pw';
\endif

SELECT NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = :'backup_user') AS create_backup \gset
\if :create_backup
  CREATE ROLE :"backup_user" LOGIN PASSWORD :'backup_pw' NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT;
\else
  ALTER ROLE :"backup_user" WITH LOGIN PASSWORD :'backup_pw';
\endif

-- Qasje CONNECT ne databaze + USAGE read-only mbi public (per extensions)
GRANT CONNECT, TEMPORARY ON DATABASE :"db_name" TO :"auth_user", :"route_user", :"club_user", :"core_user";
GRANT CONNECT ON DATABASE :"db_name" TO :"backup_user";
GRANT USAGE ON SCHEMA public TO :"auth_user", :"route_user", :"club_user", :"core_user", :"backup_user";

-- Krijo 4 skemat e izoluara me pronesi te dedikuar
CREATE SCHEMA IF NOT EXISTS auth AUTHORIZATION :"auth_user";
CREATE SCHEMA IF NOT EXISTS route AUTHORIZATION :"route_user";
CREATE SCHEMA IF NOT EXISTS club AUTHORIZATION :"club_user";
CREATE SCHEMA IF NOT EXISTS core AUTHORIZATION :"core_user";

-- Izolim strikt nder-skema (hiq cdo privilegj nga PUBLIC dhe rolet e tjera)
REVOKE ALL ON SCHEMA auth FROM PUBLIC, :"route_user", :"club_user", :"core_user";
REVOKE ALL ON SCHEMA route FROM PUBLIC, :"auth_user", :"club_user", :"core_user";
REVOKE ALL ON SCHEMA club FROM PUBLIC, :"auth_user", :"route_user", :"core_user";
REVOKE ALL ON SCHEMA core FROM PUBLIC, :"auth_user", :"route_user", :"club_user";

-- Search path i parazgjedhur per secilin sherbim
ALTER ROLE :"auth_user" SET search_path = auth, public;
ALTER ROLE :"route_user" SET search_path = route, public;
ALTER ROLE :"club_user" SET search_path = club, public;
ALTER ROLE :"core_user" SET search_path = core, public;

-- Leje vetem read-only per backup_reader (tani dhe per tabelat/sekuencat e ardhshme)
GRANT USAGE ON SCHEMA auth, route, club, core TO :"backup_user";
GRANT SELECT ON ALL TABLES IN SCHEMA auth, route, club, core TO :"backup_user";
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA auth, route, club, core TO :"backup_user";

ALTER DEFAULT PRIVILEGES FOR ROLE :"auth_user" IN SCHEMA auth
  GRANT SELECT ON TABLES TO :"backup_user";
ALTER DEFAULT PRIVILEGES FOR ROLE :"auth_user" IN SCHEMA auth
  GRANT USAGE, SELECT ON SEQUENCES TO :"backup_user";

ALTER DEFAULT PRIVILEGES FOR ROLE :"route_user" IN SCHEMA route
  GRANT SELECT ON TABLES TO :"backup_user";
ALTER DEFAULT PRIVILEGES FOR ROLE :"route_user" IN SCHEMA route
  GRANT USAGE, SELECT ON SEQUENCES TO :"backup_user";

ALTER DEFAULT PRIVILEGES FOR ROLE :"club_user" IN SCHEMA club
  GRANT SELECT ON TABLES TO :"backup_user";
ALTER DEFAULT PRIVILEGES FOR ROLE :"club_user" IN SCHEMA club
  GRANT USAGE, SELECT ON SEQUENCES TO :"backup_user";

ALTER DEFAULT PRIVILEGES FOR ROLE :"core_user" IN SCHEMA core
  GRANT SELECT ON TABLES TO :"backup_user";
ALTER DEFAULT PRIVILEGES FOR ROLE :"core_user" IN SCHEMA core
  GRANT USAGE, SELECT ON SEQUENCES TO :"backup_user";

EOSQL

echo "[dbC init] 4 skemat (auth, route, club, core) dhe 5 rolet u inicializuan me sukses."
