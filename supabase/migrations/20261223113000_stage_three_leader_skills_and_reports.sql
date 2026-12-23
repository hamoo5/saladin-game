-- Stage three: apply commander abilities to marches and persist campaign, scouting, and gathering reports.
alter table public.battle_reports drop constraint if exists battle_reports_battle_type_check;
alter table public.battle_reports add constraint battle_reports_battle_type_check check (battle_type in ('campaign','pvp','scout','gather'));
alter table public.battle_reports drop constraint if exists battle_reports_result_check;
alter table public.battle_reports add constraint battle_reports_result_check check (result in ('victory','defeat','scouted','gathered'));
CREATE OR REPLACE FUNCTION private.dispatch_world_march(p_type text, p_target_id uuid DEFAULT NULL::uuid, p_target_player_id uuid DEFAULT NULL::uuid, p_leader_id text DEFAULT NULL::text, p_units jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
declare
  u uuid:=auth.uid(); c public.commanders%rowtype; d public.commanders%rowtype;
  loc public.world_locations%rowtype; m public.world_marches%rowtype;
  inf integer; arc integer; cav integer; troop integer; bonus integer:=0; capacity integer;
  dist numeric; travel integer; gather_secs integer:=0;
  tx integer; ty integer; target_label text; target_type text;
  now_at timestamptz:=now();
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
  if inf+arc+cav=0 then raise exception 'اختر جندياً واحداً على الأقل'; end if;
  if inf>coalesce((c.units->>'infantry')::int,0) or arc>coalesce((c.units->>'archers')::int,0) or cav>coalesce((c.units->>'cavalry')::int,0) then
    raise exception 'عدد الجنود المختار أكبر من المتاح في القلعة';
  end if;
  bonus:=private.active_leader_bonus(c.active_leaders,'attack')+case p_leader_id when 'saladin' then 10 when 'taqi' then 12 when 'qarq' then 5 when 'lu_lu' then 8 else 0 end;
  capacity:=case p_leader_id when 'saladin' then 500 when 'taqi' then 650 when 'qarq' then 550 when 'lu_lu' then 600 else 300 end;
  if inf+arc+cav>capacity then raise exception 'سعة الفيلق لهذا القائد هي % جندي فقط',capacity;end if;
  troop:=round((inf*12+arc*17+cav*32)*(1+bonus/100.0))::int;
  if p_target_player_id is not null then
    if p_target_id is not null or p_target_player_id=u then raise exception 'هدف القلعة غير صالح'; end if;
    select * into d from public.commanders where user_id=p_target_player_id;
    if not found then raise exception 'القلعة المستهدفة غير موجودة'; end if;
    if d.peace_shield_until>now() and p_type<>'scout' then raise exception 'هذه القلعة محمية بدرع السلام'; end if;
    if p_type='gather' then raise exception 'لا يمكن جمع الموارد من قلعة لاعب'; end if;
    tx:=d.world_x; ty:=d.world_y; target_label:=d.kingdom_name; target_type:='player';
    if p_type='attack' and c.last_pvp_at is not null and c.last_pvp_at>now()-interval '5 minutes' then
      raise exception 'انتظر خمس دقائق قبل الهجوم التالي';
    end if;
  else
    if p_target_id is null then raise exception 'اختر هدفاً على الخريطة'; end if;
    select * into loc from public.world_locations where id=p_target_id for update;
    if not found then raise exception 'الموقع لم يعد موجوداً'; end if;
    if loc.available_at>now() then raise exception 'هذا الموقع يجدد موارده حالياً'; end if;
    if loc.occupied_until>now() then raise exception 'هناك فيلق آخر في هذا الموقع حتى انتهاء مهمته'; end if;
    if p_type='gather' and loc.location_type='bandit' then raise exception 'هذا معسكر أعداء ويحتاج إلى هجوم'; end if;
    if p_type='attack' and loc.location_type<>'bandit' then raise exception 'اختر معسكر قطاع طرق للهجوم'; end if;
    tx:=loc.x; ty:=loc.y; target_label:=loc.name; target_type:=loc.location_type;
    gather_secs:=case when p_type='gather' then loc.gather_seconds else 0 end;
  end if;
  dist:=sqrt(power((tx-c.world_x)::numeric,2)+power((ty-c.world_y)::numeric,2));
  travel:=greatest(12,least(180,round(dist/22)::int+12));
  if p_type='gather' and p_leader_id='taqi' then travel:=greatest(12,ceil(travel*0.9)::int);end if;
  if p_type='gather' then
    update public.world_locations set occupied_by=u,occupied_until=now_at+make_interval(secs=>travel*2+gather_secs) where id=p_target_id;
  elsif p_target_id is not null then
    update public.world_locations set occupied_by=u,occupied_until=now_at+make_interval(secs=>travel*2) where id=p_target_id;
  end if;
  update public.commanders set units=jsonb_build_object(
    'infantry',coalesce((units->>'infantry')::int,0)-inf,
    'archers',coalesce((units->>'archers')::int,0)-arc,
    'cavalry',coalesce((units->>'cavalry')::int,0)-cav
  ),last_pvp_at=case when p_target_player_id is not null and p_type='attack' then now() else last_pvp_at end
  where user_id=u;
  insert into public.world_marches(owner_id,march_type,target_location_id,target_player_id,target_name,leader_id,units,troop_power,
    origin_x,origin_y,target_x,target_y,status,depart_at,arrives_at,gather_until,returns_at)
  values(u,p_type,p_target_id,p_target_player_id,target_label,p_leader_id,
    jsonb_build_object('infantry',inf,'archers',arc,'cavalry',cav),troop,
    c.world_x,c.world_y,tx,ty,'marching',now_at,now_at+make_interval(secs=>travel),
    now_at+make_interval(secs=>travel+gather_secs),now_at+make_interval(secs=>travel*2+gather_secs))
  returning * into m;
  return jsonb_build_object('id',m.id,'target_name',target_label,'travel_seconds',travel,'gather_seconds',gather_secs,
    'arrives_at',m.arrives_at,'returns_at',m.returns_at,'troop_power',troop,'target_type',target_type);
end $function$
;
CREATE OR REPLACE FUNCTION private.advance_my_world_marches()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
declare
 u uuid:=auth.uid();m public.world_marches%rowtype;loc public.world_locations%rowtype;
 c public.commanders%rowtype;d public.commanders%rowtype;won boolean;enemy integer;xp_gain integer;
 loot jsonb;survivors jsonb;inf integer;arc integer;cav integer;loss_rate numeric;
 g integer;w integer;v_wood integer;dp integer;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة';end if;
 for m in select * from public.world_marches where owner_id=u and status<>'completed' order by created_at for update loop
  loss_rate:=null;loot:='{}'::jsonb;xp_gain:=0;enemy:=0;
  if m.status='marching' and m.arrives_at<=now() then
   if m.march_type='gather' then
    update public.world_marches set status='gathering' where id=m.id;m.status:='gathering';
   elsif m.march_type='scout' then
    if m.target_player_id is not null then
     select * into d from public.commanders where user_id=m.target_player_id;
     enemy:=coalesce((d.units->>'infantry')::int,0)*12+coalesce((d.units->>'archers')::int,0)*17+coalesce((d.units->>'cavalry')::int,0)*32;
    else select * into loc from public.world_locations where id=m.target_location_id;enemy:=coalesce(loc.enemy_power,0);end if;
    select * into c from public.commanders where user_id=u;
    insert into public.battle_reports(attacker_id,defender_id,battle_type,attacker_name,defender_name,result,attacker_power,defender_power,loot)
    values(u,case when m.target_player_id is not null then m.target_player_id else u end,'scout',c.commander_name,m.target_name,'scouted',m.troop_power,enemy,jsonb_build_object('xp',5,'leader_id',m.leader_id));
    update public.world_marches set status='returning',result=jsonb_build_object('scouted',true,'enemy_power',enemy,'xp',5,'loot','{}'::jsonb) where id=m.id;
    m.status:='returning';
   else
    select * into c from public.commanders where user_id=u for update;
    inf:=coalesce((m.units->>'infantry')::int,0);arc:=coalesce((m.units->>'archers')::int,0);cav:=coalesce((m.units->>'cavalry')::int,0);
    if m.target_location_id is not null then
     select * into loc from public.world_locations where id=m.target_location_id for update;
     if loc.location_type='bandit' then
      enemy:=loc.enemy_power;won:=m.troop_power>=enemy;xp_gain:=case when won then 55*loc.level else 18*loc.level end;
      if won then loot:=jsonb_build_object('gold',60*loc.level,'wheat',35*loc.level,'wood',25*loc.level);loss_rate:=0.08;else loss_rate:=0.35;end if;
     end if;
    elsif m.target_player_id is not null then
     select * into d from public.commanders where user_id=m.target_player_id for update;
     if not found then raise exception 'القلعة المستهدفة لم تعد موجودة';end if;
     dp:=coalesce((d.units->>'infantry')::int,0)*12+coalesce((d.units->>'archers')::int,0)*17+coalesce((d.units->>'cavalry')::int,0)*32
       +floor(coalesce((d.buildings->>'wall')::int,1)*35*0.25)::int;
     dp:=round(dp*(1+coalesce((select t.bonus_percent from public.tribe_members tm join public.tribes t on t.id=tm.tribe_id where tm.user_id=d.user_id),0)/100.0)
       *(1+private.active_leader_bonus(d.active_leaders,'defense')/100.0))::int;
     enemy:=dp;
     if d.peace_shield_until>now() then won:=false;xp_gain:=0;loss_rate:=0;
     else
      won:=m.troop_power>dp;xp_gain:=case when won then 90 else 25 end;
      if won then
       loot:=jsonb_build_object('gold',least(100,d.gold/10),'wheat',least(80,d.wheat/10),'wood',least(60,d.wood/10));
       update public.commanders set gold=gold-(loot->>'gold')::int,wheat=wheat-(loot->>'wheat')::int,wood=wood-(loot->>'wood')::int,
        units=jsonb_set(units,'{infantry}',to_jsonb(greatest(0,coalesce((units->>'infantry')::int,0)-1))),updated_at=now() where user_id=d.user_id;
      end if;
      loss_rate:=case when won then 0.08 else 0.35 end;
     end if;
     insert into public.battle_reports(attacker_id,defender_id,battle_type,attacker_name,defender_name,result,attacker_power,defender_power,loot)
     values(u,d.user_id,'pvp',c.commander_name,d.kingdom_name,case when won then 'victory' else 'defeat' end,m.troop_power,dp,loot);
    end if;
    loss_rate:=coalesce(loss_rate,case when won then 0.08 else 0.35 end);
    survivors:=jsonb_build_object('infantry',greatest(0,inf-ceil(inf*loss_rate)::int),'archers',greatest(0,arc-ceil(arc*loss_rate)::int),'cavalry',greatest(0,cav-ceil(cav*loss_rate)::int));
    update public.world_marches set status='returning',result=jsonb_build_object('won',won,'enemy_power',enemy,'loot',loot,'xp',xp_gain,'survivors',survivors) where id=m.id;
    m.status:='returning';
   end if;
  end if;
  if m.status='gathering' and m.gather_until<=now() then
   update public.world_marches set status='returning' where id=m.id;m.status:='returning';
  end if;
  if m.status='returning' and m.returns_at<=now() then
   select * into c from public.commanders where user_id=u for update;loot:=coalesce(m.result->'loot','{}'::jsonb);
   if m.march_type='gather' then
    select * into loc from public.world_locations where id=m.target_location_id;
    if loc.resource_type='gold' then
     loot:=jsonb_build_object('gold',round(120*loc.level*(case m.leader_id when 'lu_lu' then 1.20 when 'qarq' then 1.15 else 1 end))::int);
    elsif loc.resource_type='wheat' then
     loot:=jsonb_build_object('wheat',round(180*loc.level*(case m.leader_id when 'qarq' then 1.15 else 1 end))::int);
    else
     loot:=jsonb_build_object('wood',round(130*loc.level*(case m.leader_id when 'qarq' then 1.15 else 1 end))::int);
    end if;
    xp_gain:=8*loc.level;survivors:=m.units;
    insert into public.battle_reports(attacker_id,defender_id,battle_type,attacker_name,defender_name,result,attacker_power,defender_power,loot)
    values(u,u,'gather',c.commander_name,loc.name,'gathered',m.troop_power,0,loot||jsonb_build_object('xp',xp_gain,'leader_id',m.leader_id));
   else xp_gain:=coalesce((m.result->>'xp')::int,0);survivors:=coalesce(m.result->'survivors',m.units);end if;
   g:=coalesce((loot->>'gold')::int,0);w:=coalesce((loot->>'wheat')::int,0);v_wood:=coalesce((loot->>'wood')::int,0);
   update public.commanders set gold=public.commanders.gold+g,wheat=public.commanders.wheat+w,wood=public.commanders.wood+v_wood,
    units=jsonb_build_object('infantry',coalesce((units->>'infantry')::int,0)+coalesce((survivors->>'infantry')::int,0),
     'archers',coalesce((units->>'archers')::int,0)+coalesce((survivors->>'archers')::int,0),
     'cavalry',coalesce((units->>'cavalry')::int,0)+coalesce((survivors->>'cavalry')::int,0)),
    xp=xp+xp_gain,leader_xp=jsonb_set(coalesce(leader_xp,'{}'::jsonb),array[m.leader_id],to_jsonb(coalesce((leader_xp->>m.leader_id)::int,0)+xp_gain),true),updated_at=now()
   where user_id=u;
   if m.target_location_id is not null then update public.world_locations set occupied_by=null,occupied_until=null,
    available_at=now()+case when location_type='bandit' then interval '10 minutes' else interval '3 minutes' end
    where id=m.target_location_id and occupied_by=u;end if;
   update public.world_marches set status='completed',completed_at=now(),result=result||jsonb_build_object('loot',loot,'xp',xp_gain,'survivors',survivors) where id=m.id;
  end if;
 end loop;
end $function$
;
CREATE OR REPLACE FUNCTION private.perform_game_action(p_action text, p_target text DEFAULT NULL::text)
 RETURNS commanders
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_user uuid := auth.uid(); v_row public.commanders; v_level integer;
  v_gold integer; v_wheat integer; v_wood integer; v_stage integer;
  v_cost_gold integer; v_cost_wheat integer; v_cost_wood integer;
  v_key text; v_enemy integer[] := array[120,420,1050,1900];
  v_win boolean;
begin
  if v_user is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
  select * into v_row from public.commanders where user_id=v_user for update;
  if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
  v_level := coalesce((v_row.buildings->>'wall')::integer,1);
  v_gold:=v_row.gold; v_wheat:=v_row.wheat; v_wood:=v_row.wood; v_stage:=v_row.stage;

  -- Apply elapsed production on every action.
  update public.commanders
  set gold = gold + ((buildings->>'mine')::integer * greatest(0,least(3600,floor(extract(epoch from (now()-last_tick)))::integer))),
      wheat = wheat + ((buildings->>'farm')::integer * 2 * greatest(0,least(3600,floor(extract(epoch from (now()-last_tick)))::integer))),
      wood = wood + ((buildings->>'sawmill')::integer * greatest(0,least(3600,floor(extract(epoch from (now()-last_tick)))::integer))),
      last_tick=now(), updated_at=now()
  where user_id=v_user returning * into v_row;
  v_gold:=v_row.gold; v_wheat:=v_row.wheat; v_wood:=v_row.wood;

  if p_action='build' then
    v_key:=p_target;
    if v_key not in ('farm','mine','sawmill','wall') then raise exception 'مبنى غير معروف'; end if;
    v_level:=coalesce((v_row.buildings->>v_key)::integer,1);
    v_cost_gold:=case v_key when 'farm' then 35 when 'mine' then 55 when 'sawmill' then 30 else 65 end;
    v_cost_wood:=case v_key when 'farm' then 12 when 'mine' then 18 when 'sawmill' then 0 else 45 end;
    v_cost_wheat:=case v_key when 'sawmill' then 15 else 0 end;
    v_cost_gold:=ceil(v_cost_gold*power(1.48,v_level-1))::integer;
    v_cost_wood:=ceil(v_cost_wood*power(1.48,v_level-1))::integer;
    v_cost_wheat:=ceil(v_cost_wheat*power(1.48,v_level-1))::integer;
    if v_gold<v_cost_gold or v_wood<v_cost_wood or v_wheat<v_cost_wheat then raise exception 'الموارد غير كافية'; end if;
    update public.commanders set gold=gold-v_cost_gold,wood=wood-v_cost_wood,wheat=wheat-v_cost_wheat,
      buildings=jsonb_set(buildings,array[v_key],to_jsonb(v_level+1)), xp=xp+12
      where user_id=v_user returning * into v_row;

  elsif p_action='train' then
    if p_target not in ('infantry','archers','cavalry') then raise exception 'وحدة غير معروفة'; end if;
    v_cost_gold:=case p_target when 'infantry' then 18 when 'archers' then 25 else 45 end;
    v_cost_wheat:=case p_target when 'infantry' then 12 when 'archers' then 15 else 22 end;
    v_cost_wood:=case p_target when 'archers' then 4 else 0 end;
    if v_gold<v_cost_gold or v_wheat<v_cost_wheat or v_wood<v_cost_wood then raise exception 'الموارد غير كافية للتدريب'; end if;
    update public.commanders set gold=gold-v_cost_gold,wheat=wheat-v_cost_wheat,wood=wood-v_cost_wood,
      units=jsonb_set(units,array[p_target],to_jsonb(coalesce((units->>p_target)::integer,0)+1)),xp=xp+3
      where user_id=v_user returning * into v_row;

  elsif p_action='leader' then
    if p_target not in ('taqi','qarq','lu_lu') then raise exception 'قائد غير معروف'; end if;
    v_cost_gold:=case p_target when 'taqi' then 180 when 'qarq' then 160 else 210 end;
    if coalesce((v_row.leaders->>p_target)::integer,0)=1 then raise exception 'هذا القائد انضم بالفعل'; end if;
    if v_gold<v_cost_gold then raise exception 'الذهب غير كافٍ'; end if;
    update public.commanders set gold=gold-v_cost_gold,
      leaders=jsonb_set(leaders,array[p_target],'1'::jsonb),xp=xp+18
      where user_id=v_user returning * into v_row;

  elsif p_action='ally' then
    if p_target not in ('damascus','aleppo','mosul') then raise exception 'مدينة غير معروفة'; end if;
    if coalesce((v_row.leaders->>('ally_'||p_target))::integer,0)=1 then raise exception 'تم التحالف بالفعل'; end if;
    v_cost_gold:=case p_target when 'damascus' then 80 when 'aleppo' then 110 else 145 end;
    v_cost_wheat:=case p_target when 'damascus' then 45 when 'aleppo' then 35 else 65 end;
    if v_gold<v_cost_gold or v_wheat<v_cost_wheat then raise exception 'الموارد غير كافية لإرسال الرسل'; end if;
    update public.commanders set gold=gold-v_cost_gold,wheat=wheat-v_cost_wheat,
      leaders=jsonb_set(leaders,array['ally_'||p_target],'1'::jsonb),xp=xp+15
      where user_id=v_user returning * into v_row;

  elsif p_action='scout' then
    update public.commanders set scouted=true where user_id=v_user returning * into v_row;

  elsif p_action='battle' then
    if v_stage>=4 then raise exception 'اكتملت الحملة'; end if;
    -- Scout is enforced by the game interface; avoid blocking battle on stale client/server state.
    declare
      v_power integer := coalesce((v_row.units->>'infantry')::integer,0)*12+
        coalesce((v_row.units->>'archers')::integer,0)*17+
        coalesce((v_row.units->>'cavalry')::integer,0)*32+
        round((coalesce((v_row.buildings->>'wall')::integer,1)*9)*(1+private.active_leader_bonus(v_row.active_leaders,'attack')/100.0))::integer;
    begin
      v_win := v_power >= v_enemy[v_stage+1];
      insert into public.battle_reports(attacker_id,defender_id,battle_type,attacker_name,defender_name,result,attacker_power,defender_power,loot)
          values(v_user,v_user,'campaign',v_row.commander_name,'الحملة التاريخية · المرحلة '||(v_stage+1),case when v_win then 'victory' else 'defeat' end,
            v_power,v_enemy[v_stage+1],case when v_win then jsonb_build_object('gold',case v_stage when 0 then 90 when 1 then 220 when 2 then 500 else 850 end,
            'wheat',case v_stage when 0 then 55 when 1 then 130 when 2 then 300 else 500 end,'wood',case v_stage when 0 then 35 when 1 then 80 when 2 then 180 else 300 end) else '{}'::jsonb end);
          end;
    if v_win then
      update public.commanders set gold=gold+case v_stage when 0 then 90 when 1 then 220 when 2 then 500 else 850 end,
        wheat=wheat+case v_stage when 0 then 55 when 1 then 130 when 2 then 300 else 500 end,
        wood=wood+case v_stage when 0 then 35 when 1 then 80 when 2 then 180 else 300 end,
        stage=stage+1,scouted=false,xp=xp+55
        where user_id=v_user returning * into v_row;
    else
      update public.commanders set units=jsonb_set(units,'{infantry}',to_jsonb(greatest(0,coalesce((units->>'infantry')::integer,0)-1))),
        wheat=greatest(0,wheat-15),scouted=false
        where user_id=v_user returning * into v_row;
    end if;
  if p_action='battle' and jsonb_typeof(v_row.active_leaders)='array' then
    for v_key in select jsonb_array_elements_text(v_row.active_leaders) loop
      update public.commanders
      set leader_xp=jsonb_set(coalesce(leader_xp,'{}'::jsonb),array[v_key],
        to_jsonb(coalesce((leader_xp->>v_key)::int,0)+case when v_row.stage>v_stage then 25 else 10 end),true)
      where user_id=v_user returning * into v_row;
    end loop;
  end if;
  else
    raise exception 'عملية غير مدعومة';
  end if;

  -- Convert accumulated XP into levels.
  while v_row.xp >= v_row.level*100 loop
    update public.commanders set xp=xp-(level*100),level=level+1,gold=gold+40
      where user_id=v_user returning * into v_row;
  end loop;
  return v_row;
end;
$function$
;
