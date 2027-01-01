-- =============================================================================
-- 007_new_roles_and_club_approval.sql — Faza 1A
-- 1) Shton rolet globale AD: Shef_Departamenti (Shefa_Departamenti) dhe
--    Zyra_Mesimore (Zyra_Mesimore) me prioritet:
--    IT_Admins (6) > Drejtoria (5) > Zyra_Mesimore (4) >
--    Shefa_Departamenti (3) > Mesuesit (2) > Nxenesit (1).
-- 2) Shton rolet e klubit/projektit: Mesues_Primar, Mesues_Mentor,
--    Leader_Projekti, si dhe lejen atomike 'club.approve'.
-- 3) Migron rekordet ekzistuese:
--    - club.club_members: 'teacher' -> 'primary_teacher'
--    - route.club_role_assignments: 'Mesues' -> 'Mesues_Primar'
-- 4) Shton statuset 'pending_approval' dhe 'rejected' ne club.clubs + fushat
--    reviewed_by, reviewed_at, review_note.
-- 5) Shton kategorine 'club_approval' te core.notifications.
-- Parim: 100% idempotent. Ekzekutohet si postgres superuser per te mbuluar
-- te 4 skemat e izoluara ne nje transaksion te vetem.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Skema "auth": rolet globale dhe mapimi i grupeve AD
-- -----------------------------------------------------------------------------
ALTER TABLE auth.users
    DROP CONSTRAINT IF EXISTS chk_auth_users_school_role;
ALTER TABLE auth.users
    ADD CONSTRAINT chk_auth_users_school_role
    CHECK (school_role IN (
        'Admin', 'Drejtoria', 'Zyra_Mesimore', 'Shef_Departamenti', 'Mesues', 'Nxenes'
    ));

ALTER TABLE auth.ad_group_mappings
    DROP CONSTRAINT IF EXISTS chk_auth_ad_map_role;
ALTER TABLE auth.ad_group_mappings
    ADD CONSTRAINT chk_auth_ad_map_role
    CHECK (mapped_school_role IN (
        'Admin', 'Drejtoria', 'Zyra_Mesimore', 'Shef_Departamenti', 'Mesues', 'Nxenes'
    ));

ALTER TABLE auth.refresh_sessions
    DROP CONSTRAINT IF EXISTS chk_auth_refresh_active_role;
ALTER TABLE auth.refresh_sessions
    ADD CONSTRAINT chk_auth_refresh_active_role
    CHECK (
        active_role IS NULL
        OR active_role IN (
            'Admin', 'Drejtoria', 'Zyra_Mesimore', 'Shef_Departamenti', 'Mesues', 'Nxenes'
        )
    );

-- Perditeso prioritetet ekzistuese dhe shto 2 grupet e reja AD (idempotent)
UPDATE auth.ad_group_mappings SET priority = 6 WHERE ad_group_name = 'IT_Admins';
UPDATE auth.ad_group_mappings SET priority = 5 WHERE ad_group_name = 'Drejtoria';
UPDATE auth.ad_group_mappings SET priority = 2 WHERE ad_group_name = 'Mesuesit';
UPDATE auth.ad_group_mappings SET priority = 1 WHERE ad_group_name = 'Nxenesit';

INSERT INTO auth.ad_group_mappings (ad_group_name, env_var_key, mapped_school_role, priority, is_active)
VALUES
    ('Zyra_Mesimore',      'AD_GROUP_ZYRA_MESIMORE',      'Zyra_Mesimore',      4, TRUE),
    ('Shefa_Departamenti', 'AD_GROUP_SHEFA_DEPARTAMENTI', 'Shef_Departamenti',  3, TRUE)
ON CONFLICT (ad_group_name) DO UPDATE
SET env_var_key        = EXCLUDED.env_var_key,
    mapped_school_role = EXCLUDED.mapped_school_role,
    priority           = EXCLUDED.priority;

INSERT INTO auth.schema_migrations (version)
VALUES ('007_new_roles_and_club_approval')
ON CONFLICT (version) DO NOTHING;

-- -----------------------------------------------------------------------------
-- 2. Skema "route": rolet e reja, leja 'club.approve' & migrimi i caktimit
-- -----------------------------------------------------------------------------
INSERT INTO route.roles (code, scope, description)
VALUES
    ('Zyra_Mesimore',     'global', 'Zyra Mësimore — lexim dhe raporte globale në Fazën 1.'),
    ('Shef_Departamenti', 'global', 'Shef Departamenti — miraton/refuzon klubet e reja në shkallë shkolle.'),
    ('Mesues_Primar',     'club',   'Mësuesi primar (pronar/krijues) i klubit.'),
    ('Mesues_Mentor',     'club',   'Mësues mentor brenda klubit (materiale, projekte dhe vlerësime).'),
    ('Leader_Projekti',   'club',   'Nxënës lider i një projekti brenda klubit.')
ON CONFLICT (code) DO NOTHING;

INSERT INTO route.permissions (code, category, description, is_delegable)
VALUES
    ('club.approve', 'club', 'Miratimi ose refuzimi i klubeve në pritje (pending_approval).', FALSE)
ON CONFLICT (code) DO NOTHING;

WITH mapping (role_code, perm_code) AS (
    VALUES
        -- Admin merr edhe lejen club.approve
        ('Admin', 'club.approve'),
        -- Shef_Departamenti: miratim klubesh + lexim/raporte
        ('Shef_Departamenti', 'club.approve'),
        ('Shef_Departamenti', 'club.read_all'),
        ('Shef_Departamenti', 'project.read_all'),
        ('Shef_Departamenti', 'report.read'),
        -- Zyra_Mesimore: lexim dhe raporte globale (si Drejtoria ne Fazen 1)
        ('Zyra_Mesimore', 'club.read_all'),
        ('Zyra_Mesimore', 'project.read_all'),
        ('Zyra_Mesimore', 'report.read'),
        -- Mesues_Primar: menaxhim i plote i klubit te vet
        ('Mesues_Primar', 'club.create'),
        ('Mesues_Primar', 'club.manage'),
        ('Mesues_Primar', 'member.manage'),
        ('Mesues_Primar', 'member.approve'),
        ('Mesues_Primar', 'coordinator.assign'),
        ('Mesues_Primar', 'module.manage'),
        ('Mesues_Primar', 'material.read_draft'),
        ('Mesues_Primar', 'material.upload'),
        ('Mesues_Primar', 'material.publish'),
        ('Mesues_Primar', 'material.delete'),
        ('Mesues_Primar', 'project.read_all'),
        ('Mesues_Primar', 'project.evaluate'),
        -- Mesues_Mentor: mentorim, materiale & vleresime (pa arkivim/caktim koordinatori)
        ('Mesues_Mentor', 'module.manage'),
        ('Mesues_Mentor', 'material.read_draft'),
        ('Mesues_Mentor', 'material.upload'),
        ('Mesues_Mentor', 'material.publish'),
        ('Mesues_Mentor', 'project.read_all'),
        ('Mesues_Mentor', 'project.evaluate'),
        -- Leader_Projekti: baze e njejte me anetarin e klubit
        ('Leader_Projekti', 'project.create'),
        ('Leader_Projekti', 'project.submit')
)
INSERT INTO route.role_permissions (role_id, permission_id)
SELECT r.id, p.id
FROM mapping m
JOIN route.roles r ON r.code = m.role_code
JOIN route.permissions p ON p.code = m.perm_code
ON CONFLICT (role_id, permission_id) DO NOTHING;

-- Migro caktimet ekzistuese 'Mesues' -> 'Mesues_Primar' ne route.club_role_assignments
UPDATE route.club_role_assignments cra
SET role_id = r_new.id
FROM route.roles r_old, route.roles r_new
WHERE cra.role_id = r_old.id
  AND r_old.code = 'Mesues'
  AND r_new.code = 'Mesues_Primar';

INSERT INTO route.schema_migrations (version)
VALUES ('007_new_roles_and_club_approval')
ON CONFLICT (version) DO NOTHING;

-- -----------------------------------------------------------------------------
-- 3. Skema "club": statuset e miratimit & migrimi teacher -> primary_teacher
-- -----------------------------------------------------------------------------
ALTER TABLE club.clubs
    DROP CONSTRAINT IF EXISTS chk_club_status;
ALTER TABLE club.clubs
    ADD CONSTRAINT chk_club_status
    CHECK (status IN ('draft', 'pending_approval', 'active', 'rejected', 'archived'));

ALTER TABLE club.clubs
    ADD COLUMN IF NOT EXISTS reviewed_by UUID,
    ADD COLUMN IF NOT EXISTS reviewed_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS review_note TEXT NOT NULL DEFAULT '';

CREATE INDEX IF NOT EXISTS idx_club_clubs_pending_approval
    ON club.clubs (created_at DESC)
    WHERE status = 'pending_approval';

-- Zgjero member_role dhe migro rekordet ekzistuese 'teacher' -> 'primary_teacher'
ALTER TABLE club.club_members
    DROP CONSTRAINT IF EXISTS chk_club_member_role;

UPDATE club.club_members
SET member_role = 'primary_teacher'
WHERE member_role = 'teacher';

ALTER TABLE club.club_members
    ADD CONSTRAINT chk_club_member_role
    CHECK (member_role IN ('primary_teacher', 'mentor', 'coordinator', 'student'));

COMMENT ON COLUMN club.clubs.reviewed_by IS 'UUID logjik i Shef_Departamenti/Admin qe aprovoi ose refuzoi klubin.';
COMMENT ON COLUMN club.clubs.review_note IS 'Komenti i shqyrtimit (i detyrueshem gjate refuzimit/kthimit).';

INSERT INTO club.schema_migrations (version)
VALUES ('007_new_roles_and_club_approval')
ON CONFLICT (version) DO NOTHING;

-- -----------------------------------------------------------------------------
-- 4. Skema "core": kategoria e re 'club_approval' per njoftime
-- -----------------------------------------------------------------------------
ALTER TABLE core.notifications
    DROP CONSTRAINT IF EXISTS chk_core_notif_category;
ALTER TABLE core.notifications
    ADD CONSTRAINT chk_core_notif_category
    CHECK (category IN (
        'enrollment', 'submission', 'evaluation', 'material', 'system', 'club_approval'
    ));

INSERT INTO core.schema_migrations (version)
VALUES ('007_new_roles_and_club_approval')
ON CONFLICT (version) DO NOTHING;

COMMIT;
