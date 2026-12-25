-- Public, read-only RPC entry points used by the world map and tribe UI.
GRANT EXECUTE ON FUNCTION public.get_world_map() TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_world_players() TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_leaderboard() TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_tribes_v2() TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_tribe_leaderboard() TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_world_boss() TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_strategic_forts() TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_tribe_crusade_raid() TO anon, authenticated, service_role;

-- SECURITY INVOKER wrappers call these SECURITY DEFINER functions internally.
-- Keep the private schema available only to signed-in/service roles; the
-- private functions validate auth.uid() before returning player-specific data.
GRANT USAGE ON SCHEMA private TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.get_world_map() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.get_strategic_forts() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.get_tribe_crusade_raid() TO authenticated, service_role;
