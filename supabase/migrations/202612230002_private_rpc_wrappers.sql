-- Keep privileged implementation functions outside the exposed API schema.
-- Public PostgREST RPCs become SECURITY INVOKER wrappers; private functions check auth.uid().
create schema if not exists private;
revoke all on schema private from public,anon;
grant usage on schema private to authenticated;
alter function public.register_commander(text,text) set schema private;
alter function public.get_my_commander() set schema private;
alter function public.perform_game_action(text,text) set schema private;
alter function public.get_world_players() set schema private;
alter function public.get_leaderboard() set schema private;
alter function public.get_my_battle_reports() set schema private;
alter function public.attack_player(uuid) set schema private;
revoke all on function private.register_commander(text,text) from public,anon;
revoke all on function private.get_my_commander() from public,anon;
revoke all on function private.perform_game_action(text,text) from public,anon;
revoke all on function private.get_world_players() from public,anon;
revoke all on function private.get_leaderboard() from public,anon;
revoke all on function private.get_my_battle_reports() from public,anon;
revoke all on function private.attack_player(uuid) from public,anon;
grant execute on function private.register_commander(text,text) to authenticated;
grant execute on function private.get_my_commander() to authenticated;
grant execute on function private.perform_game_action(text,text) to authenticated;
grant execute on function private.get_world_players() to authenticated;
grant execute on function private.get_leaderboard() to authenticated;
grant execute on function private.get_my_battle_reports() to authenticated;
grant execute on function private.attack_player(uuid) to authenticated;
create or replace function public.register_commander(p_commander_name text,p_kingdom_name text)
returns public.commanders language sql security invoker set search_path=public,pg_temp as $$ select (private.register_commander(p_commander_name,p_kingdom_name)).* $$;
create or replace function public.get_my_commander()
returns public.commanders language sql security invoker set search_path=public,pg_temp as $$ select (private.get_my_commander()).* $$;
create or replace function public.perform_game_action(p_action text,p_target text default null)
returns public.commanders language sql security invoker set search_path=public,pg_temp as $$ select (private.perform_game_action(p_action,p_target)).* $$;
create or replace function public.get_world_players()
returns table(user_id uuid,commander_name text,kingdom_name text,level integer,stage integer,army_power integer,created_at timestamptz)
language sql security invoker set search_path=public,pg_temp as $$ select * from private.get_world_players() $$;
create or replace function public.get_leaderboard()
returns table(rank bigint,commander_name text,kingdom_name text,level integer,stage integer,army_power integer)
language sql security invoker set search_path=public,pg_temp as $$ select * from private.get_leaderboard() $$;
create or replace function public.get_my_battle_reports()
returns setof public.battle_reports language sql security invoker set search_path=public,pg_temp as $$ select * from private.get_my_battle_reports() $$;
create or replace function public.attack_player(p_target_user_id uuid)
returns jsonb language sql security invoker set search_path=public,pg_temp as $$ select private.attack_player(p_target_user_id) $$;
revoke all on function public.register_commander(text,text) from public,anon;
revoke all on function public.get_my_commander() from public,anon;
revoke all on function public.perform_game_action(text,text) from public,anon;
revoke all on function public.get_world_players() from public,anon;
revoke all on function public.get_leaderboard() from public,anon;
revoke all on function public.get_my_battle_reports() from public,anon;
revoke all on function public.attack_player(uuid) from public,anon;
grant execute on function public.register_commander(text,text) to authenticated;
grant execute on function public.get_my_commander() to authenticated;
grant execute on function public.perform_game_action(text,text) to authenticated;
grant execute on function public.get_world_players() to authenticated;
grant execute on function public.get_leaderboard() to authenticated;
grant execute on function public.get_my_battle_reports() to authenticated;
grant execute on function public.attack_player(uuid) to authenticated;