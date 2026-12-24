
create or replace function public.assign_companion_beast(p_beast_id text,p_hero_id text)
returns jsonb language plpgsql security definer
set search_path=public,private,pg_temp
as $function$
declare u uuid:=auth.uid(); c public.commanders%rowtype;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into c from public.commanders where user_id=u for update;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 if not exists(select 1 from private.beast_catalog where beast_id=p_beast_id) then raise exception 'الحيوان غير معروف'; end if;
 if p_hero_id is not null and coalesce((c.leaders->>p_hero_id)::int,0)<=0 then raise exception 'يجب تجنيد البطل قبل ربط الحيوان به'; end if;
 insert into private.player_beast_progress(user_id,beast_id,assigned_hero)
 values(u,p_beast_id,p_hero_id)
 on conflict(user_id,beast_id) do update set assigned_hero=excluded.assigned_hero,updated_at=now();
 return public.get_war_council_state();
end $function$;
revoke all on function public.assign_companion_beast(text,text) from public,anon;
grant execute on function public.assign_companion_beast(text,text) to authenticated;
