create or replace function private.dispatch_world_march(p_type text,p_target_id uuid default null,p_target_player_id uuid default null,p_leader_id text default null,p_units jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer
set search_path=public,private,pg_temp as $$
declare
 u uuid:=auth.uid(); c public.commanders%rowtype; d public.commanders%rowtype;
 loc public.world_locations%rowtype; m public.world_marches%rowtype;
 inf integer; arc integer; cav integer; troop integer; bonus integer:=0; capacity integer;
 dist numeric; travel integer; gather_secs integer:=0; tx integer; ty integer; target_label text; target_type text; now_at timestamptz:=now();
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 if p_type not in ('gather','attack','scout') then raise exception 'نوع المهمة غير معروف'; end if;
 perform private.advance_my_world_marches();
 select * into c from public.commanders where user_id=u for update;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 if p_leader_id is null or coalesce((c.leaders->>p_leader_id)::int,0)<=0 then raise exception 'اختر قائداً تمتلكه'; end if;
 inf:=greatest(0,coalesce((p_units->>'infantry')::int,0)); arc:=greatest(0,coalesce((p_units->>'archers')::int,0)); cav:=greatest(0,coalesce((p_units->>'cavalry')::int,0));
 if inf+arc+cav=0 then raise exception 'اختر جندياً واحداً على الأقل'; end if;
 if inf>coalesce((c.units->>'infantry')::int,0) or arc>coalesce((c.units->>'archers')::int,0) or cav>coalesce((c.units->>'cavalry')::int,0) then raise exception 'عدد الجنود المختار أكبر من المتاح في القلعة'; end if;
 bonus:=private.active_leader_bonus(c.active_leaders,'attack')+case p_leader_id
  when 'saladin' then 10 when 'taqi' then 12 when 'qarq' then 5 when 'lu_lu' then 8
  when 'asad_al_din' then 15 when 'saif_al_din' then 12 when 'imad_al_din' then 10
  when 'muin_al_din' then 7 when 'izz_al_din_isa' then 12 else 0 end;
 capacity:=case p_leader_id
  when 'saladin' then 500 when 'taqi' then 650 when 'qarq' then 550 when 'lu_lu' then 600
  when 'asad_al_din' then 700 when 'saif_al_din' then 650 when 'imad_al_din' then 600
  when 'muin_al_din' then 550 when 'izz_al_din_isa' then 620 else 300 end;
 if inf+arc+cav>capacity then raise exception 'سعة الفيلق لهذا القائد هي % جندي فقط',capacity; end if;
 troop:=round((inf*12+arc*17+cav*32)*(1+bonus/100.0))::int;
 if p_target_player_id is not null then
  if p_target_id is not null or p_target_player_id=u then raise exception 'هدف القلعة غير صالح'; end if;
  select * into d from public.commanders where user_id=p_target_player_id;
  if not found then raise exception 'القلعة المستهدفة غير موجودة'; end if;
  if d.peace_shield_until>now() and p_type<>'scout' then raise exception 'هذه القلعة محمية بدرع السلام'; end if;
  if p_type='gather' then raise exception 'لا يمكن جمع الموارد من قلعة لاعب'; end if;
  tx:=d.world_x; ty:=d.world_y; target_label:=d.kingdom_name; target_type:='player';
  if p_type='attack' and c.last_pvp_at is not null and c.last_pvp_at>now()-interval '5 minutes' then raise exception 'انتظر خمس دقائق قبل الهجوم التالي'; end if;
 else
  if p_target_id is null then raise exception 'اختر هدفاً على الخريطة'; end if;
  select * into loc from public.world_locations where id=p_target_id for update;
  if not found then raise exception 'الموقع لم يعد موجوداً'; end if;
  if loc.available_at>now() then raise exception 'هذا الموقع يجدد موارده حالياً'; end if;
  if loc.occupied_until>now() then raise exception 'هناك فيلق آخر في هذا الموقع حتى انتهاء مهمته'; end if;
  if p_type='gather' and loc.location_type='bandit' then raise exception 'هذا معسكر أعداء ويحتاج إلى هجوم'; end if;
  if p_type='attack' and loc.location_type<>'bandit' then raise exception 'اختر معسكر قطاع طرق للهجوم'; end if;
  tx:=loc.x; ty:=loc.y; target_label:=loc.name; target_type:=loc.location_type; gather_secs:=case when p_type='gather' then loc.gather_seconds else 0 end;
 end if;
 dist:=sqrt(power((tx-c.world_x)::numeric,2)+power((ty-c.world_y)::numeric,2));
 travel:=greatest(12,least(180,round(dist/22)::int+12));
 if p_type='gather' and p_leader_id in ('taqi','saif_al_din') then travel:=greatest(12,ceil(travel*0.9)::int); end if;
 if p_type='gather' then update public.world_locations set occupied_by=u,occupied_until=now_at+make_interval(secs=>travel*2+gather_secs) where id=p_target_id;
 elsif p_target_id is not null then update public.world_locations set occupied_by=u,occupied_until=now_at+make_interval(secs=>travel*2) where id=p_target_id; end if;
 update public.commanders set units=jsonb_build_object('infantry',coalesce((units->>'infantry')::int,0)-inf,'archers',coalesce((units->>'archers')::int,0)-arc,'cavalry',coalesce((units->>'cavalry')::int,0)-cav),
  last_pvp_at=case when p_target_player_id is not null and p_type='attack' then now() else last_pvp_at end where user_id=u;
 insert into public.world_marches(owner_id,march_type,target_location_id,target_player_id,target_name,leader_id,units,troop_power,origin_x,origin_y,target_x,target_y,status,depart_at,arrives_at,gather_until,returns_at)
 values(u,p_type,p_target_id,p_target_player_id,target_label,p_leader_id,jsonb_build_object('infantry',inf,'archers',arc,'cavalry',cav),troop,c.world_x,c.world_y,tx,ty,'marching',now_at,now_at+make_interval(secs=>travel),now_at+make_interval(secs=>travel+gather_secs),now_at+make_interval(secs=>travel*2+gather_secs))
 returning * into m;
 return jsonb_build_object('id',m.id,'target_name',target_label,'travel_seconds',travel,'gather_seconds',gather_secs,'arrives_at',m.arrives_at,'returns_at',m.returns_at,'troop_power',troop,'target_type',target_type);
end $$;