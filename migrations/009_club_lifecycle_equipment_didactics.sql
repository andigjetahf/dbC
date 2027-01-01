-- =============================================================================
-- 009_club_lifecycle_equipment_didactics.sql — Hapi A (Cikli i Klubit,
-- Pajisjet, Raportet Periodike & Baza Didaktike 2-Shtresore)
-- 1) Skema "route": shton lejet atomike:
--    - equipment.manage          (Admin, Mesues_Primar)
--    - equipment.update_status   (Admin, Mesues_Primar, Mesues_Mentor)
--    - club_report.draft         (Admin, Mesues_Primar, Mesues_Mentor)
--    - club_report.submit        (Admin, Mesues_Primar)
--    - club_report.review        (Admin, Shef_Departamenti)
--    - club.rollover             (Admin, Mesues_Primar)
--    - school_material.manage    (Admin, Shef_Departamenti, Zyra_Mesimore)
--    - material_progress.read_all (Admin, Drejtoria, Shef_Departamenti, Zyra_Mesimore, Mesues_Primar, Mesues_Mentor)
-- 2) Skema "club":
--    - club.clubs: club_lineage_id, previous_club_id, is_rollover, rollover_note
--    - club.club_equipment: inventari teknik i lidhur me club_lineage_id
--    - club.club_reports: raportet periodike (start_of_year, mid_year, final) + snapshots JSONB
--    - club.school_didactic_modules & club.school_didactic_materials (Shtresa 1)
--    - club.materials: target_level & is_required_for_level_up (Shtresa 2)
--    - club.student_school_material_progress & club.student_club_material_progress
--    - club.stored_files: club_id NULL-able per school_material + owner_type 'school_material'/'club_report'
-- 3) Skema "core":
--    - core.notifications: shton kategorine 'club_report'
-- Parim: 100% idempotent. Ekzekutohet si postgres superuser ne nje transaksion.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Skema "route": lejet e reja atomike dhe mapimi i roleve
-- -----------------------------------------------------------------------------
INSERT INTO route.permissions (code, category, description, is_delegable)
VALUES
    ('equipment.manage',           'club',     'CRUD i plotë dhe arkivim i pajisjeve teknike të klubit.', FALSE),
    ('equipment.update_status',    'club',     'Përditësim i gjendjes dhe shënimeve të pajisjeve nga mentori.', FALSE),
    ('club_report.draft',          'report',   'Krijim dhe editim i draft-raporteve periodike të klubit.', FALSE),
    ('club_report.submit',         'report',   'Dorëzim zyrtar i raporteve periodike te Shef Departamenti.', FALSE),
    ('club_report.review',         'report',   'Miratim ose kthim për rishikim i raporteve periodike të klubeve.', FALSE),
    ('club.rollover',              'club',     'Bartja e klubit ekzistues në një vit të ri shkollor (planned).', FALSE),
    ('school_material.manage',     'material', 'Menaxhim i plotë i Bazave Didaktike të Përgjithshme (Shtresa 1).', FALSE),
    ('material_progress.read_all', 'material', 'Lexim i progresit të leximit të materialeve nga nxënësit.', FALSE)
ON CONFLICT (code) DO NOTHING;

WITH mapping (role_code, perm_code) AS (
    VALUES
        -- Admin merr te gjitha lejet e reja
        ('Admin', 'equipment.manage'),
        ('Admin', 'equipment.update_status'),
        ('Admin', 'club_report.draft'),
        ('Admin', 'club_report.submit'),
        ('Admin', 'club_report.review'),
        ('Admin', 'club.rollover'),
        ('Admin', 'school_material.manage'),
        ('Admin', 'material_progress.read_all'),
        -- Drejtoria: lexim progresi i materialeve
        ('Drejtoria', 'material_progress.read_all'),
        -- Shef_Departamenti: miratim raportesh + Shtresa 1 + lexim progresi
        ('Shef_Departamenti', 'club_report.review'),
        ('Shef_Departamenti', 'school_material.manage'),
        ('Shef_Departamenti', 'material_progress.read_all'),
        -- Zyra_Mesimore: Shtresa 1 + lexim progresi
        ('Zyra_Mesimore', 'school_material.manage'),
        ('Zyra_Mesimore', 'material_progress.read_all'),
        -- Mesues_Primar: pajisje CRUD, raporte draft/submit, rollover, lexim progresi
        ('Mesues_Primar', 'equipment.manage'),
        ('Mesues_Primar', 'equipment.update_status'),
        ('Mesues_Primar', 'club_report.draft'),
        ('Mesues_Primar', 'club_report.submit'),
        ('Mesues_Primar', 'club.rollover'),
        ('Mesues_Primar', 'material_progress.read_all'),
        -- Mesues_Mentor: perditesim gjendjeje pajisjesh, draft raportesh, lexim progresi
        ('Mesues_Mentor', 'equipment.update_status'),
        ('Mesues_Mentor', 'club_report.draft'),
        ('Mesues_Mentor', 'material_progress.read_all')
)
INSERT INTO route.role_permissions (role_id, permission_id)
SELECT r.id, p.id
FROM mapping m
JOIN route.roles r ON r.code = m.role_code
JOIN route.permissions p ON p.code = m.perm_code
ON CONFLICT (role_id, permission_id) DO NOTHING;

INSERT INTO route.schema_migrations (version)
VALUES ('009_club_lifecycle_equipment_didactics')
ON CONFLICT (version) DO NOTHING;

-- -----------------------------------------------------------------------------
-- 2. Skema "club": gjurmimi i vazhdimesise se klubeve mes viteve (rollover)
-- -----------------------------------------------------------------------------
ALTER TABLE club.clubs
    ADD COLUMN IF NOT EXISTS club_lineage_id UUID,
    ADD COLUMN IF NOT EXISTS previous_club_id UUID REFERENCES club.clubs (id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS is_rollover BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS rollover_note TEXT NOT NULL DEFAULT '';

-- Klubeve ekzistuese u caktohet club_lineage_id = id (rrenja e familjes se klubit)
UPDATE club.clubs
SET club_lineage_id = id
WHERE club_lineage_id IS NULL;

ALTER TABLE club.clubs
    ALTER COLUMN club_lineage_id SET DEFAULT gen_random_uuid(),
    ALTER COLUMN club_lineage_id SET NOT NULL;

DO $$ BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_constraint
        WHERE conname = 'uq_club_lineage_year'
          AND conrelid = 'club.clubs'::regclass
    ) THEN
        ALTER TABLE club.clubs
            ADD CONSTRAINT uq_club_lineage_year
            UNIQUE (club_lineage_id, academic_year_id);
    END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_club_clubs_lineage
    ON club.clubs (club_lineage_id);

COMMENT ON COLUMN club.clubs.club_lineage_id IS 'Identifikuesi i perhershem i familjes se klubit qe ruhet gjate bartjes mes viteve shkollore.';
COMMENT ON COLUMN club.clubs.previous_club_id IS 'Referenca te instanca e klubit te vitit te kaluar nga e cila u bart ky klub.';
COMMENT ON COLUMN club.clubs.is_rollover IS 'TRUE kur klubi eshte bartur nga nje vit i meparshem dhe kerkon Raport Fillimi Viti para miratimit.';

-- -----------------------------------------------------------------------------
-- 3. Skema "club": inventari teknik i pajisjeve te klubit (club_lineage_id)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS club.club_equipment (
    id                UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
    club_lineage_id   UUID         NOT NULL,
    name              VARCHAR(200) NOT NULL,
    asset_tag         VARCHAR(64),
    category          VARCHAR(32)  NOT NULL DEFAULT 'other',
    quantity          INTEGER      NOT NULL DEFAULT 1,
    unit              VARCHAR(32)  NOT NULL DEFAULT 'copë',
    condition_status  VARCHAR(24)  NOT NULL DEFAULT 'functional',
    location          VARCHAR(160) NOT NULL DEFAULT '',
    notes             TEXT         NOT NULL DEFAULT '',
    status            VARCHAR(16)  NOT NULL DEFAULT 'active',
    created_by        UUID         NOT NULL,
    updated_by        UUID         NOT NULL,
    created_at        TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    updated_at        TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_club_equipment_category
        CHECK (category IN ('printer_3d', 'cnc', 'pc', 'electronics', 'tools', 'other')),
    CONSTRAINT chk_club_equipment_quantity
        CHECK (quantity >= 1),
    CONSTRAINT chk_club_equipment_condition
        CHECK (condition_status IN ('functional', 'needs_maintenance', 'out_of_service', 'retired')),
    CONSTRAINT chk_club_equipment_status
        CHECK (status IN ('active', 'archived'))
);

COMMENT ON TABLE club.club_equipment IS 'Inventari teknik i pajisjeve te klubit (i ndare nga materialet didaktike dhe Flete-Porosite); ruhet mes viteve permes club_lineage_id.';

CREATE INDEX IF NOT EXISTS idx_club_equipment_lineage_status
    ON club.club_equipment (club_lineage_id, status);

CREATE UNIQUE INDEX IF NOT EXISTS uq_club_equipment_active_asset_tag
    ON club.club_equipment (club_lineage_id, LOWER(asset_tag))
    WHERE asset_tag IS NOT NULL AND asset_tag <> '' AND status = 'active';

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_club_equipment_updated_at') THEN
        CREATE TRIGGER trg_club_equipment_updated_at
            BEFORE UPDATE ON club.club_equipment
            FOR EACH ROW EXECUTE FUNCTION club.set_updated_at();
    END IF;
END $$;

-- -----------------------------------------------------------------------------
-- 4. Skema "club": raportet periodike te klubeve te Shef_Departamenti
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS club.club_reports (
    id                  UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
    club_id             UUID         NOT NULL REFERENCES club.clubs (id) ON DELETE CASCADE,
    academic_year_id    UUID         NOT NULL REFERENCES club.academic_years (id) ON DELETE RESTRICT,
    report_type         VARCHAR(24)  NOT NULL,
    period_label        VARCHAR(64)  NOT NULL DEFAULT '',
    title               VARCHAR(255) NOT NULL,
    summary             TEXT         NOT NULL DEFAULT '',
    achievements        TEXT         NOT NULL DEFAULT '',
    challenges          TEXT         NOT NULL DEFAULT '',
    next_steps          TEXT         NOT NULL DEFAULT '',
    stats_snapshot      JSONB        NOT NULL DEFAULT '{}'::jsonb,
    equipment_snapshot  JSONB        NOT NULL DEFAULT '[]'::jsonb,
    status              VARCHAR(16)  NOT NULL DEFAULT 'draft',
    submitted_by        UUID,
    submitted_at        TIMESTAMPTZ,
    reviewed_by         UUID,
    reviewed_at         TIMESTAMPTZ,
    review_note         TEXT         NOT NULL DEFAULT '',
    created_by          UUID         NOT NULL,
    updated_by          UUID         NOT NULL,
    created_at          TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    updated_at          TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_club_report_type
        CHECK (report_type IN ('start_of_year', 'mid_year', 'final')),
    CONSTRAINT chk_club_report_status
        CHECK (status IN ('draft', 'submitted', 'approved', 'rejected')),
    CONSTRAINT chk_club_report_submitted_at
        CHECK (status = 'draft' OR status = 'rejected' OR submitted_at IS NOT NULL)
);

COMMENT ON TABLE club.club_reports IS 'Raportet periodike (start_of_year, mid_year, final) me snapshot JSONB te statistikave/pajisjeve dhe miratim nga Shef_Departamenti.';

-- Vetem 1 raport jo-refuzuar start_of_year dhe 1 final per (club_id, academic_year_id); mid_year pa kufi
CREATE UNIQUE INDEX IF NOT EXISTS uq_club_reports_single_start_final
    ON club.club_reports (club_id, academic_year_id, report_type)
    WHERE report_type IN ('start_of_year', 'final') AND status <> 'rejected';

CREATE INDEX IF NOT EXISTS idx_club_reports_pending
    ON club.club_reports (submitted_at DESC)
    WHERE status = 'submitted';

CREATE INDEX IF NOT EXISTS idx_club_reports_club_type
    ON club.club_reports (club_id, report_type, created_at DESC);

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_club_reports_updated_at') THEN
        CREATE TRIGGER trg_club_reports_updated_at
            BEFORE UPDATE ON club.club_reports
            FOR EACH ROW EXECUTE FUNCTION club.set_updated_at();
    END IF;
END $$;

-- -----------------------------------------------------------------------------
-- 5. Skema "club": Shtresa 1 — Bazat Didaktike te Pergjithshme (Shkollore)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS club.school_didactic_modules (
    id            UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
    title         VARCHAR(200) NOT NULL,
    description   TEXT         NOT NULL DEFAULT '',
    sort_order    INTEGER      NOT NULL DEFAULT 0,
    target_level  VARCHAR(16)  NOT NULL DEFAULT 'easy',
    status        VARCHAR(16)  NOT NULL DEFAULT 'active',
    created_by    UUID         NOT NULL,
    updated_by    UUID         NOT NULL,
    created_at    TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    updated_at    TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_school_didactic_mod_sort CHECK (sort_order >= 0),
    CONSTRAINT chk_school_didactic_mod_level
        CHECK (target_level IN ('easy', 'medium', 'hard', 'legendary', 'all')),
    CONSTRAINT chk_school_didactic_mod_status CHECK (status IN ('active', 'archived'))
);

COMMENT ON TABLE club.school_didactic_modules IS 'Modulet e Bazave Didaktike te Pergjithshme (Shtresa 1), te vlefshme per te gjitha klubet neper vite.';

CREATE INDEX IF NOT EXISTS idx_school_didactic_modules_order
    ON club.school_didactic_modules (status, sort_order ASC, created_at ASC);

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_school_didactic_modules_updated_at') THEN
        CREATE TRIGGER trg_school_didactic_modules_updated_at
            BEFORE UPDATE ON club.school_didactic_modules
            FOR EACH ROW EXECUTE FUNCTION club.set_updated_at();
    END IF;
END $$;

CREATE TABLE IF NOT EXISTS club.school_didactic_materials (
    id                        UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
    module_id                 UUID         NOT NULL REFERENCES club.school_didactic_modules (id) ON DELETE RESTRICT,
    title                     VARCHAR(255) NOT NULL,
    description               TEXT         NOT NULL DEFAULT '',
    content_body              TEXT         NOT NULL DEFAULT '',
    external_url              TEXT,
    target_level              VARCHAR(16)  NOT NULL DEFAULT 'easy',
    is_required_for_level_up  BOOLEAN      NOT NULL DEFAULT TRUE,
    visibility                VARCHAR(16)  NOT NULL DEFAULT 'published',
    status                    VARCHAR(16)  NOT NULL DEFAULT 'active',
    published_at              TIMESTAMPTZ,
    created_by                UUID         NOT NULL,
    updated_by                UUID         NOT NULL,
    created_at                TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    updated_at                TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_school_didactic_mat_url
        CHECK (external_url IS NULL OR external_url ~* '^https?://'),
    CONSTRAINT chk_school_didactic_mat_level
        CHECK (target_level IN ('easy', 'medium', 'hard', 'legendary', 'all')),
    CONSTRAINT chk_school_didactic_mat_visibility
        CHECK (visibility IN ('draft', 'published')),
    CONSTRAINT chk_school_didactic_mat_status
        CHECK (status IN ('active', 'archived'))
);

COMMENT ON TABLE club.school_didactic_materials IS 'Materialet didaktike globale (Shtresa 1) te publikuara direkt nga Admin, Shef_Departamenti ose Zyra_Mesimore.';

CREATE INDEX IF NOT EXISTS idx_school_didactic_mat_module
    ON club.school_didactic_materials (module_id, status, visibility);

CREATE INDEX IF NOT EXISTS idx_school_didactic_mat_level_req
    ON club.school_didactic_materials (target_level, is_required_for_level_up)
    WHERE status = 'active' AND visibility = 'published';

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_school_didactic_materials_updated_at') THEN
        CREATE TRIGGER trg_school_didactic_materials_updated_at
            BEFORE UPDATE ON club.school_didactic_materials
            FOR EACH ROW EXECUTE FUNCTION club.set_updated_at();
    END IF;
END $$;

-- -----------------------------------------------------------------------------
-- 6. Skema "club": Shtresa 2 — target_level & is_required_for_level_up ne club.materials
-- -----------------------------------------------------------------------------
ALTER TABLE club.materials
    ADD COLUMN IF NOT EXISTS target_level VARCHAR(16) NOT NULL DEFAULT 'easy',
    ADD COLUMN IF NOT EXISTS is_required_for_level_up BOOLEAN NOT NULL DEFAULT FALSE;

DO $$ BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_constraint
        WHERE conname = 'chk_club_material_target_level'
          AND conrelid = 'club.materials'::regclass
    ) THEN
        ALTER TABLE club.materials
            ADD CONSTRAINT chk_club_material_target_level
            CHECK (target_level IN ('easy', 'medium', 'hard', 'legendary', 'all'));
    END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_club_materials_level
    ON club.materials (club_id, target_level, is_required_for_level_up)
    WHERE status = 'active';

COMMENT ON COLUMN club.materials.target_level IS 'Niveli gamification per te cilin vlen materiali (easy, medium, hard, legendary, all).';
COMMENT ON COLUMN club.materials.is_required_for_level_up IS 'Tregon nese leximi i ketij materiali kerkohet per kalimin ne nivelin tjeter.';

-- -----------------------------------------------------------------------------
-- 7. Skema "club": gjurmimi i leximit / perfundimit (2 hapa: in_progress -> completed)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS club.student_school_material_progress (
    user_id             UUID        NOT NULL,
    school_material_id  UUID        NOT NULL REFERENCES club.school_didactic_materials (id) ON DELETE CASCADE,
    status              VARCHAR(16) NOT NULL DEFAULT 'in_progress',
    first_opened_at     TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    last_opened_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    completed_at        TIMESTAMPTZ,
    PRIMARY KEY (user_id, school_material_id),
    CONSTRAINT chk_student_school_mat_prog_status
        CHECK (status IN ('in_progress', 'completed')),
    CONSTRAINT chk_student_school_mat_prog_completed
        CHECK (
            (status = 'completed' AND completed_at IS NOT NULL)
            OR (status = 'in_progress' AND completed_at IS NULL)
        )
);

COMMENT ON TABLE club.student_school_material_progress IS 'Gjurmimi i hapjes (in_progress) dhe perfundimit (completed) te materialeve te Shtreses 1.';

CREATE TABLE IF NOT EXISTS club.student_club_material_progress (
    user_id          UUID        NOT NULL,
    material_id      UUID        NOT NULL REFERENCES club.materials (id) ON DELETE CASCADE,
    club_id          UUID        NOT NULL REFERENCES club.clubs (id) ON DELETE CASCADE,
    status           VARCHAR(16) NOT NULL DEFAULT 'in_progress',
    first_opened_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    last_opened_at   TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    completed_at     TIMESTAMPTZ,
    PRIMARY KEY (user_id, material_id),
    CONSTRAINT chk_student_club_mat_prog_status
        CHECK (status IN ('in_progress', 'completed')),
    CONSTRAINT chk_student_club_mat_prog_completed
        CHECK (
            (status = 'completed' AND completed_at IS NOT NULL)
            OR (status = 'in_progress' AND completed_at IS NULL)
        )
);

COMMENT ON TABLE club.student_club_material_progress IS 'Gjurmimi i hapjes (in_progress) dhe perfundimit (completed) te materialeve didaktike te klubit (Shtresa 2).';

CREATE INDEX IF NOT EXISTS idx_student_club_mat_prog_club_user
    ON club.student_club_material_progress (club_id, user_id, status);

-- -----------------------------------------------------------------------------
-- 8. Skema "club": zgjerim i club.stored_files per school_material & club_report
-- -----------------------------------------------------------------------------
ALTER TABLE club.stored_files
    ALTER COLUMN club_id DROP NOT NULL;

ALTER TABLE club.stored_files
    DROP CONSTRAINT IF EXISTS chk_club_file_owner_type;
ALTER TABLE club.stored_files
    ADD CONSTRAINT chk_club_file_owner_type
    CHECK (owner_type IN ('material', 'submission', 'school_material', 'club_report'));

DO $$ BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_constraint
        WHERE conname = 'chk_club_file_club_scope'
          AND conrelid = 'club.stored_files'::regclass
    ) THEN
        ALTER TABLE club.stored_files
            ADD CONSTRAINT chk_club_file_club_scope
            CHECK (
                (owner_type = 'school_material' AND club_id IS NULL)
                OR (owner_type IN ('material', 'submission', 'club_report') AND club_id IS NOT NULL)
            );
    END IF;
END $$;

-- Siguro pronesine e tabelave te reja te club_user dhe qasjen read-only per backup_reader
DO $$
DECLARE
    tbl TEXT;
BEGIN
    FOREACH tbl IN ARRAY ARRAY[
        'club.club_equipment',
        'club.club_reports',
        'club.school_didactic_modules',
        'club.school_didactic_materials',
        'club.student_school_material_progress',
        'club.student_club_material_progress'
    ]
    LOOP
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'club_user') THEN
            EXECUTE format('ALTER TABLE %s OWNER TO club_user', tbl);
        END IF;
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'backup_reader') THEN
            EXECUTE format('GRANT SELECT ON TABLE %s TO backup_reader', tbl);
        END IF;
    END LOOP;
END $$;

INSERT INTO club.schema_migrations (version)
VALUES ('009_club_lifecycle_equipment_didactics')
ON CONFLICT (version) DO NOTHING;

-- -----------------------------------------------------------------------------
-- 9. Skema "core": kategoria e re 'club_report' ne core.notifications
-- -----------------------------------------------------------------------------
ALTER TABLE core.notifications
    DROP CONSTRAINT IF EXISTS chk_core_notif_category;
ALTER TABLE core.notifications
    ADD CONSTRAINT chk_core_notif_category
    CHECK (category IN (
        'enrollment', 'submission', 'evaluation', 'material', 'system', 'club_approval', 'club_report'
    ));

INSERT INTO core.schema_migrations (version)
VALUES ('009_club_lifecycle_equipment_didactics')
ON CONFLICT (version) DO NOTHING;

COMMIT;
