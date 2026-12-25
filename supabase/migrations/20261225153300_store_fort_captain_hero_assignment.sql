create or replace function private.capture_fort_rally_captain_leader()
returns trigger language plpgsql security definer set search_path=''
as $$ begin update public.fort_rallies set captain_leader_id=new.leader_id where id=new.rally_id and captain_user_id=new.user_id and captain_leader_id is null;return new;end $$;
drop trigger if exists fort_rally_captain_leader_after_join on public.fort_rally_members;
create trigger fort_rally_captain_leader_after_join after insert on public.fort_rally_members for each row execute function private.capture_fort_rally_captain_leader();
revoke all on function private.capture_fort_rally_captain_leader() from public,anon,authenticated;
