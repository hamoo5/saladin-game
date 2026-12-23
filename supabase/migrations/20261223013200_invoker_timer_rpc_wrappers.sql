-- Keep exposed RPC wrappers SECURITY INVOKER; only private helpers are privileged.
alter function public.start_game_action_job(text,text) security invoker;
alter function public.get_game_action_job() security invoker;
alter function public.claim_game_action_job() security invoker;
grant execute on function private.start_game_action_job(text,text) to authenticated;
grant execute on function private.get_game_action_job() to authenticated;
grant execute on function private.claim_game_action_job() to authenticated;
revoke all on function private.start_game_action_job(text,text) from public,anon;
revoke all on function private.get_game_action_job() from public,anon;
revoke all on function private.claim_game_action_job() from public,anon;
