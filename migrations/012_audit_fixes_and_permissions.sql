-- =============================================================================
-- 012_audit_fixes_and_permissions.sql — Perditesimi #40 (Hapi 40A)
-- 1) Regjistron lejen 'equipment.reservation_return' (is_delegable = FALSE)
--    dhe ia mapon Admin, Mesues_Primar dhe Mesues_Mentor (perjashtim nga Archived Guard).
-- 2) Plotëson mapimin e 'catalog.publish' dhe 'catalog.propose' edhe per rolet e
--    klubit Mesues_Primar dhe Mesues_Mentor.
-- 3) Zgjeron indeksin e pjesshem idx_club_po_pending_dept te club.purchase_orders
--    duke perfshire edhe statusin 'ordered' perputhur me GET /pending-review.
-- Parim: 100% idempotent. Ekzekutohet si postgres superuser ne nje transaksion.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Skema "route": leja equipment.reservation_return & mapimet e Katalogut
-- -----------------------------------------------------------------------------
INSERT INTO route.permissions (code, category, description, is_delegable)
VALUES
    (
        'equipment.reservation_return',
        'equipment',
        'Regjistrim i kthimit të pajisjes së marrë në përdorim (checked_out -> returned), edhe në klub të arkivuar.',
        FALSE
    )
ON CONFLICT (code) DO NOTHING;

WITH mapping (role_code, perm_code) AS (
    VALUES
        -- Kthimi i pajisjeve (lejohet edhe ne klub te arkivuar per te treja rolet)
        ('Admin',         'equipment.reservation_return'),
        ('Mesues_Primar', 'equipment.reservation_return'),
        ('Mesues_Mentor', 'equipment.reservation_return'),
        -- Katalogu Publik: sigurimi i lejeve edhe kur vleresohet ne kontekst klubi
        ('Mesues_Primar', 'catalog.publish'),
        ('Mesues_Primar', 'catalog.propose'),
        ('Mesues_Mentor', 'catalog.publish'),
        ('Mesues_Mentor', 'catalog.propose')
)
INSERT INTO route.role_permissions (role_id, permission_id)
SELECT r.id, p.id
FROM mapping m
JOIN route.roles r ON r.code = m.role_code
JOIN route.permissions p ON p.code = m.perm_code
ON CONFLICT (role_id, permission_id) DO NOTHING;

INSERT INTO route.schema_migrations (version)
VALUES ('012_audit_fixes_and_permissions')
ON CONFLICT (version) DO NOTHING;

-- -----------------------------------------------------------------------------
-- 2. Skema "club": indeksi i plote per Flete-Porosite ne pritje / ne furnizim
-- -----------------------------------------------------------------------------
DROP INDEX IF EXISTS club.idx_club_po_pending_dept;

CREATE INDEX idx_club_po_pending_dept
    ON club.purchase_orders (updated_at DESC)
    WHERE status IN ('teacher_verified', 'approved', 'ordered');

INSERT INTO club.schema_migrations (version)
VALUES ('012_audit_fixes_and_permissions')
ON CONFLICT (version) DO NOTHING;

COMMIT;
