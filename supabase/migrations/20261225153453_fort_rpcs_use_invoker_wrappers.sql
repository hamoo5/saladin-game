create or replace function public.get_strategic_forts()
returns jsonb language sql security invoker set search_path=''
as $$ select private.get_strategic_forts(); $$;
create or replace function public.create_fort_rally(p_fort_id text,p_captain_id text,p_units jsonb)
returns jsonb language sql security invoker set search_path=''
as $$ select private.create_fort_rally(p_fort_id,p_captain_id,p_units); $$;
create or replace function public.join_fort_rally(p_rally_id uuid,p_captain_id text,p_units jsonb)
returns jsonb language sql security invoker set search_path=''
as $$ select private.join_fort_rally(p_rally_id,p_captain_id,p_units); $$;
grant execute on function private.get_strategic_forts() to authenticated;
grant execute on function private.create_fort_rally(text,text,jsonb) to authenticated;
grant execute on function private.join_fort_rally(uuid,text,jsonb) to authenticated;
revoke all on function public.get_strategic_forts() from public,anon;
revoke all on function public.create_fort_rally(text,text,jsonb) from public,anon;
revoke all on function public.join_fort_rally(uuid,text,jsonb) from public,anon;
grant execute on function public.get_strategic_forts() to authenticated;
grant execute on function public.create_fort_rally(text,text,jsonb) to authenticated;
grant execute on function public.join_fort_rally(uuid,text,jsonb) to authenticated;
