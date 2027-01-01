-- =============================================================================
-- 014_departments_and_dynamic_limits.sql — Përditësimi #43 (Hapi D1)
-- Prezantimi i entitetit Departament (club.departments) dhe kufijve dinamikë:
--   1) Leja RBAC `department.manage` (vetëm Admin, is_delegable = FALSE)
--   2) Fallback global `max_projects_per_student` = 2 në core.system_settings
--   3) Tabela `club.departments` me head_user_id dhe kufij dinamikë nullable
--      (max_clubs_per_student, max_projects_per_student, default_team_min/max)
--   4) Seed kanonik i 5 departamenteve (elektronike, informatike, mekatronike,
--      ai_smart, pergjithshme)
--   5) Shtimi & backfill i `department_id` në club.clubs dhe
--      club.project_catalog_topics (duke ruajtur category/domain_category si etiketa dytësore)
--   6) Zgjerimi i `chk_club_project_team_bounds` në 1..6 për projektet group medium/hard
-- Parim: 100% idempotent. Ekzekutohet si postgres superuser në një transaksion.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Skema "route": leja atomike `department.manage` (vetëm Admin)
-- -----------------------------------------------------------------------------
INSERT INTO route.permissions (code, category, description, is_delegable)
VALUES (
    'department.manage',
    'system',
    'Krijim, editim, caktim i Shefit të Departamentit, kufij dinamikë dhe arkivim/fshirje e departamenteve.',
    FALSE
)
ON CONFLICT (code) DO NOTHING;

INSERT INTO route.role_permissions (role_id, permission_id)
SELECT r.id, p.id
FROM route.roles r
JOIN route.permissions p ON p.code = 'department.manage'
WHERE r.code = 'Admin'
ON CONFLICT (role_id, permission_id) DO NOTHING;

INSERT INTO route.schema_migrations (version)
VALUES ('014_departments_and_dynamic_limits')
ON CONFLICT (version) DO NOTHING;

-- -----------------------------------------------------------------------------
-- 2. Skema "core": vlera globale fallback `max_projects_per_student`
-- -----------------------------------------------------------------------------
INSERT INTO core.system_settings (key, value, description, is_public)
VALUES (
    'max_projects_per_student',
    '2'::jsonb,
    'Numri maksimal parazgjedhje i projekteve aktive (draft/submitted/needs_revision) për nxënës brenda një departamenti në vitin shkollor aktiv.',
    TRUE
)
ON CONFLICT (key) DO NOTHING;

INSERT INTO core.schema_migrations (version)
VALUES ('014_departments_and_dynamic_limits')
ON CONFLICT (version) DO NOTHING;

-- -----------------------------------------------------------------------------
-- 3. Skema "club": tabela club.departments
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS club.departments (
    id                        UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
    code                      VARCHAR(32)   NOT NULL UNIQUE,
    slug                      VARCHAR(64)   NOT NULL UNIQUE,
    name                      VARCHAR(160)  NOT NULL,
    description               TEXT          NOT NULL DEFAULT '',
    head_user_id              UUID,         -- UUID logjik -> auth.users.id (1 shef max për departament; 1 përdorues mund të drejtojë 0..n departamente)
    max_clubs_per_student     SMALLINT,
    max_projects_per_student  SMALLINT,
    default_team_min          SMALLINT,
    default_team_max          SMALLINT,
    is_active                 BOOLEAN       NOT NULL DEFAULT TRUE,
    archived_at               TIMESTAMPTZ,
    created_by                UUID,         -- UUID logjik -> auth.users.id
    created_at                TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
    updated_at                TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_club_dept_code_format CHECK (code ~ '^[a-z0-9_]+$'),
    CONSTRAINT chk_club_dept_slug_format CHECK (slug ~ '^[a-z0-9-]+$'),
    CONSTRAINT chk_club_dept_max_clubs
        CHECK (max_clubs_per_student IS NULL OR (max_clubs_per_student >= 1 AND max_clubs_per_student <= 20)),
    CONSTRAINT chk_club_dept_max_projects
        CHECK (max_projects_per_student IS NULL OR (max_projects_per_student >= 1 AND max_projects_per_student <= 20)),
    CONSTRAINT chk_club_dept_team_min
        CHECK (default_team_min IS NULL OR (default_team_min >= 1 AND default_team_min <= 6)),
    CONSTRAINT chk_club_dept_team_max
        CHECK (default_team_max IS NULL OR (default_team_max >= 1 AND default_team_max <= 6)),
    CONSTRAINT chk_club_dept_team_order
        CHECK (default_team_min IS NULL OR default_team_max IS NULL OR default_team_min <= default_team_max),
    CONSTRAINT chk_club_dept_archived_at
        CHECK ((is_active = FALSE AND archived_at IS NOT NULL) OR is_active = TRUE)
);

COMMENT ON TABLE club.departments IS 'Departamentet zyrtare të shkollës, me head_user_id (burim autoritativ i skopit të miratimeve) dhe kufij dinamikë nullable.';

CREATE INDEX IF NOT EXISTS idx_club_departments_head_active
    ON club.departments (head_user_id)
    WHERE head_user_id IS NOT NULL AND is_active = TRUE;

CREATE INDEX IF NOT EXISTS idx_club_departments_active_name
    ON club.departments (is_active, name);

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_club_departments_updated_at') THEN
        CREATE TRIGGER trg_club_departments_updated_at
            BEFORE UPDATE ON club.departments
            FOR EACH ROW EXECUTE FUNCTION club.set_updated_at();
    END IF;
END $$;

-- -----------------------------------------------------------------------------
-- 4. Seed kanonik i 5 departamenteve fillestare
-- -----------------------------------------------------------------------------
INSERT INTO club.departments (code, slug, name, description)
VALUES
    (
        'elektronike',
        'elektronike',
        'Elektronikë',
        'Qarqe elektronike, PCB, sisteme të ngulitura, Arduino/ESP32 dhe sensorikë.'
    ),
    (
        'informatike',
        'informatike',
        'Informatikë',
        'Zhvillim softueri, web/mobile, databaza, rrjeta kompjuterike dhe siguri kibernetike.'
    ),
    (
        'mekatronike',
        'mekatronike',
        'Mekatronikë',
        'Robotikë mekanike, automatizim industrial, CNC, printim 3D dhe CAD/CAM.'
    ),
    (
        'ai_smart',
        'ai-smart',
        'Inteligjencë Artificiale & Sisteme Smart',
        'Machine Learning, AI i aplikuar, IoT dhe sisteme inteligjente/automatizimi.'
    ),
    (
        'pergjithshme',
        'pergjithshme',
        'Ndërdisiplinor / Të tjera',
        'Klube dhe projekte ndërdisiplinore ose jashtë kategorive kryesore.'
    )
ON CONFLICT (code) DO NOTHING;

-- -----------------------------------------------------------------------------
-- 5. Lidhja e club.clubs me department_id dhe backfill nga category
-- -----------------------------------------------------------------------------
ALTER TABLE club.clubs
    ADD COLUMN IF NOT EXISTS department_id UUID REFERENCES club.departments (id) ON DELETE RESTRICT;

UPDATE club.clubs c
SET department_id = d.id
FROM club.departments d
WHERE c.department_id IS NULL
  AND d.code = CASE
      WHEN LOWER(COALESCE(c.category, '')) ~ '(ai|inteligj|machine|ml|smart|iot|data)' THEN 'ai_smart'
      WHEN LOWER(COALESCE(c.category, '')) ~ '(elektron|pcb|arduino|esp|qark|sensor|energj|elektrik)' THEN 'elektronike'
      WHEN LOWER(COALESCE(c.category, '')) ~ '(mekatron|robot|cnc|3d|print|cad|mekan|automat)' THEN 'mekatronike'
      WHEN LOWER(COALESCE(c.category, '')) ~ '(informat|program|soft|web|mobile|cyber|siguri|rrjet|network|coding|dev|it)' THEN 'informatike'
      ELSE 'pergjithshme'
  END;

ALTER TABLE club.clubs
    ALTER COLUMN department_id SET NOT NULL;

CREATE INDEX IF NOT EXISTS idx_club_clubs_department_status
    ON club.clubs (department_id, status);

-- -----------------------------------------------------------------------------
-- 6. Lidhja e club.project_catalog_topics me department_id dhe backfill nga domain_category
-- -----------------------------------------------------------------------------
ALTER TABLE club.project_catalog_topics
    ADD COLUMN IF NOT EXISTS department_id UUID REFERENCES club.departments (id) ON DELETE RESTRICT;

UPDATE club.project_catalog_topics t
SET department_id = d.id
FROM club.departments d
WHERE t.department_id IS NULL
  AND d.code = CASE
      WHEN LOWER(COALESCE(t.domain_category, '')) ~ '(ai|inteligj|machine|ml|smart|iot|data)' THEN 'ai_smart'
      WHEN LOWER(COALESCE(t.domain_category, '')) ~ '(elektron|pcb|arduino|esp|qark|sensor|energj|elektrik)' THEN 'elektronike'
      WHEN LOWER(COALESCE(t.domain_category, '')) ~ '(mekatron|robot|cnc|3d|print|cad|mekan|automat)' THEN 'mekatronike'
      WHEN LOWER(COALESCE(t.domain_category, '')) ~ '(informat|program|soft|web|mobile|cyber|siguri|rrjet|network|coding|dev|it)' THEN 'informatike'
      ELSE 'pergjithshme'
  END;

ALTER TABLE club.project_catalog_topics
    ALTER COLUMN department_id SET NOT NULL;

CREATE INDEX IF NOT EXISTS idx_club_cat_topics_department_status
    ON club.project_catalog_topics (department_id, status, target_tier, created_at DESC);

-- -----------------------------------------------------------------------------
-- 7. Lejo kufijtë 1..6 për projektet në grup medium/hard sipas departamentit
--    (default mbetet 2..5 kur departamenti nuk ka override; legendary ruan 1..6)
-- -----------------------------------------------------------------------------
ALTER TABLE club.projects
    DROP CONSTRAINT IF EXISTS chk_club_project_team_bounds;
ALTER TABLE club.projects
    ADD CONSTRAINT chk_club_project_team_bounds CHECK (
        min_team_size >= 1
        AND max_team_size >= min_team_size
        AND (
            (project_type = 'individual' AND min_team_size = 1 AND max_team_size = 1)
            OR (project_type = 'group' AND min_team_size >= 1 AND max_team_size <= 6)
        )
    );

-- Pronësia te club_user dhe leje read-only për backup_reader
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'club_user') THEN
        ALTER TABLE club.departments OWNER TO club_user;
    END IF;
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'backup_reader') THEN
        GRANT SELECT ON TABLE club.departments TO backup_reader;
    END IF;
END $$;

INSERT INTO club.schema_migrations (version)
VALUES ('014_departments_and_dynamic_limits')
ON CONFLICT (version) DO NOTHING;

COMMIT;
