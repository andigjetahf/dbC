-- =============================================================================
-- 003_schema_club.sql — Skema "club" (Pronësia: club_user, CT 145 clubC)
-- Përgjegjësi: Vitet shkollore, klubet, anëtarësimet, kërkesat, modulet,
-- materialet, projektet, ekipet, dorëzimet/versionet, skedarët MinIO, vlerësimet.
-- =============================================================================

SET search_path TO club, public;

CREATE TABLE IF NOT EXISTS club.schema_migrations (
    version     VARCHAR(64) PRIMARY KEY,
    applied_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE OR REPLACE FUNCTION club.set_updated_at()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
    NEW.updated_at := NOW();
    RETURN NEW;
END;
$$;

-- -----------------------------------------------------------------------------
-- club.academic_years — Vitet shkollore dhe cikli i arkivimit
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS club.academic_years (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    code        VARCHAR(32) NOT NULL UNIQUE, -- p.sh. '2026-2027'
    starts_on   DATE        NOT NULL,
    ends_on     DATE        NOT NULL,
    status      VARCHAR(16) NOT NULL DEFAULT 'planned',
    created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_club_year_dates CHECK (ends_on > starts_on),
    CONSTRAINT chk_club_year_status CHECK (status IN ('planned', 'active', 'archived'))
);

COMMENT ON TABLE club.academic_years IS 'Vitet shkollore; vetëm një vit mund të jetë active në të njëjtën kohë.';

-- Vetëm 1 vit shkollor aktiv në të njëjtën kohë
CREATE UNIQUE INDEX IF NOT EXISTS uq_club_academic_years_single_active
    ON club.academic_years (status)
    WHERE status = 'active';

-- -----------------------------------------------------------------------------
-- club.clubs — Klubet e shkollës
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS club.clubs (
    id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    academic_year_id  UUID         NOT NULL REFERENCES club.academic_years (id) ON DELETE RESTRICT,
    slug              VARCHAR(128) NOT NULL,
    name              VARCHAR(200) NOT NULL,
    description       TEXT         NOT NULL DEFAULT '',
    category          VARCHAR(64)  NOT NULL DEFAULT 'general',
    enrollment_mode   VARCHAR(16)  NOT NULL DEFAULT 'approval',
    max_members       INTEGER,
    status            VARCHAR(16)  NOT NULL DEFAULT 'active',
    created_by        UUID         NOT NULL, -- UUID logjik -> auth.users.id
    archived_at       TIMESTAMPTZ,
    created_at        TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    updated_at        TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_club_year_slug UNIQUE (academic_year_id, slug),
    CONSTRAINT chk_club_enrollment_mode CHECK (enrollment_mode IN ('open', 'approval', 'closed')),
    CONSTRAINT chk_club_max_members CHECK (max_members IS NULL OR max_members > 0),
    CONSTRAINT chk_club_status CHECK (status IN ('draft', 'active', 'archived')),
    CONSTRAINT chk_club_archived_at CHECK ((status = 'archived' AND archived_at IS NOT NULL) OR status <> 'archived')
);

COMMENT ON TABLE club.clubs IS 'Klubet e shkollës; klubet me status archived janë read-only (409 CLUB_ARCHIVED).';

CREATE INDEX IF NOT EXISTS idx_club_clubs_year_status ON club.clubs (academic_year_id, status);
CREATE INDEX IF NOT EXISTS idx_club_clubs_category ON club.clubs (category) WHERE status = 'active';

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_club_clubs_updated_at') THEN
        CREATE TRIGGER trg_club_clubs_updated_at
            BEFORE UPDATE ON club.clubs
            FOR EACH ROW EXECUTE FUNCTION club.set_updated_at();
    END IF;
END $$;

-- -----------------------------------------------------------------------------
-- club.club_members — Anëtarësimet (cache sinkronizuar me routeC + historik)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS club.club_members (
    id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    club_id      UUID        NOT NULL REFERENCES club.clubs (id) ON DELETE CASCADE,
    user_id      UUID        NOT NULL, -- UUID logjik -> auth.users.id
    member_role  VARCHAR(24) NOT NULL DEFAULT 'student',
    status       VARCHAR(16) NOT NULL DEFAULT 'active',
    joined_via   VARCHAR(16) NOT NULL,
    added_by     UUID,                 -- UUID logjik -> auth.users.id
    joined_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    left_at      TIMESTAMPTZ,
    CONSTRAINT chk_club_member_role CHECK (member_role IN ('teacher', 'coordinator', 'student')),
    CONSTRAINT chk_club_member_status CHECK (status IN ('active', 'left', 'removed')),
    CONSTRAINT chk_club_member_via CHECK (joined_via IN ('self', 'approval', 'manual')),
    CONSTRAINT chk_club_member_left_at CHECK ((status = 'active' AND left_at IS NULL) OR status <> 'active')
);

COMMENT ON TABLE club.club_members IS 'Anëtarësimet aktuale dhe historike në klube; unike vetëm për status active.';

-- Indeks unik parcial: një përdorues mund të jetë vetëm 1 herë aktiv në të njëjtin klub
CREATE UNIQUE INDEX IF NOT EXISTS uq_club_members_active
    ON club.club_members (club_id, user_id)
    WHERE status = 'active';

CREATE INDEX IF NOT EXISTS idx_club_members_user_active
    ON club.club_members (user_id)
    WHERE status = 'active';
CREATE INDEX IF NOT EXISTS idx_club_members_club_role_active
    ON club.club_members (club_id, member_role)
    WHERE status = 'active';

-- -----------------------------------------------------------------------------
-- club.enrollment_requests — Kërkesat për anëtarësim (për modalitetin approval)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS club.enrollment_requests (
    id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    club_id       UUID        NOT NULL REFERENCES club.clubs (id) ON DELETE CASCADE,
    user_id       UUID        NOT NULL, -- UUID logjik -> auth.users.id
    student_note  TEXT        NOT NULL DEFAULT '',
    status        VARCHAR(16) NOT NULL DEFAULT 'pending',
    reviewed_by   UUID,                 -- UUID logjik -> auth.users.id
    review_note   TEXT        NOT NULL DEFAULT '',
    reviewed_at   TIMESTAMPTZ,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_club_enroll_status CHECK (status IN ('pending', 'approved', 'rejected', 'cancelled'))
);

COMMENT ON TABLE club.enrollment_requests IS 'Historiku i kërkesave për hyrje në klube pa ndotur numërimin e club_members aktivë.';

-- Maksimumi 1 kërkesë pending për të njëjtin nxënës dhe klub
CREATE UNIQUE INDEX IF NOT EXISTS uq_club_enrollment_pending
    ON club.enrollment_requests (club_id, user_id)
    WHERE status = 'pending';

CREATE INDEX IF NOT EXISTS idx_club_enrollment_club_status
    ON club.enrollment_requests (club_id, status, created_at DESC);

-- -----------------------------------------------------------------------------
-- club.modules — Modulet / Temat mësimore brenda klubit
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS club.modules (
    id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    club_id      UUID         NOT NULL REFERENCES club.clubs (id) ON DELETE CASCADE,
    title        VARCHAR(200) NOT NULL,
    description  TEXT         NOT NULL DEFAULT '',
    sort_order   INTEGER      NOT NULL DEFAULT 0,
    created_by   UUID         NOT NULL,
    created_at   TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    updated_at   TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_club_module_sort CHECK (sort_order >= 0)
);

COMMENT ON TABLE club.modules IS 'Organizimi tematik i materialeve (p.sh. Java 1: Hyrje në Robotikë).';

CREATE INDEX IF NOT EXISTS idx_club_modules_club_order ON club.modules (club_id, sort_order);

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_club_modules_updated_at') THEN
        CREATE TRIGGER trg_club_modules_updated_at
            BEFORE UPDATE ON club.modules
            FOR EACH ROW EXECUTE FUNCTION club.set_updated_at();
    END IF;
END $$;

-- -----------------------------------------------------------------------------
-- club.materials — Materialet mësimore me 3 nivele dukshmërie (plus draft/scheduled)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS club.materials (
    id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    club_id       UUID         NOT NULL REFERENCES club.clubs (id) ON DELETE CASCADE,
    module_id     UUID         NOT NULL REFERENCES club.modules (id) ON DELETE CASCADE,
    title         VARCHAR(255) NOT NULL,
    description   TEXT         NOT NULL DEFAULT '',
    visibility    VARCHAR(24)  NOT NULL DEFAULT 'club_only',
    publish_at    TIMESTAMPTZ,
    published_at  TIMESTAMPTZ,
    external_url  TEXT,
    uploaded_by   UUID         NOT NULL,
    status        VARCHAR(16)  NOT NULL DEFAULT 'active',
    created_at    TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    updated_at    TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_club_material_visibility
        CHECK (visibility IN ('club_only', 'school_public', 'draft', 'scheduled')),
    CONSTRAINT chk_club_material_scheduled_date
        CHECK (visibility <> 'scheduled' OR publish_at IS NOT NULL),
    CONSTRAINT chk_club_material_status CHECK (status IN ('active', 'archived'))
);

COMMENT ON TABLE club.materials IS 'Materialet mësimore; visibility=scheduled publikohet automatikisht nga worker-i queueC në publish_at.';

CREATE INDEX IF NOT EXISTS idx_club_materials_club_vis ON club.materials (club_id, visibility, status);
CREATE INDEX IF NOT EXISTS idx_club_materials_module ON club.materials (module_id);
CREATE INDEX IF NOT EXISTS idx_club_materials_scheduled_due
    ON club.materials (publish_at)
    WHERE visibility = 'scheduled' AND published_at IS NULL AND status = 'active';

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_club_materials_updated_at') THEN
        CREATE TRIGGER trg_club_materials_updated_at
            BEFORE UPDATE ON club.materials
            FOR EACH ROW EXECUTE FUNCTION club.set_updated_at();
    END IF;
END $$;

-- -----------------------------------------------------------------------------
-- club.projects — Projektet individuale ose në grup (2-5 nxënës)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS club.projects (
    id                    UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    club_id               UUID         NOT NULL REFERENCES club.clubs (id) ON DELETE CASCADE,
    academic_year_id      UUID         NOT NULL REFERENCES club.academic_years (id) ON DELETE RESTRICT,
    title                 VARCHAR(255) NOT NULL,
    description           TEXT         NOT NULL DEFAULT '',
    project_type          VARCHAR(16)  NOT NULL,
    min_team_size         INTEGER      NOT NULL DEFAULT 1,
    max_team_size         INTEGER      NOT NULL DEFAULT 1,
    visibility            VARCHAR(24)  NOT NULL DEFAULT 'club_only',
    current_status        VARCHAR(24)  NOT NULL DEFAULT 'draft',
    due_at                TIMESTAMPTZ,
    latest_submission_id  UUID,
    created_by            UUID         NOT NULL,
    created_at            TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    updated_at            TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_club_project_type CHECK (project_type IN ('individual', 'group')),
    CONSTRAINT chk_club_project_team_bounds CHECK (
        min_team_size >= 1
        AND max_team_size >= min_team_size
        AND (
            (project_type = 'individual' AND min_team_size = 1 AND max_team_size = 1)
            OR (project_type = 'group' AND min_team_size >= 2 AND max_team_size <= 5)
        )
    ),
    CONSTRAINT chk_club_project_visibility CHECK (visibility IN ('club_only', 'school_public')),
    CONSTRAINT chk_club_project_status
        CHECK (current_status IN ('draft', 'submitted', 'needs_revision', 'approved', 'evaluated'))
);

COMMENT ON TABLE club.projects IS 'Projektet individuale ose në grup (ekipe 2-5 nxënës të të njëjtit klub).';

CREATE INDEX IF NOT EXISTS idx_club_projects_club_status ON club.projects (club_id, current_status);
CREATE INDEX IF NOT EXISTS idx_club_projects_year ON club.projects (academic_year_id);

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_club_projects_updated_at') THEN
        CREATE TRIGGER trg_club_projects_updated_at
            BEFORE UPDATE ON club.projects
            FOR EACH ROW EXECUTE FUNCTION club.set_updated_at();
    END IF;
END $$;

-- -----------------------------------------------------------------------------
-- club.project_members — Ekipi i projektit
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS club.project_members (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id  UUID        NOT NULL REFERENCES club.projects (id) ON DELETE CASCADE,
    user_id     UUID        NOT NULL,
    team_role   VARCHAR(16) NOT NULL DEFAULT 'member',
    joined_at   TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_club_project_member UNIQUE (project_id, user_id),
    CONSTRAINT chk_club_project_team_role CHECK (team_role IN ('leader', 'member'))
);

COMMENT ON TABLE club.project_members IS 'Anëtarët e ekipit; validimi 2-5 anëtarë aktivë të klubit kryhet në tranzicionin Draft -> Submitted.';

CREATE INDEX IF NOT EXISTS idx_club_project_members_user ON club.project_members (user_id);

-- -----------------------------------------------------------------------------
-- club.project_submissions — Versionet e dorëzimit (v1, v2, ... snapshot)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS club.project_submissions (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id      UUID        NOT NULL REFERENCES club.projects (id) ON DELETE CASCADE,
    version_number  INTEGER     NOT NULL,
    summary_note    TEXT        NOT NULL DEFAULT '',
    status          VARCHAR(24) NOT NULL DEFAULT 'draft',
    submitted_by    UUID        NOT NULL,
    submitted_at    TIMESTAMPTZ,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_club_submission_version UNIQUE (project_id, version_number),
    CONSTRAINT chk_club_submission_ver_pos CHECK (version_number >= 1),
    CONSTRAINT chk_club_submission_status
        CHECK (status IN ('draft', 'submitted', 'needs_revision', 'approved', 'evaluated')),
    CONSTRAINT chk_club_submission_submitted_at
        CHECK (status = 'draft' OR submitted_at IS NOT NULL)
);

COMMENT ON TABLE club.project_submissions IS 'Çdo dorëzim (v1, v2, ...) është snapshot i pandryshueshëm pas kalimit në submitted.';

CREATE INDEX IF NOT EXISTS idx_club_submissions_project ON club.project_submissions (project_id, version_number DESC);

-- Lidh FK projects.latest_submission_id pasi ekziston tabela project_submissions
DO $$ BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint WHERE conname = 'fk_club_projects_latest_submission'
    ) THEN
        ALTER TABLE club.projects
            ADD CONSTRAINT fk_club_projects_latest_submission
            FOREIGN KEY (latest_submission_id)
            REFERENCES club.project_submissions (id)
            ON DELETE SET NULL;
    END IF;
END $$;

-- -----------------------------------------------------------------------------
-- club.project_links — Linqe të jashtme (GitHub, Figma, Google Drive, YouTube)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS club.project_links (
    id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id     UUID         NOT NULL REFERENCES club.projects (id) ON DELETE CASCADE,
    submission_id  UUID         REFERENCES club.project_submissions (id) ON DELETE SET NULL,
    link_type      VARCHAR(24)  NOT NULL,
    url            TEXT         NOT NULL,
    label          VARCHAR(200) NOT NULL DEFAULT '',
    created_at     TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_club_link_type
        CHECK (link_type IN ('github', 'figma', 'gdrive', 'youtube', 'other')),
    CONSTRAINT chk_club_link_scheme
        CHECK (url ~* '^https?://')
);

COMMENT ON TABLE club.project_links IS 'Linqe të jashtme të lidhura me projektin ose snapshot-in e dorëzimit.';

CREATE INDEX IF NOT EXISTS idx_club_links_project ON club.project_links (project_id);
CREATE INDEX IF NOT EXISTS idx_club_links_submission ON club.project_links (submission_id) WHERE submission_id IS NOT NULL;

-- -----------------------------------------------------------------------------
-- club.stored_files — Metadatat e skedarëve të ruajtur në MinIO (storageC)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS club.stored_files (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    club_id             UUID         NOT NULL REFERENCES club.clubs (id) ON DELETE CASCADE,
    owner_type          VARCHAR(24)  NOT NULL,
    owner_id            UUID         NOT NULL,
    logical_file_key    UUID         NOT NULL DEFAULT gen_random_uuid(),
    version_seq         INTEGER      NOT NULL DEFAULT 1,
    original_filename   VARCHAR(255) NOT NULL,
    mime_type           VARCHAR(128) NOT NULL,
    size_bytes          BIGINT       NOT NULL,
    checksum_sha256     CHAR(64),
    storage_bucket      VARCHAR(128) NOT NULL,
    storage_object_key  TEXT         NOT NULL,
    storage_version_id  VARCHAR(255),
    upload_status       VARCHAR(16)  NOT NULL DEFAULT 'pending',
    uploaded_by         UUID         NOT NULL,
    created_at          TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_club_file_owner_type CHECK (owner_type IN ('material', 'submission')),
    CONSTRAINT chk_club_file_version_seq CHECK (version_seq >= 1),
    CONSTRAINT chk_club_file_size CHECK (size_bytes > 0),
    CONSTRAINT chk_club_file_bucket CHECK (storage_bucket IN ('club-materials', 'student-projects')),
    CONSTRAINT chk_club_file_status CHECK (upload_status IN ('pending', 'available', 'failed', 'deleted')),
    CONSTRAINT uq_club_file_logical_version UNIQUE (logical_file_key, version_seq)
);

COMMENT ON TABLE club.stored_files IS 'Lidhja mes PostgreSQL dhe objekteve/versioneve MinIO (storage_version_id).';

CREATE INDEX IF NOT EXISTS idx_club_files_owner ON club.stored_files (owner_type, owner_id, upload_status);
CREATE INDEX IF NOT EXISTS idx_club_files_club ON club.stored_files (club_id);
CREATE INDEX IF NOT EXISTS idx_club_files_pending_cleanup
    ON club.stored_files (created_at)
    WHERE upload_status = 'pending';

-- -----------------------------------------------------------------------------
-- club.evaluations — Vlerësimet e lidhura me një version specifik dorëzimi
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS club.evaluations (
    id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    submission_id  UUID          NOT NULL REFERENCES club.project_submissions (id) ON DELETE CASCADE,
    evaluator_id   UUID          NOT NULL, -- UUID logjik -> auth.users.id
    decision       VARCHAR(24)   NOT NULL,
    score          NUMERIC(6, 2),
    max_score      NUMERIC(6, 2),
    level          VARCHAR(64),
    feedback_text  TEXT          NOT NULL DEFAULT '',
    created_at     TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_club_eval_decision CHECK (decision IN ('needs_revision', 'approved', 'evaluated')),
    CONSTRAINT chk_club_eval_score CHECK (
        score IS NULL
        OR (score >= 0 AND (max_score IS NULL OR (max_score > 0 AND score <= max_score)))
    )
);

COMMENT ON TABLE club.evaluations IS 'Vlerësime tekstuale + pikë/nivel të lidhura me versionin exact të dorëzimit.';

CREATE INDEX IF NOT EXISTS idx_club_eval_submission ON club.evaluations (submission_id, created_at DESC);

INSERT INTO club.schema_migrations (version)
VALUES ('003_schema_club')
ON CONFLICT (version) DO NOTHING;
