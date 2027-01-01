-- =============================================================================
-- 002_seed_route.sql — Katalogu i roleve, lejeve atomike & role_permissions
-- =============================================================================

SET search_path TO route, public;

-- 1. Rolet zyrtare
INSERT INTO route.roles (code, scope, description)
VALUES
    ('Admin',             'global', 'Administratori i sistemit / IT me qasje të plotë menaxhimi.'),
    ('Drejtoria',         'global', 'Drejtoria e shkollës — lexim dhe raporte globale.'),
    ('Mesues',            'club',   'Mësues — krijon klube, menaxhon klubet e tij, ngarkon materiale, vlerëson projekte.'),
    ('Koordinator_Klubi', 'club',   'Nxënës i caktuar nga mësuesi me leje të deleguara brenda klubit.'),
    ('Nxenes',            'club',   'Nxënës — anëtar klubi dhe autor projektesh individuale/në grup.')
ON CONFLICT (code) DO NOTHING;

-- 2. Lejet atomike
INSERT INTO route.permissions (code, category, description, is_delegable)
VALUES
    ('system.configure',   'system',   'Ndryshimi i system_settings dhe AD mappings.',                     FALSE),
    ('audit.read',         'system',   'Leximi i audit log-eve globale dhe të politikave.',              FALSE),
    ('backup.read',        'system',   'Shikimi i statusit të backup_runs.',                             FALSE),
    ('report.read',        'reports',  'Leximi i raporteve globale shkollore.',                          FALSE),
    ('year.manage',        'academic', 'Krijimi, aktivizimi dhe arkivimi i viteve shkollore.',           FALSE),
    ('club.create',        'club',     'Krijimi i një klubi të ri.',                                     FALSE),
    ('club.manage',        'club',     'Modifikimi dhe arkivimi i klubit.',                              FALSE),
    ('club.read_all',      'club',     'Leximi i të gjitha klubeve përfshirë Club_Only.',                FALSE),
    ('member.join',        'member',   'Vetëregjistrim ose kërkesë hyrjeje në klub.',                    FALSE),
    ('member.manage',      'member',   'Shtim/heqje manuale e anëtarëve të klubit.',                     FALSE),
    ('member.approve',     'member',   'Miratimi ose refuzimi i kërkesave për hyrje në klub.',           TRUE),
    ('coordinator.assign', 'member',   'Caktimi/heqja e Koordinator_Klubi dhe lejeve të deleguara.',     FALSE),
    ('module.manage',      'material', 'Krijimi, renditja dhe fshirja e moduleve të klubit.',            TRUE),
    ('material.read_draft','material', 'Leximi i materialeve Draft ose Scheduled.',                      TRUE),
    ('material.upload',    'material', 'Ngarkimi dhe modifikimi i materialeve mësimore.',                TRUE),
    ('material.publish',   'material', 'Publikimi/planifikimi i materialeve mësimore.',                  TRUE),
    ('material.delete',    'material', 'Fshirja e materialeve mësimore.',                                FALSE),
    ('project.create',     'project',  'Krijimi i projekteve individuale ose në grup.',                  FALSE),
    ('project.submit',     'project',  'Ngarkimi i versioneve/linqeve dhe dorëzimi i projektit.',        FALSE),
    ('project.read_all',   'project',  'Shikimi i të gjitha projekteve të klubit.',                      FALSE),
    ('project.evaluate',   'project',  'Vlerësimi i projekteve (Needs_Revision/Approved/Evaluated).',    FALSE)
ON CONFLICT (code) DO NOTHING;

-- 3. Matrica bazë role_permissions
WITH mapping (role_code, perm_code) AS (
    VALUES
        -- Admin
        ('Admin', 'system.configure'),
        ('Admin', 'audit.read'),
        ('Admin', 'backup.read'),
        ('Admin', 'report.read'),
        ('Admin', 'year.manage'),
        ('Admin', 'club.create'),
        ('Admin', 'club.manage'),
        ('Admin', 'club.read_all'),
        ('Admin', 'member.manage'),
        ('Admin', 'member.approve'),
        ('Admin', 'coordinator.assign'),
        ('Admin', 'module.manage'),
        ('Admin', 'material.read_draft'),
        ('Admin', 'material.upload'),
        ('Admin', 'material.publish'),
        ('Admin', 'material.delete'),
        ('Admin', 'project.read_all'),
        ('Admin', 'project.evaluate'),
        -- Drejtoria (read-only + raporte + audit)
        ('Drejtoria', 'report.read'),
        ('Drejtoria', 'audit.read'),
        ('Drejtoria', 'club.read_all'),
        ('Drejtoria', 'project.read_all'),
        -- Mesues (brenda klubit të tij + krijim klubi)
        ('Mesues', 'club.create'),
        ('Mesues', 'club.manage'),
        ('Mesues', 'member.manage'),
        ('Mesues', 'member.approve'),
        ('Mesues', 'coordinator.assign'),
        ('Mesues', 'module.manage'),
        ('Mesues', 'material.read_draft'),
        ('Mesues', 'material.upload'),
        ('Mesues', 'material.publish'),
        ('Mesues', 'material.delete'),
        ('Mesues', 'project.read_all'),
        ('Mesues', 'project.evaluate'),
        -- Koordinator_Klubi (bazë = anëtar; lejet shtesë jepen via user_club_permission_overrides)
        ('Koordinator_Klubi', 'project.create'),
        ('Koordinator_Klubi', 'project.submit'),
        -- Nxenes
        ('Nxenes', 'member.join'),
        ('Nxenes', 'project.create'),
        ('Nxenes', 'project.submit')
)
INSERT INTO route.role_permissions (role_id, permission_id)
SELECT r.id, p.id
FROM mapping m
JOIN route.roles r ON r.code = m.role_code
JOIN route.permissions p ON p.code = m.perm_code
ON CONFLICT (role_id, permission_id) DO NOTHING;
