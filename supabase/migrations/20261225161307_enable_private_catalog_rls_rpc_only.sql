-- Defense-in-depth for private configuration and administrator tables.
-- These tables are read only by vetted SECURITY DEFINER RPCs; the browser must not access them directly.
ALTER TABLE private.game_admins ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.game_building_catalog ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.beast_catalog ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE private.game_admins FROM anon, authenticated;
REVOKE ALL ON TABLE private.game_building_catalog FROM anon, authenticated;
REVOKE ALL ON TABLE private.beast_catalog FROM anon, authenticated;

DROP POLICY IF EXISTS game_admins_no_direct_client_access ON private.game_admins;
CREATE POLICY game_admins_no_direct_client_access
  ON private.game_admins FOR ALL TO anon, authenticated
  USING (false) WITH CHECK (false);

DROP POLICY IF EXISTS game_building_catalog_rpc_only ON private.game_building_catalog;
CREATE POLICY game_building_catalog_rpc_only
  ON private.game_building_catalog FOR ALL TO anon, authenticated
  USING (false) WITH CHECK (false);

DROP POLICY IF EXISTS beast_catalog_rpc_only ON private.beast_catalog;
CREATE POLICY beast_catalog_rpc_only
  ON private.beast_catalog FOR ALL TO anon, authenticated
  USING (false) WITH CHECK (false);

COMMENT ON TABLE private.game_admins IS 'Private administrator allowlist. No direct client table access; use audited RPCs.';
COMMENT ON TABLE private.game_building_catalog IS 'Private static building definitions. Read through vetted RPCs only.';
COMMENT ON TABLE private.beast_catalog IS 'Private static companion definitions. Read through vetted RPCs only.';
