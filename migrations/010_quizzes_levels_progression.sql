-- =============================================================================
-- 010_quizzes_levels_progression.sql — Blloku 1 / Hapi A
-- Testet/Kuizet 2-Shtresore + Motori i Niveleve (Easy -> Medium -> Hard -> Legendary)
-- + Formulari i Motivimit Medium -> Hard + project_tier / Vitrine Edukative
-- Parim: 100% idempotent. Ekzekutohet si postgres superuser ne nje transaksion.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Skema "route": lejet e reja atomike (te gjitha is_delegable = FALSE)
-- -----------------------------------------------------------------------------
INSERT INTO route.permissions (code, category, description, is_delegable)
VALUES
    ('school_quiz.manage', 'quiz',  'Menaxhim i plotë i testeve/kuizeve globale të shkollës (Shtresa 1).',      FALSE),
    ('club_quiz.manage',   'quiz',  'Publikim dhe arkivim/fshirje e testeve/kuizeve të klubit (Shtresa 2).',    FALSE),
    ('club_quiz.draft',    'quiz',  'Krijim dhe editim i draft-kuizeve të klubit nga mësuesi ose mentori.',     FALSE),
    ('level.promote',      'level', 'Miratim i kërkesave Medium->Hard dhe ngritje manuale Hard->Legendary.',    FALSE),
    ('level.read_all',     'level', 'Lexim i niveleve dhe progresit të nxënësve (Easy–Legendary).',             FALSE)
ON CONFLICT (code) DO NOTHING;

WITH mapping (role_code, perm_code) AS (
    VALUES
        -- Admin merr te gjitha lejet e reja
        ('Admin', 'school_quiz.manage'),
        ('Admin', 'club_quiz.manage'),
        ('Admin', 'club_quiz.draft'),
        ('Admin', 'level.promote'),
        ('Admin', 'level.read_all'),
        -- Drejtoria: lexim strategjik i niveleve
        ('Drejtoria', 'level.read_all'),
        -- Shef_Departamenti: kuize Shtresa 1 + lexim nivelesh
        ('Shef_Departamenti', 'school_quiz.manage'),
        ('Shef_Departamenti', 'level.read_all'),
        -- Zyra_Mesimore: kuize Shtresa 1 + lexim progresi shkollor (pa miratim kalimi klubi)
        ('Zyra_Mesimore', 'school_quiz.manage'),
        ('Zyra_Mesimore', 'level.read_all'),
        -- Mesues_Primar: menaxhim i plote kuizesh klubi + promovim nivelesh
        ('Mesues_Primar', 'club_quiz.manage'),
        ('Mesues_Primar', 'club_quiz.draft'),
        ('Mesues_Primar', 'level.promote'),
        ('Mesues_Primar', 'level.read_all'),
        -- Mesues_Mentor: draft kuizesh + lexim progresi (pa publikim/fshirje/promovim)
        ('Mesues_Mentor', 'club_quiz.draft'),
        ('Mesues_Mentor', 'level.read_all')
)
INSERT INTO route.role_permissions (role_id, permission_id)
SELECT r.id, p.id
FROM mapping m
JOIN route.roles r ON r.code = m.role_code
JOIN route.permissions p ON p.code = m.perm_code
ON CONFLICT (role_id, permission_id) DO NOTHING;

INSERT INTO route.schema_migrations (version)
VALUES ('010_quizzes_levels_progression')
ON CONFLICT (version) DO NOTHING;

-- -----------------------------------------------------------------------------
-- 2. Skema "club": material_lineage_id per ruajtjen e progresit gjate Rollover-it
-- -----------------------------------------------------------------------------
ALTER TABLE club.materials
    ADD COLUMN IF NOT EXISTS material_lineage_id UUID;

UPDATE club.materials
SET material_lineage_id = id
WHERE material_lineage_id IS NULL;

ALTER TABLE club.materials
    ALTER COLUMN material_lineage_id SET DEFAULT gen_random_uuid(),
    ALTER COLUMN material_lineage_id SET NOT NULL;

CREATE INDEX IF NOT EXISTS idx_club_materials_lineage
    ON club.materials (material_lineage_id);

COMMENT ON COLUMN club.materials.material_lineage_id IS 'Identifikues i perhershem i materialit qe ruhet gjate rollover-it ne vit te ri, qe nxenesi Easy mos ta rilexoje nga zero.';

-- -----------------------------------------------------------------------------
-- 3. Skema "club": project_tier, origin_type, vazhdimi Hard->Legendary & team bounds
-- -----------------------------------------------------------------------------
ALTER TABLE club.projects
    ADD COLUMN IF NOT EXISTS project_tier VARCHAR(16) NOT NULL DEFAULT 'medium',
    ADD COLUMN IF NOT EXISTS origin_type VARCHAR(24) NOT NULL DEFAULT 'standard',
    ADD COLUMN IF NOT EXISTS continued_from_project_id UUID REFERENCES club.projects (id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS catalog_reference_text TEXT NOT NULL DEFAULT '';

DO $$ BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'chk_club_project_tier'
          AND conrelid = 'club.projects'::regclass
    ) THEN
        ALTER TABLE club.projects
            ADD CONSTRAINT chk_club_project_tier
            CHECK (project_tier IN ('medium', 'hard', 'legendary'));
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'chk_club_project_origin_type'
          AND conrelid = 'club.projects'::regclass
    ) THEN
        ALTER TABLE club.projects
            ADD CONSTRAINT chk_club_project_origin_type
            CHECK (origin_type IN ('standard', 'continuation', 'public_catalog'));
    END IF;
END $$;

-- Zgjero kufijte e ekipit: Medium/Hard grup (2-5), Legendary grup (1-6), individual (1-1)
ALTER TABLE club.projects
    DROP CONSTRAINT IF EXISTS chk_club_project_team_bounds;
ALTER TABLE club.projects
    ADD CONSTRAINT chk_club_project_team_bounds CHECK (
        min_team_size >= 1
        AND max_team_size >= min_team_size
        AND (
            (project_type = 'individual' AND min_team_size = 1 AND max_team_size = 1)
            OR (project_type = 'group' AND project_tier IN ('medium', 'hard') AND min_team_size >= 2 AND max_team_size <= 5)
            OR (project_type = 'group' AND project_tier = 'legendary' AND min_team_size >= 1 AND max_team_size <= 6)
        )
    );

CREATE INDEX IF NOT EXISTS idx_club_projects_tier_showcase
    ON club.projects (project_tier, visibility, dept_approval_status)
    WHERE visibility = 'school_public';

COMMENT ON COLUMN club.projects.project_tier IS 'Niveli i projektit: medium (Viti 2), hard (Viti 3 shkollor), legendary (Viti 4 permbylles).';
COMMENT ON COLUMN club.projects.origin_type IS 'Origjina e projektit: standard, continuation (nga Hard), ose public_catalog.';
COMMENT ON COLUMN club.projects.continued_from_project_id IS 'Projekti Hard nga i cili vazhdon ky projekt Legendary.';

-- -----------------------------------------------------------------------------
-- 4. Skema "club": motori i unifikuar i testeve/kuizeve 2-shtresore
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS club.quizzes (
    id                        UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
    scope                     VARCHAR(16)  NOT NULL,
    club_lineage_id           UUID,
    title                     VARCHAR(255) NOT NULL,
    description               TEXT         NOT NULL DEFAULT '',
    target_level              VARCHAR(16)  NOT NULL DEFAULT 'easy',
    is_required_for_level_up  BOOLEAN      NOT NULL DEFAULT TRUE,
    pass_score_percent        INTEGER      NOT NULL DEFAULT 70,
    max_attempts              INTEGER      DEFAULT 3,
    cooldown_minutes          INTEGER      NOT NULL DEFAULT 30,
    time_limit_minutes        INTEGER,
    shuffle_questions         BOOLEAN      NOT NULL DEFAULT FALSE,
    visibility                VARCHAR(16)  NOT NULL DEFAULT 'draft',
    status                    VARCHAR(16)  NOT NULL DEFAULT 'active',
    version                   INTEGER      NOT NULL DEFAULT 1,
    created_by                UUID         NOT NULL,
    updated_by                UUID         NOT NULL,
    created_at                TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    updated_at                TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_club_quiz_scope CHECK (scope IN ('school', 'club')),
    CONSTRAINT chk_club_quiz_scope_lineage CHECK (
        (scope = 'school' AND club_lineage_id IS NULL)
        OR (scope = 'club' AND club_lineage_id IS NOT NULL)
    ),
    CONSTRAINT chk_club_quiz_target_level
        CHECK (target_level IN ('easy', 'medium', 'hard', 'legendary')),
    CONSTRAINT chk_club_quiz_pass_score
        CHECK (pass_score_percent >= 1 AND pass_score_percent <= 100),
    CONSTRAINT chk_club_quiz_max_attempts
        CHECK (max_attempts IS NULL OR max_attempts >= 1),
    CONSTRAINT chk_club_quiz_cooldown
        CHECK (cooldown_minutes >= 0),
    CONSTRAINT chk_club_quiz_time_limit
        CHECK (time_limit_minutes IS NULL OR time_limit_minutes >= 1),
    CONSTRAINT chk_club_quiz_visibility
        CHECK (visibility IN ('draft', 'published')),
    CONSTRAINT chk_club_quiz_status
        CHECK (status IN ('active', 'archived'))
);

COMMENT ON TABLE club.quizzes IS 'Motor i unifikuar kuizesh 2-shtresore (scope=school per Shtresen 1, scope=club me club_lineage_id per Shtresen 2).';

CREATE INDEX IF NOT EXISTS idx_club_quizzes_scope_level
    ON club.quizzes (scope, club_lineage_id, target_level, visibility, status);

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_club_quizzes_updated_at') THEN
        CREATE TRIGGER trg_club_quizzes_updated_at
            BEFORE UPDATE ON club.quizzes
            FOR EACH ROW EXECUTE FUNCTION club.set_updated_at();
    END IF;
END $$;

CREATE TABLE IF NOT EXISTS club.quiz_questions (
    id             UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
    quiz_id        UUID          NOT NULL REFERENCES club.quizzes (id) ON DELETE CASCADE,
    question_type  VARCHAR(24)   NOT NULL,
    prompt         TEXT          NOT NULL,
    points         NUMERIC(6,2)  NOT NULL DEFAULT 1,
    sort_order     INTEGER       NOT NULL DEFAULT 0,
    explanation    TEXT          NOT NULL DEFAULT '',
    is_active      BOOLEAN       NOT NULL DEFAULT TRUE,
    created_at     TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_club_quiz_question_type
        CHECK (question_type IN ('single_choice', 'multiple_choice', 'true_false')),
    CONSTRAINT chk_club_quiz_question_points CHECK (points > 0),
    CONSTRAINT chk_club_quiz_question_sort CHECK (sort_order >= 0)
);

CREATE INDEX IF NOT EXISTS idx_club_quiz_questions_quiz
    ON club.quiz_questions (quiz_id, is_active, sort_order ASC);

CREATE TABLE IF NOT EXISTS club.quiz_options (
    id           UUID     PRIMARY KEY DEFAULT gen_random_uuid(),
    question_id  UUID     NOT NULL REFERENCES club.quiz_questions (id) ON DELETE CASCADE,
    label        TEXT     NOT NULL,
    is_correct   BOOLEAN  NOT NULL DEFAULT FALSE,
    sort_order   INTEGER  NOT NULL DEFAULT 0,
    CONSTRAINT chk_club_quiz_option_sort CHECK (sort_order >= 0)
);

CREATE INDEX IF NOT EXISTS idx_club_quiz_options_question
    ON club.quiz_options (question_id, sort_order ASC);

CREATE TABLE IF NOT EXISTS club.quiz_attempts (
    id              UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
    quiz_id         UUID          NOT NULL REFERENCES club.quizzes (id) ON DELETE CASCADE,
    user_id         UUID          NOT NULL,
    attempt_number  INTEGER       NOT NULL,
    status          VARCHAR(16)   NOT NULL DEFAULT 'in_progress',
    score_points    NUMERIC(8,2)  NOT NULL DEFAULT 0,
    max_points      NUMERIC(8,2)  NOT NULL DEFAULT 0,
    score_percent   NUMERIC(5,2)  NOT NULL DEFAULT 0,
    passed          BOOLEAN       NOT NULL DEFAULT FALSE,
    started_at      TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
    expires_at      TIMESTAMPTZ,
    submitted_at    TIMESTAMPTZ,
    CONSTRAINT uq_club_quiz_attempt_num UNIQUE (quiz_id, user_id, attempt_number),
    CONSTRAINT chk_club_quiz_attempt_num CHECK (attempt_number >= 1),
    CONSTRAINT chk_club_quiz_attempt_status
        CHECK (status IN ('in_progress', 'submitted', 'expired'))
);

CREATE INDEX IF NOT EXISTS idx_club_quiz_attempts_user_quiz
    ON club.quiz_attempts (user_id, quiz_id, started_at DESC);

CREATE TABLE IF NOT EXISTS club.quiz_attempt_answers (
    attempt_id           UUID          NOT NULL REFERENCES club.quiz_attempts (id) ON DELETE CASCADE,
    question_id          UUID          NOT NULL REFERENCES club.quiz_questions (id) ON DELETE RESTRICT,
    selected_option_ids  UUID[]        NOT NULL DEFAULT '{}'::uuid[],
    is_correct           BOOLEAN       NOT NULL DEFAULT FALSE,
    points_earned        NUMERIC(8,2)  NOT NULL DEFAULT 0,
    PRIMARY KEY (attempt_id, question_id)
);

-- -----------------------------------------------------------------------------
-- 5. Skema "club": Motori i Niveleve Gamification & Historiku (club_lineage_id)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS club.student_club_levels (
    user_id                UUID         NOT NULL,
    club_lineage_id        UUID         NOT NULL,
    current_level          VARCHAR(16)  NOT NULL DEFAULT 'easy',
    unlocked_medium_at     TIMESTAMPTZ,
    unlocked_hard_at       TIMESTAMPTZ,
    unlocked_legendary_at  TIMESTAMPTZ,
    last_promoted_by       UUID,
    updated_at             TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    PRIMARY KEY (user_id, club_lineage_id),
    CONSTRAINT chk_club_student_level
        CHECK (current_level IN ('easy', 'medium', 'hard', 'legendary'))
);

COMMENT ON TABLE club.student_club_levels IS 'Niveli aktual gamification i nxenesit per club_lineage_id (persiston mes viteve gjate rollover-it).';

CREATE INDEX IF NOT EXISTS idx_club_student_levels_lineage
    ON club.student_club_levels (club_lineage_id, current_level);

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_club_student_club_levels_updated_at') THEN
        CREATE TRIGGER trg_club_student_club_levels_updated_at
            BEFORE UPDATE ON club.student_club_levels
            FOR EACH ROW EXECUTE FUNCTION club.set_updated_at();
    END IF;
END $$;

CREATE TABLE IF NOT EXISTS club.level_promotion_requests (
    id                    UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id               UUID         NOT NULL,
    club_lineage_id       UUID         NOT NULL,
    club_id               UUID         NOT NULL REFERENCES club.clubs (id) ON DELETE CASCADE,
    from_level            VARCHAR(16)  NOT NULL DEFAULT 'medium',
    to_level              VARCHAR(16)  NOT NULL DEFAULT 'hard',
    motivation_text       TEXT         NOT NULL,
    achievements_summary  TEXT         NOT NULL,
    goals_for_hard        TEXT         NOT NULL DEFAULT '',
    evidence_project_id   UUID         REFERENCES club.projects (id) ON DELETE SET NULL,
    status                VARCHAR(16)  NOT NULL DEFAULT 'pending',
    reviewed_by           UUID,
    reviewed_at           TIMESTAMPTZ,
    review_note           TEXT         NOT NULL DEFAULT '',
    created_at            TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    updated_at            TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_club_level_req_from CHECK (from_level = 'medium'),
    CONSTRAINT chk_club_level_req_to CHECK (to_level = 'hard'),
    CONSTRAINT chk_club_level_req_status
        CHECK (status IN ('pending', 'approved', 'rejected', 'cancelled'))
);

COMMENT ON TABLE club.level_promotion_requests IS 'Formulari i kerkeses dhe motivimit per kalimin Medium -> Hard (miratohet nga Mesues_Primar).';

-- Vetem 1 kerkese 'pending' per (user_id, club_lineage_id, to_level)
CREATE UNIQUE INDEX IF NOT EXISTS uq_club_level_req_pending
    ON club.level_promotion_requests (user_id, club_lineage_id, to_level)
    WHERE status = 'pending';

CREATE INDEX IF NOT EXISTS idx_club_level_req_club_status
    ON club.level_promotion_requests (club_id, status, created_at DESC);

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_club_level_promotion_requests_updated_at') THEN
        CREATE TRIGGER trg_club_level_promotion_requests_updated_at
            BEFORE UPDATE ON club.level_promotion_requests
            FOR EACH ROW EXECUTE FUNCTION club.set_updated_at();
    END IF;
END $$;

CREATE TABLE IF NOT EXISTS club.level_promotion_logs (
    id                 UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id            UUID         NOT NULL,
    club_lineage_id    UUID         NOT NULL,
    club_id            UUID         REFERENCES club.clubs (id) ON DELETE SET NULL,
    from_level         VARCHAR(16)  NOT NULL,
    to_level           VARCHAR(16)  NOT NULL,
    promotion_mode     VARCHAR(24)  NOT NULL,
    actor_id           UUID,
    request_id         UUID         REFERENCES club.level_promotion_requests (id) ON DELETE SET NULL,
    evidence_snapshot  JSONB        NOT NULL DEFAULT '{}'::jsonb,
    note               TEXT         NOT NULL DEFAULT '',
    created_at         TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_club_level_log_from CHECK (from_level IN ('easy', 'medium', 'hard', 'legendary')),
    CONSTRAINT chk_club_level_log_to CHECK (to_level IN ('easy', 'medium', 'hard', 'legendary')),
    CONSTRAINT chk_club_level_log_mode
        CHECK (promotion_mode IN ('auto_easy_to_medium', 'request_approved', 'manual_teacher', 'admin_override'))
);

COMMENT ON TABLE club.level_promotion_logs IS 'Historiku i pandryshueshem i auditit per cdo ndryshim niveli gamification.';

CREATE INDEX IF NOT EXISTS idx_club_level_logs_user_lineage
    ON club.level_promotion_logs (user_id, club_lineage_id, created_at DESC);

-- Siguro pronesine e tabelave te reja te club_user dhe qasjen read-only per backup_reader
DO $$
DECLARE
    tbl TEXT;
BEGIN
    FOREACH tbl IN ARRAY ARRAY[
        'club.quizzes',
        'club.quiz_questions',
        'club.quiz_options',
        'club.quiz_attempts',
        'club.quiz_attempt_answers',
        'club.student_club_levels',
        'club.level_promotion_requests',
        'club.level_promotion_logs'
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
VALUES ('010_quizzes_levels_progression')
ON CONFLICT (version) DO NOTHING;

-- -----------------------------------------------------------------------------
-- 6. Skema "core": kategoria e re 'level_progression' ne core.notifications
-- -----------------------------------------------------------------------------
ALTER TABLE core.notifications
    DROP CONSTRAINT IF EXISTS chk_core_notif_category;
ALTER TABLE core.notifications
    ADD CONSTRAINT chk_core_notif_category
    CHECK (category IN (
        'enrollment', 'submission', 'evaluation', 'material', 'system',
        'club_approval', 'club_report', 'level_progression'
    ));

INSERT INTO core.schema_migrations (version)
VALUES ('010_quizzes_levels_progression')
ON CONFLICT (version) DO NOTHING;

COMMIT;
