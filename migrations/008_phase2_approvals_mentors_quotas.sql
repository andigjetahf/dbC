-- =============================================================================
-- 008_phase2_approvals_mentors_quotas.sql — Faza 2A
-- 1) Skema "route": shton lejet atomike:
--    - material.approve       (Shef_Departamenti, Admin)
--    - project.dept_approve   (Shef_Departamenti, Admin)
--    - project.evaluate_final (Mesues_Primar, Admin)
--    - student.policy_manage  (Zyra_Mesimore, Admin)
-- 2) Skema "club":
--    - club.materials: statuset 'pending_approval'/'rejected' + reviewed_by/at/note
--    - club.projects: dept_approval_status + dept_reviewed_by/at/note
--    - club.project_members: shton 'mentor' ne team_role
--    - club.student_club_policies: tabela e politikave dhe kuotave te nxenesve
-- Parim: 100% idempotent. Ekzekutohet si postgres superuser ne nje transaksion.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Skema "route": lejet e reja atomike dhe mapimi i roleve
-- -----------------------------------------------------------------------------
INSERT INTO route.permissions (code, category, description, is_delegable)
VALUES
    ('material.approve',       'material', 'Miratimi ose refuzimi i materialeve school_public nga Shef Departamenti.', FALSE),
    ('project.dept_approve',   'project',  'Miratimi departamental i projekteve të vlerësuara.',                        FALSE),
    ('project.evaluate_final', 'project',  'Vendimi përfundimtar (approved/evaluated) dhe pikët/nota e projektit.',     FALSE),
    ('student.policy_manage',  'member',   'Menaxhimi i politikave dhe kuotave të nxënësve për klube.',                 FALSE)
ON CONFLICT (code) DO NOTHING;

WITH mapping (role_code, perm_code) AS (
    VALUES
        -- Admin merr te gjitha lejet e reja
        ('Admin', 'material.approve'),
        ('Admin', 'project.dept_approve'),
        ('Admin', 'project.evaluate_final'),
        ('Admin', 'student.policy_manage'),
        -- Shef_Departamenti: miratim i materialeve school_public dhe projekteve te vleresuara
        ('Shef_Departamenti', 'material.approve'),
        ('Shef_Departamenti', 'project.dept_approve'),
        -- Zyra_Mesimore: menaxhim i politikave dhe kuotave te nxenesve
        ('Zyra_Mesimore', 'student.policy_manage'),
        -- Mesues_Primar: vendimi perfundimtar dhe piket/nota (Mesues_Mentor nuk e merr kete leje)
        ('Mesues_Primar', 'project.evaluate_final')
)
INSERT INTO route.role_permissions (role_id, permission_id)
SELECT r.id, p.id
FROM mapping m
JOIN route.roles r ON r.code = m.role_code
JOIN route.permissions p ON p.code = m.perm_code
ON CONFLICT (role_id, permission_id) DO NOTHING;

INSERT INTO route.schema_migrations (version)
VALUES ('008_phase2_approvals_mentors_quotas')
ON CONFLICT (version) DO NOTHING;

-- -----------------------------------------------------------------------------
-- 2. Skema "club": miratimi i materialeve school_public
-- -----------------------------------------------------------------------------
ALTER TABLE club.materials
    DROP CONSTRAINT IF EXISTS chk_club_material_status;
ALTER TABLE club.materials
    ADD CONSTRAINT chk_club_material_status
    CHECK (status IN ('active', 'pending_approval', 'rejected', 'archived'));

ALTER TABLE club.materials
    ADD COLUMN IF NOT EXISTS reviewed_by UUID,
    ADD COLUMN IF NOT EXISTS reviewed_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS review_note TEXT NOT NULL DEFAULT '';

CREATE INDEX IF NOT EXISTS idx_club_materials_pending_approval
    ON club.materials (created_at DESC)
    WHERE status = 'pending_approval';

COMMENT ON COLUMN club.materials.reviewed_by IS 'UUID logjik i Shef_Departamenti/Admin qe miratoi ose refuzoi materialin school_public.';
COMMENT ON COLUMN club.materials.review_note IS 'Komenti i shqyrtimit per materialin (i detyrueshem gjate refuzimit).';

-- -----------------------------------------------------------------------------
-- 3. Skema "club": miratimi departamental i projekteve te vleresuara
-- -----------------------------------------------------------------------------
ALTER TABLE club.projects
    ADD COLUMN IF NOT EXISTS dept_approval_status VARCHAR(24) NOT NULL DEFAULT 'not_required',
    ADD COLUMN IF NOT EXISTS dept_reviewed_by UUID,
    ADD COLUMN IF NOT EXISTS dept_reviewed_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS dept_review_note TEXT NOT NULL DEFAULT '';

DO $$ BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_constraint
        WHERE conname = 'chk_club_project_dept_approval'
          AND conrelid = 'club.projects'::regclass
    ) THEN
        ALTER TABLE club.projects
            ADD CONSTRAINT chk_club_project_dept_approval
            CHECK (dept_approval_status IN ('not_required', 'pending', 'approved', 'rejected'));
    END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_club_projects_dept_pending
    ON club.projects (updated_at DESC)
    WHERE dept_approval_status = 'pending';

COMMENT ON COLUMN club.projects.dept_approval_status IS 'Statusi i miratimit departamental pas vleresimit final nga Mesues_Primar.';
COMMENT ON COLUMN club.projects.dept_reviewed_by IS 'UUID logjik i Shef_Departamenti/Admin qe kreu shqyrtimin departamental.';
COMMENT ON COLUMN club.projects.dept_review_note IS 'Komenti i shqyrtimit departamental te projektit.';

-- -----------------------------------------------------------------------------
-- 4. Skema "club": caktimi i mentoreve (team_role='mentor') ne nivel projekti
-- -----------------------------------------------------------------------------
ALTER TABLE club.project_members
    DROP CONSTRAINT IF EXISTS chk_club_project_team_role;
ALTER TABLE club.project_members
    ADD CONSTRAINT chk_club_project_team_role
    CHECK (team_role IN ('leader', 'member', 'mentor'));

-- -----------------------------------------------------------------------------
-- 5. Skema "club": politikat dhe kuotat e nxenesve (Zyra_Mesimore)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS club.student_club_policies (
    user_id             UUID         NOT NULL, -- UUID logjik -> auth.users.id
    academic_year_id    UUID         NOT NULL REFERENCES club.academic_years (id) ON DELETE CASCADE,
    eligibility_status  VARCHAR(16)  NOT NULL DEFAULT 'eligible',
    max_clubs_override  INTEGER,
    note                TEXT         NOT NULL DEFAULT '',
    updated_by          UUID         NOT NULL, -- UUID logjik -> auth.users.id
    updated_at          TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    PRIMARY KEY (user_id, academic_year_id),
    CONSTRAINT chk_club_student_policy_status
        CHECK (eligibility_status IN ('eligible', 'suspended')),
    CONSTRAINT chk_club_student_policy_max_override
        CHECK (max_clubs_override IS NULL OR (max_clubs_override >= 0 AND max_clubs_override <= 10))
);

COMMENT ON TABLE club.student_club_policies IS 'Politika individuale (eligible/suspended dhe max_clubs_override) per nxenes dhe vit shkollor.';

CREATE INDEX IF NOT EXISTS idx_club_student_policies_year_status
    ON club.student_club_policies (academic_year_id, eligibility_status);

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_club_student_policies_updated_at') THEN
        CREATE TRIGGER trg_club_student_policies_updated_at
            BEFORE UPDATE ON club.student_club_policies
            FOR EACH ROW EXECUTE FUNCTION club.set_updated_at();
    END IF;
END $$;

-- Siguro pronesine e tabeles se re te club_user dhe qasjen read-only per backup_reader
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'club_user') THEN
        ALTER TABLE club.student_club_policies OWNER TO club_user;
    END IF;
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'backup_reader') THEN
        GRANT SELECT ON TABLE club.student_club_policies TO backup_reader;
    END IF;
END $$;

INSERT INTO club.schema_migrations (version)
VALUES ('008_phase2_approvals_mentors_quotas')
ON CONFLICT (version) DO NOTHING;

COMMIT;
