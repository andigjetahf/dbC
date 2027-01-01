-- =============================================================================
-- 002_schema_route.sql — Skema "route" (Pronësia: route_user, CT 143 routeC)
-- Përgjegjësi: Katalogu RBAC, rolet brenda klubeve, overrides & policy audit.
-- Lidhjet ndër-skema (user_id, club_id) janë UUID logjike (pa FK fizike).
-- =============================================================================

SET search_path TO route, public;

CREATE TABLE IF NOT EXISTS route.schema_migrations (
    version     VARCHAR(64) PRIMARY KEY,
    applied_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- -----------------------------------------------------------------------------
-- route.roles — Katalogu zyrtar i roleve
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS route.roles (
    id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    code         VARCHAR(64)  NOT NULL UNIQUE,
    scope        VARCHAR(16)  NOT NULL,
    description  TEXT         NOT NULL DEFAULT '',
    created_at   TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_route_roles_scope CHECK (scope IN ('global', 'club'))
);

COMMENT ON TABLE route.roles IS 'Rolet globale (Admin, Drejtoria, Mesues, Nxenes) dhe të klubit (Mesues, Koordinator_Klubi, Nxenes).';

-- -----------------------------------------------------------------------------
-- route.permissions — Lejet atomike të platformës
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS route.permissions (
    id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    code          VARCHAR(96)  NOT NULL UNIQUE,
    category      VARCHAR(48)  NOT NULL,
    description   TEXT         NOT NULL DEFAULT '',
    is_delegable  BOOLEAN      NOT NULL DEFAULT FALSE,
    created_at    TIMESTAMPTZ  NOT NULL DEFAULT NOW()
);

COMMENT ON TABLE route.permissions IS 'Katalogu i lejeve atomike; is_delegable tregon çfarë mund t''i delegohet Koordinator_Klubi.';

CREATE INDEX IF NOT EXISTS idx_route_permissions_category ON route.permissions (category);

-- -----------------------------------------------------------------------------
-- route.role_permissions — Matrica bazë rol -> leje
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS route.role_permissions (
    role_id        UUID NOT NULL REFERENCES route.roles (id) ON DELETE CASCADE,
    permission_id  UUID NOT NULL REFERENCES route.permissions (id) ON DELETE CASCADE,
    PRIMARY KEY (role_id, permission_id)
);

COMMENT ON TABLE route.role_permissions IS 'Lejet bazë të lidhura me secilin rol.';

-- -----------------------------------------------------------------------------
-- route.club_role_assignments — Rolet specifike brenda çdo klubi (SSOT RBAC)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS route.club_role_assignments (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id     UUID        NOT NULL, -- UUID logjik -> auth.users.id
    club_id     UUID        NOT NULL, -- UUID logjik -> club.clubs.id
    role_id     UUID        NOT NULL REFERENCES route.roles (id) ON DELETE RESTRICT,
    granted_by  UUID,                 -- UUID logjik -> auth.users.id
    expires_at  TIMESTAMPTZ,
    is_active   BOOLEAN     NOT NULL DEFAULT TRUE,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    revoked_at  TIMESTAMPTZ,
    CONSTRAINT chk_route_assign_revoke
        CHECK ((is_active = TRUE AND revoked_at IS NULL) OR (is_active = FALSE))
);

COMMENT ON TABLE route.club_role_assignments IS 'Burimi i vetëm i së vërtetës (SSOT) për rolet brenda klubeve (Mesues, Koordinator_Klubi, Nxenes).';

-- Vetëm 1 rol aktiv për përdorues brenda të njëjtit klub
CREATE UNIQUE INDEX IF NOT EXISTS uq_route_club_role_active
    ON route.club_role_assignments (user_id, club_id)
    WHERE is_active = TRUE AND revoked_at IS NULL;

CREATE INDEX IF NOT EXISTS idx_route_assign_club_active
    ON route.club_role_assignments (club_id, role_id)
    WHERE is_active = TRUE;
CREATE INDEX IF NOT EXISTS idx_route_assign_user_active
    ON route.club_role_assignments (user_id)
    WHERE is_active = TRUE;

-- -----------------------------------------------------------------------------
-- route.user_club_permission_overrides — Leje të deleguara (p.sh. Koordinator_Klubi)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS route.user_club_permission_overrides (
    id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    assignment_id  UUID        NOT NULL REFERENCES route.club_role_assignments (id) ON DELETE CASCADE,
    permission_id  UUID        NOT NULL REFERENCES route.permissions (id) ON DELETE CASCADE,
    effect         VARCHAR(8)  NOT NULL,
    granted_by     UUID        NOT NULL, -- UUID logjik -> auth.users.id
    created_at     TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_route_override_effect CHECK (effect IN ('allow', 'deny')),
    CONSTRAINT uq_route_override_pair UNIQUE (assignment_id, permission_id)
);

COMMENT ON TABLE route.user_club_permission_overrides IS 'Override allow/deny për delegimin e lejeve (p.sh. material.upload) te Koordinator_Klubi.';

-- -----------------------------------------------------------------------------
-- route.policy_audit_logs — Audit log i ndryshimeve të privilegjeve
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS route.policy_audit_logs (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    actor_id        UUID,
    target_user_id  UUID        NOT NULL,
    club_id         UUID,
    action          VARCHAR(64) NOT NULL,
    old_value       JSONB,
    new_value       JSONB,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

COMMENT ON TABLE route.policy_audit_logs IS 'Gjurmon çdo caktim/revokim roli dhe override lejeje në routeC.';

CREATE INDEX IF NOT EXISTS idx_route_audit_club ON route.policy_audit_logs (club_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_route_audit_target ON route.policy_audit_logs (target_user_id, created_at DESC);

INSERT INTO route.schema_migrations (version)
VALUES ('002_schema_route')
ON CONFLICT (version) DO NOTHING;
