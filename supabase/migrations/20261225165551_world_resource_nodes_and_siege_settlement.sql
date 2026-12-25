CREATE OR REPLACE FUNCTION private.advance_my_world_marches()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
declare
 u uuid:=auth.uid();m public.world_marches%rowtype;loc public.world_locations%rowtype;
 c public.commanders%rowtype;d public.commanders%rowtype;won boolean;enemy integer;xp_gain integer;
 loot jsonb;survivors jsonb;inf integer;arc integer;cav integer;siege integer;loss_rate numeric;
 g integer;w integer;v_wood integer;v_stone integer;v_forge jsonb;dp integer; v_at numeric; v_dt numeric; v_adv numeric; v_counter numeric;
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
     enemy:=coalesce((d.units->>'infantry')::int,0)*12+coalesce((d.units->>'archers')::int,0)*17+coalesce((d.units->>'cavalry')::int,0)*32+coalesce((d.units->>'siege')::int,0)*45;
    else select * into loc from public.world_locations where id=m.target_location_id;enemy:=coalesce(loc.enemy_power,0);end if;
    select * into c from public.commanders where user_id=u;
    insert into public.battle_reports(attacker_id,defender_id,battle_type,attacker_name,defender_name,result,attacker_power,defender_power,loot,attacker_casualties,defender_casualties)
    values(u,case when m.target_player_id is not null then m.target_player_id else u end,'scout',c.commander_name,m.target_name,'scouted',m.troop_power,enemy,jsonb_build_object('xp',5,'leader_id',m.leader_id),jsonb_build_object('killed',0,'injured',0,'survivors',coalesce((m.units->>'infantry')::int,0)+coalesce((m.units->>'archers')::int,0)+coalesce((m.units->>'cavalry')::int,0)+coalesce((m.units->>'siege')::int,0)),'{}'::jsonb);
    update public.world_marches set status='returning',result=jsonb_build_object('scouted',true,'enemy_power',enemy,'xp',5,'loot','{}'::jsonb) where id=m.id;
    m.status:='returning';
   else
    select * into c from public.commanders where user_id=u for update;
    inf:=coalesce((m.units->>'infantry')::int,0);arc:=coalesce((m.units->>'archers')::int,0);cav:=coalesce((m.units->>'cavalry')::int,0);siege:=coalesce((m.units->>'siege')::int,0);
    if m.target_location_id is not null then
     select * into loc from public.world_locations where id=m.target_location_id for update;
     if loc.location_type='bandit' then
      enemy:=loc.enemy_power;won:=m.troop_power>=enemy;xp_gain:=case when won then 55*loc.level else 18*loc.level end;
      if won then loot:=jsonb_build_object('gold',60*loc.level,'wheat',35*loc.level,'wood',25*loc.level);loss_rate:=0.08;else loss_rate:=0.35;end if; insert into public.battle_reports(attacker_id,defender_id,battle_type,attacker_name,defender_name,result,attacker_power,defender_power,loot,attacker_casualties,defender_casualties) values(u,null,'bandit',c.commander_name,loc.name,case when won then 'victory' else 'defeat' end,m.troop_power,enemy,loot,jsonb_build_object('killed',ceil(inf*loss_rate)::int+ceil(arc*loss_rate)::int+ceil(cav*loss_rate)::int+ceil(siege*loss_rate)::int,'injured',0,'survivors',greatest(0,inf+arc+cav+siege-ceil(inf*loss_rate)::int-ceil(arc*loss_rate)::int-ceil(cav*loss_rate)::int-ceil(siege*loss_rate)::int)),'{}'::jsonb);
     end if;
    elsif m.target_player_id is not null then
     select * into d from public.commanders where user_id=m.target_player_id for update;
     if not found then raise exception 'القلعة المستهدفة لم تعد موجودة';end if;
     dp:=coalesce((d.units->>'infantry')::int,0)*12+coalesce((d.units->>'archers')::int,0)*17+coalesce((d.units->>'cavalry')::int,0)*32+coalesce((d.units->>'siege')::int,0)*45
       +floor(coalesce((d.buildings->>'wall')::int,1)*35*0.25)::int;
     dp:=round(dp*(1+coalesce((select t.bonus_percent from public.tribe_members tm join public.tribes t on t.id=tm.tribe_id where tm.user_id=d.user_id),0)/100.0)
       *(1+(private.active_leader_bonus(case when jsonb_array_length(coalesce(d.defense_heroes,'[]'::jsonb))>0 then d.defense_heroes else d.active_leaders end,'defense')+private.hero_progress_bonus(d.user_id,case when jsonb_array_length(coalesce(d.defense_heroes,'[]'::jsonb))>0 then d.defense_heroes else d.active_leaders end,'defense'))/100.0))::int;
     v_at:=coalesce((m.units->>'infantry')::int,0)+coalesce((m.units->>'archers')::int,0)+coalesce((m.units->>'cavalry')::int,0)+coalesce((m.units->>'siege')::int,0);
     v_dt:=coalesce((d.units->>'infantry')::int,0)+coalesce((d.units->>'archers')::int,0)+coalesce((d.units->>'cavalry')::int,0)+coalesce((d.units->>'siege')::int,0);
     if v_at>0 and v_dt>0 then
      v_adv:=(coalesce((d.units->>'infantry')::int,0)*cav+coalesce((d.units->>'cavalry')::int,0)*arc+coalesce((d.units->>'archers')::int,0)*inf)/(v_at*v_dt);
      v_counter:=(inf*coalesce((d.units->>'cavalry')::int,0)+cav*coalesce((d.units->>'archers')::int,0)+arc*coalesce((d.units->>'infantry')::int,0))/(v_at*v_dt);
      dp:=greatest(1,round(dp*(1+greatest(-0.18,least(0.18,(v_adv-v_counter)*0.36)))::numeric)::int);
     end if;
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
     insert into public.battle_reports(attacker_id,defender_id,battle_type,attacker_name,defender_name,result,attacker_power,defender_power,loot,attacker_casualties,defender_casualties)
     values(u,d.user_id,'pvp',c.commander_name,d.kingdom_name,case when won then 'victory' else 'defeat' end,m.troop_power,dp,loot,jsonb_build_object('killed',(ceil(inf*loss_rate)::int+ceil(arc*loss_rate)::int+ceil(cav*loss_rate)::int+ceil(siege*loss_rate)::int),'injured',0,'survivors',greatest(0,inf+arc+cav+siege-(ceil(inf*loss_rate)::int+ceil(arc*loss_rate)::int+ceil(cav*loss_rate)::int+ceil(siege*loss_rate)::int))),jsonb_build_object('killed',case when won then least(1,coalesce((d.units->>'infantry')::int,0)) else 0 end,'injured',0,'survivors',greatest(0,coalesce((d.units->>'infantry')::int,0)+coalesce((d.units->>'archers')::int,0)+coalesce((d.units->>'cavalry')::int,0)+coalesce((d.units->>'siege')::int,0)-case when won then least(1,coalesce((d.units->>'infantry')::int,0)) else 0 end)));
    end if;
    loss_rate:=coalesce(loss_rate,case when won then 0.08 else 0.35 end);
    survivors:=jsonb_build_object('infantry',greatest(0,inf-ceil(inf*loss_rate)::int),'archers',greatest(0,arc-ceil(arc*loss_rate)::int),'cavalry',greatest(0,cav-ceil(cav*loss_rate)::int),'siege',greatest(0,siege-ceil(siege*loss_rate)::int));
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
     loot:=jsonb_build_object('gold',round(120*loc.level*(case m.leader_id when 'lu_lu' then 1.20 when 'qarq' then 1.15 when 'muin_al_din' then 1.15 else 1 end))::int);
    elsif loc.resource_type='wheat' then
     loot:=jsonb_build_object('wheat',round(180*loc.level*(case m.leader_id when 'qarq' then 1.15 else 1 end))::int);
    elsif loc.resource_type='stone' then
     loot:=jsonb_build_object('stone',round(105*loc.level*(case m.leader_id when 'qarq' then 1.15 else 1 end))::int);
    elsif loc.resource_type='iron' then
     loot:=jsonb_build_object('forge_materials',jsonb_build_object('iron',round(18*loc.level*(case m.leader_id when 'qarq' then 1.15 else 1 end))::int));
    elsif loc.resource_type='leather' then
     loot:=jsonb_build_object('forge_materials',jsonb_build_object('leather',round(14*loc.level)::int));
    else
     loot:=jsonb_build_object('wood',round(130*loc.level*(case m.leader_id when 'qarq' then 1.15 else 1 end))::int);
    end if;
    xp_gain:=8*loc.level;survivors:=m.units;
    insert into public.battle_reports(attacker_id,defender_id,battle_type,attacker_name,defender_name,result,attacker_power,defender_power,loot,attacker_casualties,defender_casualties)
    values(u,u,'gather',c.commander_name,loc.name,'gathered',m.troop_power,0,loot||jsonb_build_object('xp',xp_gain,'leader_id',m.leader_id),jsonb_build_object('killed',0,'injured',0,'survivors',coalesce((m.units->>'infantry')::int,0)+coalesce((m.units->>'archers')::int,0)+coalesce((m.units->>'cavalry')::int,0)+coalesce((m.units->>'siege')::int,0)),'{}'::jsonb);
   else xp_gain:=coalesce((m.result->>'xp')::int,0);survivors:=coalesce(m.result->'survivors',m.units);end if;
   g:=coalesce((loot->>'gold')::int,0);w:=coalesce((loot->>'wheat')::int,0);v_wood:=coalesce((loot->>'wood')::int,0);v_stone:=coalesce((loot->>'stone')::int,0);v_forge:=coalesce(loot->'forge_materials','{}'::jsonb);
   update public.commanders set gold=public.commanders.gold+g,wheat=public.commanders.wheat+w,wood=public.commanders.wood+v_wood,stone=public.commanders.stone+v_stone,
    forge_materials=jsonb_build_object('iron',coalesce((forge_materials->>'iron')::int,0)+coalesce((v_forge->>'iron')::int,0),'leather',coalesce((forge_materials->>'leather')::int,0)+coalesce((v_forge->>'leather')::int,0),'wood',coalesce((forge_materials->>'wood')::int,0)),
    units=jsonb_build_object('infantry',coalesce((units->>'infantry')::int,0)+coalesce((survivors->>'infantry')::int,0),
     'archers',coalesce((units->>'archers')::int,0)+coalesce((survivors->>'archers')::int,0),
     'cavalry',coalesce((units->>'cavalry')::int,0)+coalesce((survivors->>'cavalry')::int,0),
     'siege',coalesce((units->>'siege')::int,0)+coalesce((survivors->>'siege')::int,0)),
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
alter table public.world_locations drop constraint if exists world_locations_location_type_check;
alter table public.world_locations add constraint world_locations_location_type_check check(location_type in ('gold','wheat','wood','bandit','stone','iron','leather'));
alter table public.world_locations drop constraint if exists world_locations_resource_type_check;
alter table public.world_locations add constraint world_locations_resource_type_check check(resource_type is null or resource_type in ('gold','wheat','wood','stone','iron','leather'));
insert into public.world_locations(code,name,location_type,resource_type,level,enemy_power,x,y,gather_seconds)
values
 ('stone-eg-1','محجر الحجر · سيناء','stone','stone',1,0,260,460,90),
 ('stone-eg-2','محجر الحجر · الصعيد','stone','stone',2,0,440,910,120),
 ('stone-mid-1','محاجر الحجر · الجبال','stone','stone',3,0,900,520,150),
 ('stone-jz-1','محجر الحجر · الموصل','stone','stone',4,0,1390,500,180),
 ('iron-eg-1','منجم الحديد · البحر الأحمر','iron','iron',1,0,350,520,90),
 ('iron-mid-1','منجم الحديد · حلب','iron','iron',2,0,640,250,120),
 ('iron-jz-1','منجم الحديد · الجزيرة','iron','iron',3,0,1250,850,150),
 ('leather-eg-1','مراعي الجلود · الفيوم','leather','leather',1,0,560,760,90),
 ('leather-mid-1','مراعي الجلود · حوران','leather','leather',2,0,840,300,120),
 ('leather-jz-1','مراعي الجلود · دجلة','leather','leather',3,0,1480,720,150)
on conflict(code) do nothing;
revoke all on function private.advance_my_world_marches() from public,anon,authenticated;
grant execute on function private.advance_my_world_marches() to postgres;
