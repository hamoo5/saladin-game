CREATE OR REPLACE FUNCTION private.active_leader_bonus(p_lineup jsonb, p_mode text)
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
 select (case when coalesce(p_lineup,'[]'::jsonb) ? 'saladin' then 10 else 0 end)
 +(case when coalesce(p_lineup,'[]'::jsonb) ? 'taqi' and p_mode<>'defense' then 8 else 0 end)
 +(case when coalesce(p_lineup,'[]'::jsonb) ? 'qarq' and p_mode<>'attack' then 10 else 0 end)
 +(case when coalesce(p_lineup,'[]'::jsonb) ? 'lu_lu' and p_mode<>'defense' then 6 else 0 end)
 +(case when coalesce(p_lineup,'[]'::jsonb) ? 'asad_al_din' then 12 else 0 end)
 +(case when coalesce(p_lineup,'[]'::jsonb) ? 'saif_al_din' and p_mode<>'defense' then 10 else 0 end)
 +(case when coalesce(p_lineup,'[]'::jsonb) ? 'imad_al_din' and p_mode<>'attack' then 12 else 0 end)
 +(case when coalesce(p_lineup,'[]'::jsonb) ? 'muin_al_din' then 7 else 0 end)
 +(case when coalesce(p_lineup,'[]'::jsonb) ? 'izz_al_din_isa' and p_mode<>'defense' then 9 else 0 end)
 +(case when coalesce(p_lineup,'[]'::jsonb) ? 'khalid_ibn_al_walid' and p_mode<>'defense' then 14 else 0 end)
 +(case when coalesce(p_lineup,'[]'::jsonb) ? 'saif_al_din_qutuz' and p_mode<>'attack' then 12 else 0 end)
 +(case when coalesce(p_lineup,'[]'::jsonb) ? 'al_zahir_baybars' and p_mode<>'defense' then 12 else 0 end)
 +(case when coalesce(p_lineup,'[]'::jsonb) ? 'nur_al_din_zengi' then 8 else 0 end);
$function$
;
CREATE OR REPLACE FUNCTION private.dispatch_world_march(p_type text, p_target_id uuid DEFAULT NULL::uuid, p_target_player_id uuid DEFAULT NULL::uuid, p_leader_id text DEFAULT NULL::text, p_units jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
declare
 u uuid:=auth.uid(); c public.commanders%rowtype; d public.commanders%rowtype;
 loc public.world_locations%rowtype; m public.world_marches%rowtype;
 inf integer; arc integer; cav integer; siege integer; troop integer; bonus integer:=0; capacity integer;
 dist numeric; travel integer; gather_secs integer:=0; tx integer; ty integer; target_label text; target_type text;
 now_at timestamptz:=now(); v_enemy_units jsonb; v_own_total numeric; v_enemy_total numeric; v_adv numeric; v_counter numeric;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 if p_type not in ('gather','attack','scout') then raise exception 'نوع المهمة غير معروف'; end if;
 perform private.advance_my_world_marches();
 select * into c from public.commanders where user_id=u for update;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 if p_leader_id is null or coalesce((c.leaders->>p_leader_id)::int,0)<=0 then raise exception 'اختر قائداً تمتلكه'; end if;
 inf:=greatest(0,coalesce((p_units->>'infantry')::int,0));
 arc:=greatest(0,coalesce((p_units->>'archers')::int,0));
 cav:=greatest(0,coalesce((p_units->>'cavalry')::int,0));
 siege:=greatest(0,coalesce((p_units->>'siege')::int,0));
 if inf+arc+cav+siege=0 then raise exception 'اختر جندياً واحداً على الأقل'; end if;
 if inf>coalesce((c.units->>'infantry')::int,0) or arc>coalesce((c.units->>'archers')::int,0)
 or cav>coalesce((c.units->>'cavalry')::int,0) or siege>coalesce((c.units->>'siege')::int,0)
 then raise exception 'عدد الجنود المختار أكبر من المتاح في القلعة'; end if;
 bonus:=private.active_leader_bonus(c.active_leaders,'attack')+private.hero_progress_bonus(u,c.active_leaders,'attack')
 +case when coalesce(c.active_leaders,'[]'::jsonb) ? p_leader_id then 0 else private.hero_progress_bonus(u,jsonb_build_array(p_leader_id),'attack') end
 +case p_leader_id when 'saladin' then 10 when 'taqi' then 12 when 'qarq' then 5 when 'lu_lu' then 8
 when 'asad_al_din' then 15 when 'saif_al_din' then 12 when 'imad_al_din' then 10
 when 'muin_al_din' then 7 when 'izz_al_din_isa' then 12 when 'khalid_ibn_al_walid' then 15
 when 'saif_al_din_qutuz' then 12 when 'al_zahir_baybars' then 14 when 'nur_al_din_zengi' then 9 else 0 end;
 capacity:=case p_leader_id when 'saladin' then 900 when 'taqi' then 900 when 'qarq' then 850 when 'lu_lu' then 850
 when 'asad_al_din' then 900 when 'saif_al_din' then 900 when 'imad_al_din' then 850
 when 'muin_al_din' then 800 when 'izz_al_din_isa' then 850 when 'khalid_ibn_al_walid' then 900
 when 'saif_al_din_qutuz' then 850 when 'al_zahir_baybars' then 900 when 'nur_al_din_zengi' then 850 else 500 end;
 if inf+arc+cav+siege>capacity then raise exception 'سعة الفيلق لهذا القائد هي % جندي فقط',capacity; end if;
 troop:=round((inf*12+arc*17+cav*32+siege*45)*(1+bonus/100.0))::int;
 if p_target_player_id is not null then
  if p_target_id is not null or p_target_player_id=u then raise exception 'هدف القلعة غير صالح'; end if;
  select * into d from public.commanders where user_id=p_target_player_id;
  if not found then raise exception 'القلعة المستهدفة غير موجودة'; end if;
  if d.peace_shield_until>now() and p_type<>'scout' then raise exception 'هذه القلعة محمية بدرع السلام'; end if;
  if p_type='gather' then raise exception 'لا يمكن جمع الموارد من قلعة لاعب'; end if;
  tx:=d.world_x;ty:=d.world_y;target_label:=d.kingdom_name;target_type:='player';
  if p_type='attack' and c.last_pvp_at is not null and c.last_pvp_at>now()-interval '5 minutes' then raise exception 'انتظر خمس دقائق قبل الهجوم التالي'; end if;
 else
  if p_target_id is null then raise exception 'اختر هدفاً على الخريطة'; end if;
  select * into loc from public.world_locations where id=p_target_id for update;
  if not found then raise exception 'الموقع لم يعد موجوداً'; end if;
  if loc.available_at>now() then raise exception 'هذا الموقع يجدد موارده حالياً'; end if;
  if loc.occupied_until>now() then raise exception 'هناك فيلق آخر في هذا الموقع حتى انتهاء مهمته'; end if;
  if p_type='gather' and loc.location_type='bandit' then raise exception 'هذا معسكر أعداء ويحتاج إلى هجوم'; end if;
  if p_type='attack' and loc.location_type<>'bandit' then raise exception 'اختر معسكر قطاع طرق للهجوم'; end if;
  tx:=loc.x;ty:=loc.y;target_label:=loc.name;target_type:=loc.location_type;gather_secs:=case when p_type='gather' then loc.gather_seconds else 0 end;
 end if;
 if p_target_player_id is not null then v_enemy_units:=coalesce(d.units,'{}'::jsonb);
 elsif p_type='attack' then v_enemy_units:=jsonb_build_object('infantry',greatest(1,coalesce(loc.level,1)*2),'archers',greatest(1,coalesce(loc.level,1)*2),'cavalry',greatest(1,coalesce(loc.level,1)*2),'siege',0);
 else v_enemy_units:='{}'::jsonb; end if;
 v_own_total:=inf+arc+cav+siege;
 v_enemy_total:=coalesce((v_enemy_units->>'infantry')::int,0)+coalesce((v_enemy_units->>'archers')::int,0)+coalesce((v_enemy_units->>'cavalry')::int,0)+coalesce((v_enemy_units->>'siege')::int,0);
 if v_own_total>0 and v_enemy_total>0 then
  v_adv:=(inf*coalesce((v_enemy_units->>'cavalry')::int,0)+cav*coalesce((v_enemy_units->>'archers')::int,0)+arc*coalesce((v_enemy_units->>'infantry')::int,0))/(v_own_total*v_enemy_total);
  v_counter:=(coalesce((v_enemy_units->>'infantry')::int,0)*cav+coalesce((v_enemy_units->>'cavalry')::int,0)*arc+coalesce((v_enemy_units->>'archers')::int,0)*inf)/(v_own_total*v_enemy_total);
  troop:=greatest(1,round(troop*(1+greatest(-0.18,least(0.18,(v_adv-v_counter)*0.36)))::numeric)::int);
 end if;
 dist:=sqrt(power((tx-c.world_x)::numeric,2)+power((ty-c.world_y)::numeric,2));
 travel:=greatest(12,least(180,round(dist/22)::int+12));
 if p_type='gather' and p_leader_id in ('taqi','saif_al_din') then travel:=greatest(12,ceil(travel*0.9)::int); end if;
 if p_type='gather' then update public.world_locations set occupied_by=u,occupied_until=now_at+make_interval(secs=>travel*2+gather_secs) where id=p_target_id;
 elsif p_target_id is not null then update public.world_locations set occupied_by=u,occupied_until=now_at+make_interval(secs=>travel*2) where id=p_target_id; end if;
 update public.commanders set units=jsonb_build_object(
  'infantry',coalesce((units->>'infantry')::int,0)-inf,
  'archers',coalesce((units->>'archers')::int,0)-arc,
  'cavalry',coalesce((units->>'cavalry')::int,0)-cav,
  'siege',coalesce((units->>'siege')::int,0)-siege),
  last_pvp_at=case when p_target_player_id is not null and p_type='attack' then now() else last_pvp_at end
 where user_id=u;
 insert into public.world_marches(owner_id,march_type,target_location_id,target_player_id,target_name,leader_id,units,troop_power,origin_x,origin_y,target_x,target_y,status,depart_at,arrives_at,gather_until,returns_at)
 values(u,p_type,p_target_id,p_target_player_id,target_label,p_leader_id,
  jsonb_build_object('infantry',inf,'archers',arc,'cavalry',cav,'siege',siege),troop,c.world_x,c.world_y,tx,ty,
  'marching',now_at,now_at+make_interval(secs=>travel),now_at+make_interval(secs=>travel+gather_secs),now_at+make_interval(secs=>travel*2+gather_secs))
 returning * into m;
 return jsonb_build_object('id',m.id,'target_name',target_label,'travel_seconds',travel,'gather_seconds',gather_secs,
  'arrives_at',m.arrives_at,'returns_at',m.returns_at,'troop_power',troop,'target_type',target_type);
end $function$
;
CREATE OR REPLACE FUNCTION public.quick_sweep_campaign_stage(p_stage_no integer, p_runs integer DEFAULT 1)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
declare u uuid:=auth.uid(); c public.commanders%rowtype; p private.campaign_player_progress%rowtype; d private.campaign_stage_definitions%rowtype;
 stars integer; runs integer; gold_gain integer; wheat_gain integer; wood_gain integer; books_gain integer; iron_gain integer; leather_gain integer; rewards jsonb;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة';end if;
 runs:=greatest(1,least(10,coalesce(p_runs,1)));
 select * into c from public.commanders where user_id=u for update;if not found then raise exception 'أنشئ مملكتك أولاً';end if;
 if exists(select 1 from private.campaign_battle_sessions where user_id=u) then raise exception 'أنه المعركة النشطة أولاً';end if;
 insert into private.campaign_player_progress(user_id) values(u) on conflict do nothing;
 select * into p from private.campaign_player_progress where user_id=u for update;
 select * into d from private.campaign_stage_definitions where stage_no=p_stage_no;if not found then raise exception 'المرحلة غير موجودة';end if;
 stars:=coalesce((p.best_stars->>p_stage_no::text)::int,0);
 if p_stage_no>=p.unlocked_stage or stars<1 then raise exception 'المسح السريع متاح للمراحل التي حققت فيها انتصاراً سابقاً فقط';end if;
 gold_gain:=floor((25+p_stage_no*8)*0.5)*runs;wheat_gain:=floor((20+p_stage_no*6)*0.5)*runs;
 wood_gain:=floor((15+p_stage_no*5)*0.5)*runs;books_gain:=greatest(1,ceil((1+((p_stage_no-1)%4))*0.5))*runs;
 iron_gain:=(1+(p_stage_no%3))*runs;leather_gain:=(1+(p_stage_no%2))*runs;
 rewards:=jsonb_build_object('gold',gold_gain,'wheat',wheat_gain,'wood',wood_gain,'hero_xp_books',books_gain,'forge_materials',jsonb_build_object('iron',iron_gain,'leather',leather_gain),'runs',runs,'quick_sweep',true);
 update public.commanders set gold=gold+gold_gain,wheat=wheat+wheat_gain,wood=wood+wood_gain,hero_xp_books=coalesce(hero_xp_books,0)+books_gain,
 forge_materials=jsonb_build_object('iron',coalesce((forge_materials->>'iron')::int,0)+iron_gain,'leather',coalesce((forge_materials->>'leather')::int,0)+leather_gain,'wood',coalesce((forge_materials->>'wood')::int,0))
 where user_id=u;
 insert into private.campaign_stage_results(user_id,stage_no,result,stars,army_power,elapsed_seconds,estimated_losses,rewards,skill_effects)
 values(u,p_stage_no,'victory',stars,0,0,0,rewards,jsonb_build_object('quick_sweep',true));
 return jsonb_build_object('stage_no',p_stage_no,'runs',runs,'stars',stars,'rewards',rewards);
end $function$
;
revoke all on function public.quick_sweep_campaign_stage(integer,integer) from public,anon;
grant execute on function public.quick_sweep_campaign_stage(integer,integer) to authenticated;
