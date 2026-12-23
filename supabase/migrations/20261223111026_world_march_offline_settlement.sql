-- Settle every elapsed march phase in one server call, including after long offline periods.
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
    if loc.resource_type='gold' then loot:=jsonb_build_object('gold',120*loc.level);
    elsif loc.resource_type='wheat' then loot:=jsonb_build_object('wheat',180*loc.level);
    else loot:=jsonb_build_object('wood',130*loc.level);end if;
    xp_gain:=8*loc.level;survivors:=m.units;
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
