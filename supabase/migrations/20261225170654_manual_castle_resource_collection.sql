create or replace function public.collect_castle_resource_production()
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid();c public.commanders%rowtype;elapsed integer;g bigint;w bigint;vwood bigint;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة';end if;
 select * into c from public.commanders where user_id=u for update;
 if not found then raise exception 'أنشئ مملكتك أولاً';end if;
 elapsed:=greatest(0,least(3600,floor(extract(epoch from(now()-c.last_tick)))::integer));
 g:=greatest(1,coalesce((c.buildings->>'mine')::int,1))*elapsed;
 w:=greatest(1,coalesce((c.buildings->>'farm')::int,1))*2*elapsed;
 vwood:=greatest(1,coalesce((c.buildings->>'sawmill')::int,1))*elapsed;
 update public.commanders set gold=gold+g,wheat=wheat+w,wood=wood+vwood,last_tick=now(),updated_at=now() where user_id=u returning * into c;
 return jsonb_build_object('elapsed_seconds',elapsed,'collected',jsonb_build_object('gold',g,'wheat',w,'wood',vwood),'gold',c.gold,'wheat',c.wheat,'wood',c.wood,'last_tick',c.last_tick);
end $$;
revoke all on function public.collect_castle_resource_production() from public,anon;
grant execute on function public.collect_castle_resource_production() to authenticated;
