-- =============================================================================
-- 003_seed_club.sql — Viti i parë shkollor aktiv: 2026-2027
-- =============================================================================

SET search_path TO club, public;

INSERT INTO club.academic_years (code, starts_on, ends_on, status)
VALUES ('2026-2027', DATE '2026-09-01', DATE '2027-06-30', 'active')
ON CONFLICT (code) DO NOTHING;
