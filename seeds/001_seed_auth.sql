-- =============================================================================
-- 001_seed_auth.sql — Seed fillestar për mapimin e grupeve AD (ADR-015)
-- Prioriteti: IT_Admins (4) > Drejtoria (3) > Mesuesit (2) > Nxenesit (1)
-- =============================================================================

SET search_path TO auth, public;

INSERT INTO auth.ad_group_mappings (ad_group_name, env_var_key, mapped_school_role, priority, is_active)
VALUES
    ('IT_Admins',  'AD_GROUP_ADMINS',    'Admin',     4, TRUE),
    ('Drejtoria',  'AD_GROUP_DREJTORIA', 'Drejtoria', 3, TRUE),
    ('Mesuesit',   'AD_GROUP_MESUESIT',  'Mesues',    2, TRUE),
    ('Nxenesit',   'AD_GROUP_NXENESIT',  'Nxenes',    1, TRUE)
ON CONFLICT (ad_group_name) DO NOTHING;
