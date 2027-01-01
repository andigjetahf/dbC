-- =============================================================================
-- 013_official_project_manual_gates_commission.sql — Blloku 3 / Hapi C1 (Përditësimi #41)
-- Manuali Zyrtar i Projekteve të Shkollës "Harry Fultz":
--   1) Fusha professional_field & gjurmimi i fazës / procesverbalit në club.projects
--   2) 6 Portat sekuenciale G1–G6 (club.project_gates) për projektet Hard & Legendary
--   3) Formularët digjitalë Alfa – Beta – Release (club.project_certification_forms)
--   4) Kapitulli Individual 3+n (club.project_individual_chapters)
--   5) Regjistri javor "Di – Bën – Reklamon" (club.project_weekly_logs)
--   6) Komisioni Vlerësues & Vlerësimi i Dyfishtë A+B (club.project_commission_members/scores)
--   7) Lejet e reja RBAC (me përjashtim Archived Guard për Komisionin) & kategoritë e njoftimeve
-- Parim: 100% idempotent. Ekzekutohet si postgres superuser në një transaksion.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Skema "route": lejet atomike të Manualit Zyrtar të Projekteve
-- -----------------------------------------------------------------------------
INSERT INTO route.permissions (code, category, description, is_delegable)
VALUES
    (
        'project.gate_review',
        'project_manual',
        'Shqyrtim (approve / needs_revision) i portave G1–G6 dhe formularëve Alfa/Beta/Release.',
        FALSE
    ),
    (
        'project.commission_manage',
        'project_manual',
        'Caktimi dhe menaxhimi i anëtarëve të Komisionit Vlerësues (Kryetar + Anëtarë).',
        FALSE
    ),
    (
        'project.commission_evaluate',
        'project_manual',
        'Vlerësimi i dyfishtë (Komponenti A+B) dhe mbyllja e procesverbalit nga Komisioni (përjashtim Archived Guard).',
        FALSE
    )
ON CONFLICT (code) DO NOTHING;

WITH mapping (role_code, perm_code) AS (
    VALUES
        -- Admin: akses i plotë
        ('Admin',             'project.gate_review'),
        ('Admin',             'project.commission_manage'),
        ('Admin',             'project.commission_evaluate'),
        -- Shef_Departamenti: G3, menaxhim Komisioni dhe anëtar/kryetar Komisioni
        ('Shef_Departamenti', 'project.gate_review'),
        ('Shef_Departamenti', 'project.commission_manage'),
        ('Shef_Departamenti', 'project.commission_evaluate'),
        -- Drejtoria & Mesues: vlerësojnë vetëm nëse caktohen në club.project_commission_members
        ('Drejtoria',         'project.commission_evaluate'),
        ('Mesues',            'project.commission_evaluate'),
        -- Mesues_Primar: G1–G6, formularët Alfa/Beta/Release, menaxhim Komisioni dhe vlerësim
        ('Mesues_Primar',     'project.gate_review'),
        ('Mesues_Primar',     'project.commission_manage'),
        ('Mesues_Primar',     'project.commission_evaluate'),
        -- Mesues_Mentor: G1, G2, G4, G5, Beta dhe anëtar Komisioni
        ('Mesues_Mentor',     'project.gate_review'),
        ('Mesues_Mentor',     'project.commission_evaluate')
)
INSERT INTO route.role_permissions (role_id, permission_id)
SELECT r.id, p.id
FROM mapping m
JOIN route.roles r ON r.code = m.role_code
JOIN route.permissions p ON p.code = m.perm_code
ON CONFLICT (role_id, permission_id) DO NOTHING;

INSERT INTO route.schema_migrations (version)
VALUES ('013_official_project_manual_gates_commission')
ON CONFLICT (version) DO NOTHING;

-- -----------------------------------------------------------------------------
-- 2. Skema "club": zgjerimi i club.projects
-- -----------------------------------------------------------------------------
ALTER TABLE club.projects
    ADD COLUMN IF NOT EXISTS professional_field VARCHAR(32) NOT NULL DEFAULT 'tjeter',
    ADD COLUMN IF NOT EXISTS current_phase SMALLINT NOT NULL DEFAULT 1,
    ADD COLUMN IF NOT EXISTS commission_finalized_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS commission_finalized_by UUID,
    ADD COLUMN IF NOT EXISTS commission_final_project_score NUMERIC(5,2),
    ADD COLUMN IF NOT EXISTS commission_final_project_grade SMALLINT,
    ADD COLUMN IF NOT EXISTS commission_final_note TEXT NOT NULL DEFAULT '';

ALTER TABLE club.projects
    DROP CONSTRAINT IF EXISTS chk_club_projects_prof_field;
ALTER TABLE club.projects
    ADD CONSTRAINT chk_club_projects_prof_field
    CHECK (professional_field IN (
        'elektronike', 'informatike', 'mekatronike', 'ai', 'sisteme_smart', 'tjeter'
    ));

ALTER TABLE club.projects
    DROP CONSTRAINT IF EXISTS chk_club_projects_current_phase;
ALTER TABLE club.projects
    ADD CONSTRAINT chk_club_projects_current_phase
    CHECK (current_phase >= 1 AND current_phase <= 7);

ALTER TABLE club.projects
    DROP CONSTRAINT IF EXISTS chk_club_projects_comm_score;
ALTER TABLE club.projects
    ADD CONSTRAINT chk_club_projects_comm_score
    CHECK (commission_final_project_score IS NULL OR (commission_final_project_score >= 0 AND commission_final_project_score <= 100));

ALTER TABLE club.projects
    DROP CONSTRAINT IF EXISTS chk_club_projects_comm_grade;
ALTER TABLE club.projects
    ADD CONSTRAINT chk_club_projects_comm_grade
    CHECK (commission_final_project_grade IS NULL OR (commission_final_project_grade >= 4 AND commission_final_project_grade <= 10));

-- -----------------------------------------------------------------------------
-- 3. club.project_gates (6 Portat G1–G6 për projektet Hard dhe Legendary)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS club.project_gates (
    id                  UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id          UUID          NOT NULL REFERENCES club.projects (id) ON DELETE CASCADE,
    gate_code           VARCHAR(8)    NOT NULL,
    phase_number        SMALLINT      NOT NULL,
    title               VARCHAR(160)  NOT NULL,
    status              VARCHAR(24)   NOT NULL DEFAULT 'pending',
    deliverable_summary TEXT          NOT NULL DEFAULT '',
    submitted_by        UUID,
    submitted_at        TIMESTAMPTZ,
    reviewed_by         UUID,
    reviewed_at         TIMESTAMPTZ,
    review_note         TEXT          NOT NULL DEFAULT '',
    created_at          TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
    updated_at          TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_club_project_gates UNIQUE (project_id, gate_code),
    CONSTRAINT chk_club_gate_code CHECK (gate_code IN ('G1', 'G2', 'G3', 'G4', 'G5', 'G6')),
    CONSTRAINT chk_club_gate_phase CHECK (phase_number >= 1 AND phase_number <= 6),
    CONSTRAINT chk_club_gate_status CHECK (status IN ('pending', 'submitted', 'approved', 'needs_revision'))
);

COMMENT ON TABLE club.project_gates IS 'Portat sekuenciale G1–G6 sipas Manualit Zyrtar të Projekteve (projektet Hard dhe Legendary).';

CREATE INDEX IF NOT EXISTS idx_club_project_gates_proj
    ON club.project_gates (project_id, phase_number);

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_club_project_gates_updated_at') THEN
        CREATE TRIGGER trg_club_project_gates_updated_at
            BEFORE UPDATE ON club.project_gates
            FOR EACH ROW EXECUTE FUNCTION club.set_updated_at();
    END IF;
END $$;

-- -----------------------------------------------------------------------------
-- 4. club.project_certification_forms (Alfa – Beta – Release — Kreu V)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS club.project_certification_forms (
    id                      UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id              UUID          NOT NULL REFERENCES club.projects (id) ON DELETE CASCADE,
    form_type               VARCHAR(16)   NOT NULL,
    submission_id           UUID          REFERENCES club.project_submissions (id) ON DELETE SET NULL,
    criteria_responses      JSONB         NOT NULL DEFAULT '{}'::jsonb,
    technical_risk          TEXT          NOT NULL DEFAULT '',
    stability_status        VARCHAR(64)   NOT NULL DEFAULT '',
    measurable_performance  TEXT          NOT NULL DEFAULT '',
    smart_fulfillment       TEXT          NOT NULL DEFAULT '',
    mentor_comments         TEXT          NOT NULL DEFAULT '',
    decision                VARCHAR(24)   NOT NULL DEFAULT 'revision_required',
    signed_by               UUID          NOT NULL,
    signed_at               TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
    created_at              TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
    updated_at              TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_club_proj_cert_form UNIQUE (project_id, form_type),
    CONSTRAINT chk_club_cert_form_type CHECK (form_type IN ('alfa', 'beta', 'release')),
    CONSTRAINT chk_club_cert_decision CHECK (decision IN ('certified', 'revision_required', 'not_authorized'))
);

COMMENT ON TABLE club.project_certification_forms IS 'Formularët digjitalë të certifikimit Alfa (G3), Beta (G5) dhe Release (G6) sipas Kreut V të Manualit.';

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_club_proj_cert_forms_updated_at') THEN
        CREATE TRIGGER trg_club_proj_cert_forms_updated_at
            BEFORE UPDATE ON club.project_certification_forms
            FOR EACH ROW EXECUTE FUNCTION club.set_updated_at();
    END IF;
END $$;

-- -----------------------------------------------------------------------------
-- 5. club.project_individual_chapters (Kapitulli Individual 3+n — Kreu III)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS club.project_individual_chapters (
    project_id                      UUID          NOT NULL REFERENCES club.projects (id) ON DELETE CASCADE,
    user_id                         UUID          NOT NULL,
    role_and_responsibilities       TEXT          NOT NULL DEFAULT '',
    personal_objectives             TEXT          NOT NULL DEFAULT '',
    theoretical_basis               TEXT          NOT NULL DEFAULT '',
    practical_implementation        TEXT          NOT NULL DEFAULT '',
    steps_documentation             TEXT          NOT NULL DEFAULT '',
    problems_and_solutions          TEXT          NOT NULL DEFAULT '',
    testing_notes                   TEXT          NOT NULL DEFAULT '',
    system_integration              TEXT          NOT NULL DEFAULT '',
    measurable_contributions        TEXT          NOT NULL DEFAULT '',
    external_contributions          TEXT          NOT NULL DEFAULT '',
    apa_references                  TEXT          NOT NULL DEFAULT '',
    authorship_declaration_accepted BOOLEAN       NOT NULL DEFAULT FALSE,
    authorship_accepted_at          TIMESTAMPTZ,
    status                          VARCHAR(16)   NOT NULL DEFAULT 'draft',
    submitted_at                    TIMESTAMPTZ,
    mentor_feedback                 TEXT          NOT NULL DEFAULT '',
    verified_by                     UUID,
    verified_at                     TIMESTAMPTZ,
    created_at                      TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
    updated_at                      TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
    PRIMARY KEY (project_id, user_id),
    CONSTRAINT chk_club_chapter_status CHECK (status IN ('draft', 'submitted', 'verified'))
);

COMMENT ON TABLE club.project_individual_chapters IS 'Kapitulli individual 3+n dhe Deklarata e Autorësisë për çdo anëtar nxënës të projektit.';

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_club_proj_ind_chapters_updated_at') THEN
        CREATE TRIGGER trg_club_proj_ind_chapters_updated_at
            BEFORE UPDATE ON club.project_individual_chapters
            FOR EACH ROW EXECUTE FUNCTION club.set_updated_at();
    END IF;
END $$;

-- -----------------------------------------------------------------------------
-- 6. club.project_weekly_logs (Regjistri Javor "Di – Bën – Reklamon" — Kreu II)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS club.project_weekly_logs (
    id              UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id      UUID          NOT NULL REFERENCES club.projects (id) ON DELETE CASCADE,
    user_id         UUID          NOT NULL,
    week_number     INTEGER       NOT NULL,
    di_theory       TEXT          NOT NULL,
    ben_practice    TEXT          NOT NULL,
    reklamon_demo   TEXT          NOT NULL,
    blockers        TEXT          NOT NULL DEFAULT '',
    mentor_note     TEXT          NOT NULL DEFAULT '',
    verified_by     UUID,
    verified_at     TIMESTAMPTZ,
    created_at      TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
    updated_at      TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_club_proj_weekly_log UNIQUE (project_id, user_id, week_number),
    CONSTRAINT chk_club_weekly_log_num CHECK (week_number >= 1 AND week_number <= 52)
);

COMMENT ON TABLE club.project_weekly_logs IS 'Regjistri javor i progresit sipas rubrikës 3-shtyllëshe "Di – Bën – Reklamon".';

CREATE INDEX IF NOT EXISTS idx_club_proj_weekly_logs_proj
    ON club.project_weekly_logs (project_id, week_number DESC);

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_club_proj_weekly_logs_updated_at') THEN
        CREATE TRIGGER trg_club_proj_weekly_logs_updated_at
            BEFORE UPDATE ON club.project_weekly_logs
            FOR EACH ROW EXECUTE FUNCTION club.set_updated_at();
    END IF;
END $$;

-- -----------------------------------------------------------------------------
-- 7. Komisioni Vlerësues & Vlerësimi i Dyfishtë A+B (Kreu IV)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS club.project_commission_members (
    project_id       UUID         NOT NULL REFERENCES club.projects (id) ON DELETE CASCADE,
    user_id          UUID         NOT NULL,
    commission_role  VARCHAR(16)  NOT NULL,
    assigned_by      UUID         NOT NULL,
    assigned_at      TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    PRIMARY KEY (project_id, user_id),
    CONSTRAINT chk_club_comm_role CHECK (commission_role IN ('chair', 'member'))
);

-- Vetëm 1 Kryetar (chair) për projekt
CREATE UNIQUE INDEX IF NOT EXISTS uq_club_proj_commission_chair
    ON club.project_commission_members (project_id)
    WHERE commission_role = 'chair';

COMMENT ON TABLE club.project_commission_members IS 'Anëtarët e Komisionit Vlerësues (staf ekzistues, min. 2 anëtarë: 1 chair + anëtarë).';

CREATE TABLE IF NOT EXISTS club.project_commission_scores (
    id                      UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id              UUID          NOT NULL REFERENCES club.projects (id) ON DELETE CASCADE,
    evaluator_id            UUID          NOT NULL,
    score_scope             VARCHAR(16)   NOT NULL,
    target_user_id          UUID,
    -- Komponenti A (Vlerësimi i Projektit: 0–100)
    technical_quality       NUMERIC(5,2),
    functionality_score     NUMERIC(5,2),
    integration_score       NUMERIC(5,2),
    documentation_score     NUMERIC(5,2),
    -- Komponenti B (Vlerësimi Individual 3+n & Di-Bën-Reklamon: 0–100)
    personal_contribution   NUMERIC(5,2),
    technical_depth         NUMERIC(5,2),
    problem_solving         NUMERIC(5,2),
    presentation_score      NUMERIC(5,2),
    -- Rezultati i agreguar & nota zyrtare 4–10
    total_score             NUMERIC(5,2)  NOT NULL,
    grade                   SMALLINT      NOT NULL,
    comments                TEXT          NOT NULL DEFAULT '',
    created_at              TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
    updated_at              TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_club_comm_score_scope CHECK (score_scope IN ('project', 'individual')),
    CONSTRAINT chk_club_comm_score_total CHECK (total_score >= 0 AND total_score <= 100),
    CONSTRAINT chk_club_comm_score_grade CHECK (grade >= 4 AND grade <= 10),
    CONSTRAINT chk_club_comm_score_fields CHECK (
        (
            score_scope = 'project'
            AND target_user_id IS NULL
            AND technical_quality IS NOT NULL AND technical_quality BETWEEN 0 AND 100
            AND functionality_score IS NOT NULL AND functionality_score BETWEEN 0 AND 100
            AND integration_score IS NOT NULL AND integration_score BETWEEN 0 AND 100
            AND documentation_score IS NOT NULL AND documentation_score BETWEEN 0 AND 100
        ) OR (
            score_scope = 'individual'
            AND target_user_id IS NOT NULL
            AND personal_contribution IS NOT NULL AND personal_contribution BETWEEN 0 AND 100
            AND technical_depth IS NOT NULL AND technical_depth BETWEEN 0 AND 100
            AND problem_solving IS NOT NULL AND problem_solving BETWEEN 0 AND 100
            AND presentation_score IS NOT NULL AND presentation_score BETWEEN 0 AND 100
        )
    )
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_club_comm_score_project
    ON club.project_commission_scores (project_id, evaluator_id)
    WHERE score_scope = 'project';

CREATE UNIQUE INDEX IF NOT EXISTS uq_club_comm_score_individual
    ON club.project_commission_scores (project_id, evaluator_id, target_user_id)
    WHERE score_scope = 'individual';

COMMENT ON TABLE club.project_commission_scores IS 'Vlerësimet e dyfishta (Komponenti A i projektit & Komponenti B individual) të Komisionit Vlerësues.';

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_club_proj_comm_scores_updated_at') THEN
        CREATE TRIGGER trg_club_proj_comm_scores_updated_at
            BEFORE UPDATE ON club.project_commission_scores
            FOR EACH ROW EXECUTE FUNCTION club.set_updated_at();
    END IF;
END $$;

-- Pronësia te club_user dhe leje read-only për backup_reader
DO $$
DECLARE
    tbl TEXT;
BEGIN
    FOREACH tbl IN ARRAY ARRAY[
        'club.project_gates',
        'club.project_certification_forms',
        'club.project_individual_chapters',
        'club.project_weekly_logs',
        'club.project_commission_members',
        'club.project_commission_scores'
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
VALUES ('013_official_project_manual_gates_commission')
ON CONFLICT (version) DO NOTHING;

-- -----------------------------------------------------------------------------
-- 8. Skema "core": kategoritë e reja të njoftimeve për Bllokun 3
-- -----------------------------------------------------------------------------
ALTER TABLE core.notifications
    DROP CONSTRAINT IF EXISTS chk_core_notif_category;
ALTER TABLE core.notifications
    ADD CONSTRAINT chk_core_notif_category
    CHECK (category IN (
        'enrollment', 'submission', 'evaluation', 'material', 'system',
        'club_approval', 'club_report', 'level_progression',
        'purchase_order', 'equipment_reservation', 'catalog_match',
        'project_gate', 'commission_evaluation'
    ));

INSERT INTO core.schema_migrations (version)
VALUES ('013_official_project_manual_gates_commission')
ON CONFLICT (version) DO NOTHING;

COMMIT;
