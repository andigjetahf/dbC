-- =============================================================================
-- 005_scheduled_target_visibility.sql — Kolona target_visibility per club.materials
-- Lejon qe materialet me visibility='scheduled' te publikohen ne publish_at
-- si 'club_only' ose 'school_public' (default: 'club_only').
-- Parim: 100% idempotent (mund te riekzekutohet pa gabime).
-- =============================================================================

SET search_path TO club, public;

-- Shto kolonen target_visibility vetem nese nuk ekziston ende
ALTER TABLE club.materials
    ADD COLUMN IF NOT EXISTS target_visibility VARCHAR(20) NOT NULL DEFAULT 'club_only';

-- Shto constraint-in CHECK vetem nese nuk ekziston ende
DO $$ BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_constraint
        WHERE conname = 'chk_club_material_target_visibility'
          AND conrelid = 'club.materials'::regclass
    ) THEN
        ALTER TABLE club.materials
            ADD CONSTRAINT chk_club_material_target_visibility
            CHECK (target_visibility IN ('club_only', 'school_public'));
    END IF;
END $$;

-- Pershtat vlerat ekzistuese per materialet qe tashme jane school_public
UPDATE club.materials
SET target_visibility = 'school_public'
WHERE visibility = 'school_public'
  AND target_visibility <> 'school_public';

COMMENT ON COLUMN club.materials.target_visibility IS
    'Dukshmeria e synuar (club_only ose school_public) pas publikimit automatik te materialeve scheduled.';

-- Regjistro versionin e migracionit ne club.schema_migrations
INSERT INTO club.schema_migrations (version)
VALUES ('005_scheduled_target_visibility')
ON CONFLICT (version) DO NOTHING;
