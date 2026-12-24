CREATE OR REPLACE FUNCTION public.recruit_hero(p_hero_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
declare u uuid:=auth.uid(); c public.commanders%rowtype;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 if p_hero_id not in (
  'muzaffar_al_din','asad_al_din','saif_al_din','imad_al_din','izz_al_din_isa',
  'sit_al_mulk','al_qadi_al_fadil','isma_din','muin_al_din','turanshah',
  'shah_shahin','usama_ibn_munqidh','kamal_al_din','taqi','farrokh_shah',
  'shihab_al_din','al_idrisi','qarq','lu_lu'
 ) then raise exception 'البطل غير متاح للتجنيد'; end if;
 select * into c from public.commanders where user_id=u for update;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 if coalesce((c.leaders->>p_hero_id)::int,0)>0 then raise exception 'هذا البطل ضمن جيشك بالفعل'; end if;
 if c.hero_medals<5 then raise exception 'تحتاج إلى 5 ميداليات لتجنيد البطل'; end if;
 update public.commanders set leaders=leaders||jsonb_build_object(p_hero_id,1),hero_medals=hero_medals-5 where user_id=u;
 insert into public.player_hero_progress(user_id,hero_id) values(u,p_hero_id) on conflict do nothing;
 return public.get_hero_roster();
end $function$

revoke all on function public.recruit_hero(text) from public,anon;
grant execute on function public.recruit_hero(text) to authenticated;
