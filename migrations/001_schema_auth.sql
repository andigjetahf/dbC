-- =============================================================================
-- 001_schema_auth.sql — Skema "auth" (Pronësia: auth_user, CT 142 authC)
-- Përgjegjësi: Profili hije AD, mapimi i grupeve AD, sesionet Refresh dhe audit.
-- Parim: Idempotent, pa fjalëkalime AD, ad_object_guid si çelës i pandryshueshëm.
-- =============================================================================

SET search_path TO auth, public;

-- Gjurmimi i migracioneve të skemës auth
CREATE TABLE IF NOT EXISTS auth.schema_migrations (
    version     VARCHAR(64) PRIMARY KEY,
    applied_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Funksion helper për përditësim automatik të updated_at
CREATE OR REPLACE FUNCTION auth.set_updated_at()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
    NEW.updated_at := NOW();
    RETURN NEW;
END;
$$;

-- -----------------------------------------------------------------------------
-- auth.users — Profili hije i përdoruesve nga Active Directory
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS auth.users (
    id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    ad_object_guid   VARCHAR(128) NOT NULL UNIQUE,
    username         VARCHAR(128) NOT NULL UNIQUE,
    email            VARCHAR(255),
    full_name        VARCHAR(255) NOT NULL,
    school_role      VARCHAR(32)  NOT NULL,
    ad_ou            VARCHAR(255),
    role_version     INTEGER      NOT NULL DEFAULT 1,
    is_active        BOOLEAN      NOT NULL DEFAULT TRUE,
    last_ad_sync_at  TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    created_at       TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    updated_at       TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_auth_users_school_role
        CHECK (school_role IN ('Admin', 'Drejtoria', 'Mesues', 'Nxenes')),
    CONSTRAINT chk_auth_users_role_version
        CHECK (role_version >= 1)
);

COMMENT ON TABLE auth.users IS 'Profili hije i sinkronizuar nga Active Directory; nuk ruan kurrë fjalëkalime AD.';
COMMENT ON COLUMN auth.users.ad_object_guid IS 'Identifikuesi i pandryshueshëm objectGUID nga Active Directory.';
COMMENT ON COLUMN auth.users.role_version IS 'Rritet kur ndryshon school_role për invalidimin e JWT/sesioneve.';

CREATE INDEX IF NOT EXISTS idx_auth_users_school_role ON auth.users (school_role) WHERE is_active = TRUE;
CREATE INDEX IF NOT EXISTS idx_auth_users_ad_ou ON auth.users (ad_ou) WHERE ad_ou IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_auth_users_lower_username ON auth.users (LOWER(username));

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_auth_users_updated_at') THEN
        CREATE TRIGGER trg_auth_users_updated_at
            BEFORE UPDATE ON auth.users
            FOR EACH ROW EXECUTE FUNCTION auth.set_updated_at();
    END IF;
END $$;

-- -----------------------------------------------------------------------------
-- auth.ad_group_mappings — Mapim i konfigurueshëm AD group -> school_role
-- Prioriteti: IT_Admins (4) > Drejtoria (3) > Mesuesit (2) > Nxenesit (1)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS auth.ad_group_mappings (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    ad_group_name       VARCHAR(255) NOT NULL UNIQUE,
    ad_group_dn         VARCHAR(512),
    env_var_key         VARCHAR(64),
    mapped_school_role  VARCHAR(32)  NOT NULL,
    priority            INTEGER      NOT NULL,
    is_active           BOOLEAN      NOT NULL DEFAULT TRUE,
    created_at          TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    updated_at          TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_auth_ad_map_role
        CHECK (mapped_school_role IN ('Admin', 'Drejtoria', 'Mesues', 'Nxenes')),
    CONSTRAINT chk_auth_ad_map_priority
        CHECK (priority >= 1)
);

COMMENT ON TABLE auth.ad_group_mappings IS 'Lidh grupet e Active Directory me rolin bazë të shkollës sipas prioritetit.';
COMMENT ON COLUMN auth.ad_group_mappings.env_var_key IS 'Çelësi .env që lejon override të emrit të grupit AD pa ndryshuar kodin (p.sh. AD_GROUP_DREJTORIA).';

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_auth_ad_group_mappings_updated_at') THEN
        CREATE TRIGGER trg_auth_ad_group_mappings_updated_at
            BEFORE UPDATE ON auth.ad_group_mappings
            FOR EACH ROW EXECUTE FUNCTION auth.set_updated_at();
    END IF;
END $$;

-- -----------------------------------------------------------------------------
-- auth.user_ad_groups — Snapshot i grupeve AD nga sinkronizimi i fundit
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS auth.user_ad_groups (
    user_id     UUID         NOT NULL REFERENCES auth.users (id) ON DELETE CASCADE,
    group_name  VARCHAR(255) NOT NULL,
    group_dn    VARCHAR(512),
    synced_at   TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    PRIMARY KEY (user_id, group_name)
);

COMMENT ON TABLE auth.user_ad_groups IS 'Grupet AD të lexuara në login-in e fundit për auditim dhe debugging.';

CREATE INDEX IF NOT EXISTS idx_auth_user_ad_groups_name ON auth.user_ad_groups (group_name);

-- -----------------------------------------------------------------------------
-- auth.refresh_sessions — Sesionet aktive Refresh Token (hash SHA-256)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS auth.refresh_sessions (
    id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id           UUID         NOT NULL REFERENCES auth.users (id) ON DELETE CASCADE,
    family_id         UUID         NOT NULL DEFAULT gen_random_uuid(),
    token_hash        CHAR(64)     NOT NULL UNIQUE,
    replaced_by_id    UUID         REFERENCES auth.refresh_sessions (id) ON DELETE SET NULL,
    device_info       VARCHAR(512),
    ip_address        INET,
    expires_at        TIMESTAMPTZ  NOT NULL,
    revoked_at        TIMESTAMPTZ,
    revoked_reason    VARCHAR(128),
    created_at        TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_auth_refresh_expiry CHECK (expires_at > created_at)
);

COMMENT ON TABLE auth.refresh_sessions IS 'Ruan vetëm SHA-256 hash të refresh token; family_id suporton reuse detection.';

CREATE INDEX IF NOT EXISTS idx_auth_refresh_active_user
    ON auth.refresh_sessions (user_id, expires_at)
    WHERE revoked_at IS NULL;
CREATE INDEX IF NOT EXISTS idx_auth_refresh_family ON auth.refresh_sessions (family_id);

-- -----------------------------------------------------------------------------
-- auth.auth_audit_logs — Audit log i hyrjeve/daljeve dhe ndryshimeve AD
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS auth.auth_audit_logs (
    id                  BIGSERIAL    PRIMARY KEY,
    user_id             UUID         REFERENCES auth.users (id) ON DELETE SET NULL,
    username_attempted  VARCHAR(128) NOT NULL,
    event_type          VARCHAR(48)  NOT NULL,
    ip_address          INET,
    user_agent          VARCHAR(512),
    details             JSONB        NOT NULL DEFAULT '{}'::jsonb,
    created_at          TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_auth_audit_event
        CHECK (event_type IN (
            'login_ok', 'login_fail', 'logout', 'logout_all',
            'token_refresh', 'token_reuse_detected', 'role_sync', 'ad_mapping_updated'
        ))
);

COMMENT ON TABLE auth.auth_audit_logs IS 'Historik i pandryshueshëm i ngjarjeve të autentikimit.';

CREATE INDEX IF NOT EXISTS idx_auth_audit_created_at ON auth.auth_audit_logs (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_auth_audit_user ON auth.auth_audit_logs (user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_auth_audit_event ON auth.auth_audit_logs (event_type, created_at DESC);

INSERT INTO auth.schema_migrations (version)
VALUES ('001_schema_auth')
ON CONFLICT (version) DO NOTHING;
