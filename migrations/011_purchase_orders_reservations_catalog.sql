-- =============================================================================
-- 011_purchase_orders_reservations_catalog.sql — Blloku 2 / Hapi B1
-- 1) Flete-Porosite (Baza Materiale per Blerje, te ndara nga didaktika)
-- 2) Rezervimi me Orar i Pajisjeve (lidhur me club.club_equipment)
-- 3) Katalogu Publik i Projekteve & Mekanizmi "Match" (Legendary / Viti 4)
-- Parim: 100% idempotent. Ekzekutohet si postgres superuser ne nje transaksion.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Skema "route": lejet atomike te reja per Bllokun 2 (is_delegable = FALSE)
-- -----------------------------------------------------------------------------
INSERT INTO route.permissions (code, category, description, is_delegable)
VALUES
    ('purchase_order.create',           'purchase_order', 'Krijim, editim dhe dorëzim i draft Fletë-Porosive për blerje.',                     FALSE),
    ('purchase_order.verify',           'purchase_order', 'Verifikim teknik i Fletë-Porosisë nga Mësuesi Primar para miratimit të buxhetit.',  FALSE),
    ('purchase_order.dept_approve',     'purchase_order', 'Miratim, kthim ose refuzim i Fletë-Porosisë nga Shefi i Departamentit.',            FALSE),
    ('purchase_order.order',            'purchase_order', 'Shënim i Fletë-Porosisë së aprovuar si e porositur (ordered).',                     FALSE),
    ('purchase_order.confirm_delivery', 'purchase_order', 'Konfirmim i mbërritjes së mallit në laborator (delivered).',                        FALSE),
    ('equipment.reserve',               'equipment',      'Kërkesë për rezervim me orar e pajisjeve të klubit.',                               FALSE),
    ('equipment.reservation_review',    'equipment',      'Miratim, refuzim, dorëzim (checkout) dhe pranim (return) i rezervimeve.',           FALSE),
    ('catalog.publish',                 'catalog',        'Publikim dhe menaxhim i temave në Katalogun Publik të Projekteve.',                 FALSE),
    ('catalog.propose',                 'catalog',        'Propozim i një teme të re për Katalogun Publik të Projekteve.',                     FALSE),
    ('catalog.match_apply',             'catalog',        'Aplikim (Match) për një temë të Katalogut Publik me mentorë.',                      FALSE),
    ('catalog.match_approve',           'catalog',        'Miratim ose refuzim departamental i aplikimeve Match për projekte Legendary.',      FALSE)
ON CONFLICT (code) DO NOTHING;

WITH mapping (role_code, perm_code) AS (
    VALUES
        -- Admin merr te gjitha lejet e reja
        ('Admin', 'purchase_order.create'),
        ('Admin', 'purchase_order.verify'),
        ('Admin', 'purchase_order.dept_approve'),
        ('Admin', 'purchase_order.order'),
        ('Admin', 'purchase_order.confirm_delivery'),
        ('Admin', 'equipment.reserve'),
        ('Admin', 'equipment.reservation_review'),
        ('Admin', 'catalog.publish'),
        ('Admin', 'catalog.propose'),
        ('Admin', 'catalog.match_apply'),
        ('Admin', 'catalog.match_approve'),
        -- Shef_Departamenti: miratim buxheti, porositje, konfirmim dorezimi, katalog publik & Match
        ('Shef_Departamenti', 'purchase_order.dept_approve'),
        ('Shef_Departamenti', 'purchase_order.order'),
        ('Shef_Departamenti', 'purchase_order.confirm_delivery'),
        ('Shef_Departamenti', 'catalog.publish'),
        ('Shef_Departamenti', 'catalog.propose'),
        ('Shef_Departamenti', 'catalog.match_approve'),
        -- Mesues (kontekst global pa club_id, p.sh. faqja /catalog)
        ('Mesues', 'catalog.publish'),
        ('Mesues', 'catalog.propose'),
        -- Mesues_Primar (brenda klubit): verifikim teknik PO, konfirmim delivered, rezervim & shqyrtim pajisjesh
        ('Mesues_Primar', 'purchase_order.create'),
        ('Mesues_Primar', 'purchase_order.verify'),
        ('Mesues_Primar', 'purchase_order.confirm_delivery'),
        ('Mesues_Primar', 'equipment.reserve'),
        ('Mesues_Primar', 'equipment.reservation_review'),
        -- Mesues_Mentor (brenda klubit): draft PO, rezervim & shqyrtim/checkout/return pajisjesh
        ('Mesues_Mentor', 'purchase_order.create'),
        ('Mesues_Mentor', 'equipment.reserve'),
        ('Mesues_Mentor', 'equipment.reservation_review'),
        -- Leader_Projekti & Koordinator_Klubi & Nxenes (kontrollet e nivelit hard/legendary zbatohen ne clubC)
        ('Leader_Projekti', 'purchase_order.create'),
        ('Leader_Projekti', 'equipment.reserve'),
        ('Leader_Projekti', 'catalog.propose'),
        ('Leader_Projekti', 'catalog.match_apply'),
        ('Koordinator_Klubi', 'purchase_order.create'),
        ('Koordinator_Klubi', 'equipment.reserve'),
        ('Koordinator_Klubi', 'catalog.propose'),
        ('Koordinator_Klubi', 'catalog.match_apply'),
        ('Nxenes', 'purchase_order.create'),
        ('Nxenes', 'equipment.reserve'),
        ('Nxenes', 'catalog.propose'),
        ('Nxenes', 'catalog.match_apply')
)
INSERT INTO route.role_permissions (role_id, permission_id)
SELECT r.id, p.id
FROM mapping m
JOIN route.roles r ON r.code = m.role_code
JOIN route.permissions p ON p.code = m.perm_code
ON CONFLICT (role_id, permission_id) DO NOTHING;

INSERT INTO route.schema_migrations (version)
VALUES ('011_purchase_orders_reservations_catalog')
ON CONFLICT (version) DO NOTHING;

-- -----------------------------------------------------------------------------
-- 2. Skema "club": Flete-Porosite (Baza Materiale per Blerje)
-- -----------------------------------------------------------------------------
CREATE SEQUENCE IF NOT EXISTS club.purchase_order_code_seq START 1;

CREATE TABLE IF NOT EXISTS club.purchase_orders (
    id                      UUID           PRIMARY KEY DEFAULT gen_random_uuid(),
    order_code              VARCHAR(32)    NOT NULL UNIQUE,
    club_id                 UUID           NOT NULL REFERENCES club.clubs (id) ON DELETE CASCADE,
    project_id              UUID           REFERENCES club.projects (id) ON DELETE SET NULL,
    academic_year_id        UUID           NOT NULL REFERENCES club.academic_years (id) ON DELETE RESTRICT,
    title                   VARCHAR(255)   NOT NULL,
    justification           TEXT           NOT NULL DEFAULT '',
    currency                VARCHAR(8)     NOT NULL DEFAULT 'ALL',
    estimated_total         NUMERIC(12,2)  NOT NULL DEFAULT 0,
    needed_by_date          DATE,
    status                  VARCHAR(24)    NOT NULL DEFAULT 'draft',
    submitted_by            UUID,
    submitted_at            TIMESTAMPTZ,
    teacher_verified_by     UUID,
    teacher_verified_at     TIMESTAMPTZ,
    teacher_verify_note     TEXT           NOT NULL DEFAULT '',
    dept_reviewed_by        UUID,
    dept_reviewed_at        TIMESTAMPTZ,
    dept_review_note        TEXT           NOT NULL DEFAULT '',
    ordered_by              UUID,
    ordered_at              TIMESTAMPTZ,
    delivered_by            UUID,
    delivered_at            TIMESTAMPTZ,
    procurement_reference   VARCHAR(128)   NOT NULL DEFAULT '',
    procurement_note        TEXT           NOT NULL DEFAULT '',
    created_by              UUID           NOT NULL,
    updated_by              UUID           NOT NULL,
    created_at              TIMESTAMPTZ    NOT NULL DEFAULT NOW(),
    updated_at              TIMESTAMPTZ    NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_club_po_currency CHECK (currency IN ('ALL', 'EUR', 'USD')),
    CONSTRAINT chk_club_po_estimated_total CHECK (estimated_total >= 0),
    CONSTRAINT chk_club_po_status CHECK (status IN (
        'draft', 'submitted', 'teacher_verified', 'returned',
        'approved', 'rejected', 'ordered', 'delivered', 'cancelled'
    ))
);

COMMENT ON TABLE club.purchase_orders IS 'Flete-Porosite per blerje materialesh/komponentesh (te ndara nga materialet didaktike dhe inventari i pajisjeve).';

CREATE INDEX IF NOT EXISTS idx_club_po_club_status
    ON club.purchase_orders (club_id, status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_club_po_project
    ON club.purchase_orders (project_id)
    WHERE project_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_club_po_pending_dept
    ON club.purchase_orders (updated_at DESC)
    WHERE status IN ('teacher_verified', 'approved');

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_club_purchase_orders_updated_at') THEN
        CREATE TRIGGER trg_club_purchase_orders_updated_at
            BEFORE UPDATE ON club.purchase_orders
            FOR EACH ROW EXECUTE FUNCTION club.set_updated_at();
    END IF;
END $$;

CREATE TABLE IF NOT EXISTS club.purchase_order_items (
    id                    UUID           PRIMARY KEY DEFAULT gen_random_uuid(),
    purchase_order_id     UUID           NOT NULL REFERENCES club.purchase_orders (id) ON DELETE CASCADE,
    item_name             VARCHAR(200)   NOT NULL,
    technical_spec        TEXT           NOT NULL DEFAULT '',
    quantity              NUMERIC(10,2)  NOT NULL,
    unit                  VARCHAR(32)    NOT NULL DEFAULT 'copë',
    estimated_unit_price  NUMERIC(12,2)  NOT NULL DEFAULT 0,
    line_total            NUMERIC(12,2)  GENERATED ALWAYS AS (ROUND(quantity * estimated_unit_price, 2)) STORED,
    source_url            TEXT,
    supplier_name         VARCHAR(160)   NOT NULL DEFAULT '',
    sort_order            INTEGER        NOT NULL DEFAULT 0,
    created_at            TIMESTAMPTZ    NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_club_po_item_qty CHECK (quantity > 0),
    CONSTRAINT chk_club_po_item_price CHECK (estimated_unit_price >= 0),
    CONSTRAINT chk_club_po_item_sort CHECK (sort_order >= 0),
    CONSTRAINT chk_club_po_item_url CHECK (source_url IS NULL OR source_url ~* '^https?://')
);

CREATE INDEX IF NOT EXISTS idx_club_po_items_order
    ON club.purchase_order_items (purchase_order_id, sort_order ASC, created_at ASC);

-- Zgjero club.stored_files per shtojcat e Flete-Porosive (fatura/preventive ne bucket-in club-materials)
ALTER TABLE club.stored_files
    DROP CONSTRAINT IF EXISTS chk_club_file_owner_type;
ALTER TABLE club.stored_files
    ADD CONSTRAINT chk_club_file_owner_type
    CHECK (owner_type IN ('material', 'submission', 'school_material', 'club_report', 'purchase_order'));

ALTER TABLE club.stored_files
    DROP CONSTRAINT IF EXISTS chk_club_file_club_scope;
ALTER TABLE club.stored_files
    ADD CONSTRAINT chk_club_file_club_scope
    CHECK (
        (owner_type = 'school_material' AND club_id IS NULL)
        OR (owner_type IN ('material', 'submission', 'club_report', 'purchase_order') AND club_id IS NOT NULL)
    );

-- -----------------------------------------------------------------------------
-- 3. Skema "club": Rezervimi me Orar i Pajisjeve te Klubit
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS club.equipment_reservations (
    id                 UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
    equipment_id       UUID         NOT NULL REFERENCES club.club_equipment (id) ON DELETE RESTRICT,
    club_id            UUID         NOT NULL REFERENCES club.clubs (id) ON DELETE CASCADE,
    project_id         UUID         REFERENCES club.projects (id) ON DELETE SET NULL,
    requested_by       UUID         NOT NULL,
    quantity_reserved  INTEGER      NOT NULL DEFAULT 1,
    starts_at          TIMESTAMPTZ  NOT NULL,
    ends_at            TIMESTAMPTZ  NOT NULL,
    purpose            TEXT         NOT NULL DEFAULT '',
    status             VARCHAR(16)  NOT NULL DEFAULT 'pending',
    reviewed_by        UUID,
    reviewed_at        TIMESTAMPTZ,
    review_note        TEXT         NOT NULL DEFAULT '',
    checked_out_by     UUID,
    checked_out_at     TIMESTAMPTZ,
    returned_by        UUID,
    returned_at        TIMESTAMPTZ,
    return_condition   VARCHAR(24),
    return_note        TEXT         NOT NULL DEFAULT '',
    created_at         TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    updated_at         TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_club_eq_res_qty CHECK (quantity_reserved >= 1),
    CONSTRAINT chk_club_eq_res_window CHECK (ends_at > starts_at),
    CONSTRAINT chk_club_eq_res_max_duration CHECK ((ends_at - starts_at) <= INTERVAL '14 days'),
    CONSTRAINT chk_club_eq_res_status CHECK (status IN (
        'pending', 'confirmed', 'rejected', 'cancelled', 'checked_out', 'returned'
    )),
    CONSTRAINT chk_club_eq_res_return_cond CHECK (
        return_condition IS NULL
        OR return_condition IN ('functional', 'needs_maintenance', 'out_of_service')
    )
);

COMMENT ON TABLE club.equipment_reservations IS 'Rezervimet me orar te pajisjeve (anti-double-booking sweep-line me FOR UPDATE mbi club.club_equipment).';

CREATE INDEX IF NOT EXISTS idx_club_eq_res_active_window
    ON club.equipment_reservations (equipment_id, starts_at, ends_at)
    WHERE status IN ('pending', 'confirmed', 'checked_out');
CREATE INDEX IF NOT EXISTS idx_club_eq_res_club_status
    ON club.equipment_reservations (club_id, status, starts_at DESC);
CREATE INDEX IF NOT EXISTS idx_club_eq_res_project
    ON club.equipment_reservations (project_id)
    WHERE project_id IS NOT NULL;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_club_equipment_reservations_updated_at') THEN
        CREATE TRIGGER trg_club_equipment_reservations_updated_at
            BEFORE UPDATE ON club.equipment_reservations
            FOR EACH ROW EXECUTE FUNCTION club.set_updated_at();
    END IF;
END $$;

-- -----------------------------------------------------------------------------
-- 4. Skema "club": Katalogu Publik i Projekteve & Mekanizmi "Match" (Legendary)
-- -----------------------------------------------------------------------------
CREATE SEQUENCE IF NOT EXISTS club.catalog_topic_code_seq START 1;

CREATE TABLE IF NOT EXISTS club.project_catalog_topics (
    id                         UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
    code                       VARCHAR(32)   NOT NULL UNIQUE,
    title                      VARCHAR(255)  NOT NULL,
    summary                    TEXT          NOT NULL DEFAULT '',
    description                TEXT          NOT NULL DEFAULT '',
    domain_category            VARCHAR(64)   NOT NULL DEFAULT 'Të tjera',
    suggested_club_lineage_id  UUID,
    target_tier                VARCHAR(16)   NOT NULL DEFAULT 'legendary',
    required_skills            TEXT[]        NOT NULL DEFAULT '{}'::text[],
    max_team_size              INTEGER       NOT NULL DEFAULT 4,
    max_parallel_teams         INTEGER       NOT NULL DEFAULT 1,
    proposed_by                UUID          NOT NULL,
    proposer_type              VARCHAR(16)   NOT NULL DEFAULT 'staff',
    status                     VARCHAR(24)   NOT NULL DEFAULT 'draft',
    reviewed_by                UUID,
    reviewed_at                TIMESTAMPTZ,
    review_note                TEXT          NOT NULL DEFAULT '',
    academic_year_id           UUID          REFERENCES club.academic_years (id) ON DELETE SET NULL,
    created_at                 TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
    updated_at                 TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_club_cat_topic_tier CHECK (target_tier IN ('hard', 'legendary')),
    CONSTRAINT chk_club_cat_topic_team CHECK (max_team_size >= 1 AND max_team_size <= 6),
    CONSTRAINT chk_club_cat_topic_parallel CHECK (max_parallel_teams >= 1),
    CONSTRAINT chk_club_cat_topic_proposer CHECK (proposer_type IN ('staff', 'student')),
    CONSTRAINT chk_club_cat_topic_status CHECK (status IN (
        'draft', 'pending_approval', 'published', 'rejected', 'archived'
    ))
);

COMMENT ON TABLE club.project_catalog_topics IS 'Banka e Strukturuar e Temave Publike te Shkolles (zgjeron catalog_reference_text).';

CREATE INDEX IF NOT EXISTS idx_club_cat_topics_status
    ON club.project_catalog_topics (status, target_tier, created_at DESC);

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_club_project_catalog_topics_updated_at') THEN
        CREATE TRIGGER trg_club_project_catalog_topics_updated_at
            BEFORE UPDATE ON club.project_catalog_topics
            FOR EACH ROW EXECUTE FUNCTION club.set_updated_at();
    END IF;
END $$;

CREATE TABLE IF NOT EXISTS club.project_catalog_matches (
    id                    UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
    topic_id              UUID         NOT NULL REFERENCES club.project_catalog_topics (id) ON DELETE RESTRICT,
    club_id               UUID         NOT NULL REFERENCES club.clubs (id) ON DELETE RESTRICT,
    lead_student_id       UUID         NOT NULL,
    proposed_member_ids   UUID[]       NOT NULL DEFAULT '{}'::uuid[],
    proposed_mentor_ids   UUID[]       NOT NULL,
    motivation_text       TEXT         NOT NULL,
    implementation_plan   TEXT         NOT NULL DEFAULT '',
    status                VARCHAR(24)  NOT NULL DEFAULT 'pending_mentor',
    mentor_confirmed_by   UUID,
    mentor_confirmed_at   TIMESTAMPTZ,
    mentor_review_note    TEXT         NOT NULL DEFAULT '',
    dept_reviewed_by      UUID,
    dept_reviewed_at      TIMESTAMPTZ,
    dept_review_note      TEXT         NOT NULL DEFAULT '',
    created_project_id    UUID         REFERENCES club.projects (id) ON DELETE SET NULL,
    created_at            TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    updated_at            TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_club_cat_match_mentors CHECK (array_length(proposed_mentor_ids, 1) >= 1),
    CONSTRAINT chk_club_cat_match_status CHECK (status IN (
        'pending_mentor', 'pending_dept', 'approved', 'rejected', 'cancelled'
    ))
);

COMMENT ON TABLE club.project_catalog_matches IS 'Aplikimet Match (pending_mentor -> pending_dept -> approved) qe krijojne projektin Legendary ne club.projects.';

-- Parandalo aplikimin e dyfishte aktiv nga i njejti nxenes per te njejten teme
CREATE UNIQUE INDEX IF NOT EXISTS uq_club_cat_match_active_lead
    ON club.project_catalog_matches (topic_id, lead_student_id)
    WHERE status IN ('pending_mentor', 'pending_dept');

CREATE INDEX IF NOT EXISTS idx_club_cat_match_topic_status
    ON club.project_catalog_matches (topic_id, status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_club_cat_match_club_status
    ON club.project_catalog_matches (club_id, status, created_at DESC);

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_club_project_catalog_matches_updated_at') THEN
        CREATE TRIGGER trg_club_project_catalog_matches_updated_at
            BEFORE UPDATE ON club.project_catalog_matches
            FOR EACH ROW EXECUTE FUNCTION club.set_updated_at();
    END IF;
END $$;

-- Lidh club.projects me temen e strukturuar te katalogut (ruan catalog_reference_text per kompatibilitet)
ALTER TABLE club.projects
    ADD COLUMN IF NOT EXISTS catalog_topic_id UUID REFERENCES club.project_catalog_topics (id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_club_projects_catalog_topic
    ON club.projects (catalog_topic_id)
    WHERE catalog_topic_id IS NOT NULL;

-- Zgjero level_promotion_logs per promovimin e kontrolluar Hard -> Legendary gjate aprovimit te Match-it
ALTER TABLE club.level_promotion_logs
    DROP CONSTRAINT IF EXISTS chk_club_level_log_mode;
ALTER TABLE club.level_promotion_logs
    ADD CONSTRAINT chk_club_level_log_mode
    CHECK (promotion_mode IN (
        'auto_easy_to_medium', 'request_approved', 'manual_teacher', 'admin_override', 'catalog_match_approved'
    ));

-- Siguro pronesine e tabelave/sekuencave te reja te club_user dhe qasjen read-only per backup_reader
DO $$
DECLARE
    tbl TEXT;
    seq TEXT;
BEGIN
    FOREACH tbl IN ARRAY ARRAY[
        'club.purchase_orders',
        'club.purchase_order_items',
        'club.equipment_reservations',
        'club.project_catalog_topics',
        'club.project_catalog_matches'
    ]
    LOOP
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'club_user') THEN
            EXECUTE format('ALTER TABLE %s OWNER TO club_user', tbl);
        END IF;
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'backup_reader') THEN
            EXECUTE format('GRANT SELECT ON TABLE %s TO backup_reader', tbl);
        END IF;
    END LOOP;

    FOREACH seq IN ARRAY ARRAY[
        'club.purchase_order_code_seq',
        'club.catalog_topic_code_seq'
    ]
    LOOP
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'club_user') THEN
            EXECUTE format('ALTER SEQUENCE %s OWNER TO club_user', seq);
        END IF;
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'backup_reader') THEN
            EXECUTE format('GRANT USAGE, SELECT ON SEQUENCE %s TO backup_reader', seq);
        END IF;
    END LOOP;
END $$;

INSERT INTO club.schema_migrations (version)
VALUES ('011_purchase_orders_reservations_catalog')
ON CONFLICT (version) DO NOTHING;

-- -----------------------------------------------------------------------------
-- 5. Skema "core": kategorite e reja ne core.notifications
-- -----------------------------------------------------------------------------
ALTER TABLE core.notifications
    DROP CONSTRAINT IF EXISTS chk_core_notif_category;
ALTER TABLE core.notifications
    ADD CONSTRAINT chk_core_notif_category
    CHECK (category IN (
        'enrollment', 'submission', 'evaluation', 'material', 'system',
        'club_approval', 'club_report', 'level_progression',
        'purchase_order', 'equipment_reservation', 'catalog_match'
    ));

INSERT INTO core.schema_migrations (version)
VALUES ('011_purchase_orders_reservations_catalog')
ON CONFLICT (version) DO NOTHING;

COMMIT;
