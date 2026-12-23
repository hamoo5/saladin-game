-- Public RPC wrappers execute with the trusted function owner so they can call
-- private helpers whose direct execution is intentionally revoked.
alter function public.start_game_action_job(text,text) security definer;
alter function public.start_game_action_job(text,text) set search_path=public,private,pg_temp;
alter function public.get_game_action_job() security definer;
alter function public.get_game_action_job() set search_path=public,private,pg_temp;
alter function public.claim_game_action_job() security definer;
alter function public.claim_game_action_job() set search_path=public,private,pg_temp;
