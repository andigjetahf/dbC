-- =============================================================================
-- 006_session_active_role.sql — Roli aktiv per sesion (Multi-Group) & audit 'role_switch'
-- 1) Shton kolonen active_role ne auth.refresh_sessions qe kalimi i perkohshem
--    mes roleve AD te mbijetoje rinisjen e Redis dhe refresh-in e JWT pa ndotur
--    auth.users.school_role (i cili mbetet roli zyrtar/maksimal nga AD).
-- 2) Shton eventin 'role_switch' ne chk_auth_audit_event te auth.auth_audit_logs.
-- Parim: 100% idempotent (mund te riekzekutohet pa gabime).
-- =============================================================================

SET search_path TO auth, public;

-- 1. Shto kolonen active_role vetem nese nuk ekziston ende
ALTER TABLE auth.refresh_sessions
    ADD COLUMN IF NOT EXISTS active_role VARCHAR(32);

-- Shto constraint-in CHECK per active_role vetem nese nuk ekziston ende
DO $$ BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_constraint
        WHERE conname = 'chk_auth_refresh_active_role'
          AND conrelid = 'auth.refresh_sessions'::regclass
    ) THEN
        ALTER TABLE auth.refresh_sessions
            ADD CONSTRAINT chk_auth_refresh_active_role
            CHECK (
                active_role IS NULL
                OR active_role IN ('Admin', 'Drejtoria', 'Mesues', 'Nxenes')
            );
    END IF;
END $$;

COMMENT ON COLUMN auth.refresh_sessions.active_role IS
    'Roli aktiv i zgjedhur per kete sesion (Multi-Group); NULL nenkupton rolin maksimal nga auth.users.school_role.';

-- 2. Zgjero chk_auth_audit_event me eventin e ri 'role_switch' (pa hequr vlerat ekzistuese)
ALTER TABLE auth.auth_audit_logs
    DROP CONSTRAINT IF EXISTS chk_auth_audit_event;

ALTER TABLE auth.auth_audit_logs
    ADD CONSTRAINT chk_auth_audit_event
    CHECK (event_type IN (
        'login_ok', 'login_fail', 'logout', 'logout_all',
        'token_refresh', 'token_reuse_detected', 'role_sync',
        'ad_mapping_updated', 'role_switch'
    ));

-- 3. Regjistro versionin e migracionit ne auth.schema_migrations
INSERT INTO auth.schema_migrations (version)
VALUES ('006_session_active_role')
ON CONFLICT (version) DO NOTHING;
