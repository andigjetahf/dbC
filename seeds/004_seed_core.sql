-- =============================================================================
-- 004_seed_core.sql — Cilësimet globale fillestare në core.system_settings
-- =============================================================================

SET search_path TO core, public;

INSERT INTO core.system_settings (key, value, description, is_public)
VALUES
    (
        'max_clubs_per_student',
        '3'::jsonb,
        'Numri maksimal i klubeve aktive ku mund të marrë pjesë një nxënës në vitin shkollor aktiv.',
        TRUE
    ),
    (
        'max_upload_size_mb',
        '100'::jsonb,
        'Madhësia maksimale standarde (MB) për çdo skedar të ngarkuar në storageC.',
        TRUE
    ),
    (
        'allowed_upload_extensions',
        '["pdf","docx","pptx","zip","png","jpg","jpeg","webp","gif","mp4","webm","txt","md"]'::jsonb,
        'Ekstensionet e lejuara të skedarëve për materialet dhe projektet.',
        TRUE
    ),
    (
        'default_project_team_min',
        '2'::jsonb,
        'Numri minimal i nxënësve për një projekt në grup.',
        TRUE
    ),
    (
        'default_project_team_max',
        '5'::jsonb,
        'Numri maksimal i nxënësve për një projekt në grup.',
        TRUE
    ),
    (
        'presigned_put_ttl_seconds',
        '900'::jsonb,
        'Kohëzgjatja (sekonda) e Presigned PUT URL-ve për ngarkim në MinIO.',
        FALSE
    ),
    (
        'presigned_get_ttl_seconds',
        '300'::jsonb,
        'Kohëzgjatja (sekonda) e Presigned GET URL-ve për shkarkim nga MinIO.',
        FALSE
    ),
    (
        'default_academic_year_code',
        '"2026-2027"'::jsonb,
        'Kodi i vitit shkollor aktual si referencë e shpejtë.',
        TRUE
    ),
    (
        'smtp_enabled',
        'false'::jsonb,
        'Statusi logjik i kanalit SMTP (kontrollohet gjithashtu nga SMTP_ENABLED në .env).',
        FALSE
    )
ON CONFLICT (key) DO NOTHING;
