-- =============================================================================
-- 004_schema_core.sql — Skema "core" (Pronësia: core_user, CT 129 backendC)
-- Përgjegjësi: Cilësimet globale, njoftimet in-app, job logs, audit & backups.
-- =============================================================================

SET search_path TO core, public;

CREATE TABLE IF NOT EXISTS core.schema_migrations (
    version     VARCHAR(64) PRIMARY KEY,
    applied_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE OR REPLACE FUNCTION core.set_updated_at()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
    NEW.updated_at := NOW();
    RETURN NEW;
END;
$$;

-- -----------------------------------------------------------------------------
-- core.system_settings — Parametrat globalë të konfigurueshëm pa ri-deploy
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS core.system_settings (
    key          VARCHAR(96) PRIMARY KEY,
    value        JSONB       NOT NULL,
    description  TEXT        NOT NULL DEFAULT '',
    is_public    BOOLEAN     NOT NULL DEFAULT FALSE,
    updated_by   UUID,       -- UUID logjik -> auth.users.id
    updated_at   TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

COMMENT ON TABLE core.system_settings IS 'Cilësimet globale (max_clubs_per_student, max_upload_size_mb, allowed_upload_extensions, etj.).';

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_core_system_settings_updated_at') THEN
        CREATE TRIGGER trg_core_system_settings_updated_at
            BEFORE UPDATE ON core.system_settings
            FOR EACH ROW EXECUTE FUNCTION core.set_updated_at();
    END IF;
END $$;

-- -----------------------------------------------------------------------------
-- core.notifications — Njoftimet in-app (Faza 1) + SMTP plug-and-play (ADR-016)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS core.notifications (
    id                 UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    recipient_user_id  UUID         NOT NULL, -- UUID logjik -> auth.users.id
    category           VARCHAR(32)  NOT NULL,
    title              VARCHAR(255) NOT NULL,
    body               TEXT         NOT NULL,
    payload            JSONB        NOT NULL DEFAULT '{}'::jsonb,
    channel_email_sent BOOLEAN      NOT NULL DEFAULT FALSE,
    is_read            BOOLEAN      NOT NULL DEFAULT FALSE,
    read_at            TIMESTAMPTZ,
    created_at         TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_core_notif_category
        CHECK (category IN ('enrollment', 'submission', 'evaluation', 'material', 'system')),
    CONSTRAINT chk_core_notif_read
        CHECK ((is_read = FALSE AND read_at IS NULL) OR is_read = TRUE)
);

COMMENT ON TABLE core.notifications IS 'Njoftimet in-app; channel_email_sent përdoret kur SMTP_ENABLED=true në worker.';

CREATE INDEX IF NOT EXISTS idx_core_notif_recipient_unread
    ON core.notifications (recipient_user_id, created_at DESC)
    WHERE is_read = FALSE;
CREATE INDEX IF NOT EXISTS idx_core_notif_recipient_all
    ON core.notifications (recipient_user_id, created_at DESC);

-- -----------------------------------------------------------------------------
-- core.background_jobs_log — Monitorimi i detyrave të queueC (Redis/BullMQ)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS core.background_jobs_log (
    id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    job_type       VARCHAR(64)  NOT NULL,
    queue_job_id   VARCHAR(128) NOT NULL,
    status         VARCHAR(16)  NOT NULL,
    error_message  TEXT,
    started_at     TIMESTAMPTZ,
    finished_at    TIMESTAMPTZ,
    created_at     TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_core_job_status CHECK (status IN ('queued', 'running', 'completed', 'failed'))
);

COMMENT ON TABLE core.background_jobs_log IS 'Gjurmimi i detyrave në sfond (scheduled_publish, notification_dispatch, orphan_cleanup, archive_year).';

CREATE INDEX IF NOT EXISTS idx_core_jobs_type_status ON core.background_jobs_log (job_type, status, created_at DESC);

-- -----------------------------------------------------------------------------
-- core.global_audit_logs — Audit log i unifikuar i platformës
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS core.global_audit_logs (
    id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    actor_id       UUID,
    service        VARCHAR(32)  NOT NULL,
    action         VARCHAR(96)  NOT NULL,
    resource_type  VARCHAR(64)  NOT NULL,
    resource_id    VARCHAR(128),
    metadata       JSONB        NOT NULL DEFAULT '{}'::jsonb,
    created_at     TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_core_audit_service
        CHECK (service IN ('backendC', 'clubC', 'authC', 'routeC', 'backupC', 'worker'))
);

COMMENT ON TABLE core.global_audit_logs IS 'Audit log i centralizuar i veprimeve administrative dhe funksionale.';

CREATE INDEX IF NOT EXISTS idx_core_audit_created ON core.global_audit_logs (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_core_audit_service_action ON core.global_audit_logs (service, action, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_core_audit_actor ON core.global_audit_logs (actor_id, created_at DESC) WHERE actor_id IS NOT NULL;

-- -----------------------------------------------------------------------------
-- core.backup_runs — Statusi i ekzekutimeve nga CT 149 backupC
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS core.backup_runs (
    id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    target        VARCHAR(32)  NOT NULL,
    status        VARCHAR(16)  NOT NULL,
    size_bytes    BIGINT       NOT NULL DEFAULT 0,
    artifact_ref  TEXT         NOT NULL DEFAULT '',
    checksum      CHAR(64),
    started_at    TIMESTAMPTZ  NOT NULL,
    finished_at   TIMESTAMPTZ  NOT NULL,
    created_at    TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_core_backup_target CHECK (target IN ('postgres', 'minio', 'configs', 'rotation', 'init')),
    CONSTRAINT chk_core_backup_status CHECK (status IN ('ok', 'failed')),
    CONSTRAINT chk_core_backup_size CHECK (size_bytes >= 0)
);

COMMENT ON TABLE core.backup_runs IS 'Raportet e backup-it të dërguara nga backupC përmes POST /internal/backups/report.';

CREATE INDEX IF NOT EXISTS idx_core_backup_runs_target ON core.backup_runs (target, created_at DESC);

INSERT INTO core.schema_migrations (version)
VALUES ('004_schema_core')
ON CONFLICT (version) DO NOTHING;
