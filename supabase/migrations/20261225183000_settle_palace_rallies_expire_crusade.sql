-- Resolve pending palace fort rallies before crowning the cycle winner,
-- and release a tribe's active-raid slot when a timed raid has expired.
create or replace function private.ensure_palace_cycle()
returns public.palace_war_state language plpgsql security definer set search_path=''
as $$
declare v public.palace_war_state%rowtype; owner_id uuid; sultan_id uuid;
begin
 select * into v from public.palace_war_state where id=1 for update;
 if not found then insert into public.palace_war_state(id) values(1) returning * into v; end if;
 if v.ends_at<=now() and v.settled_at is null then
  perform private.settle_fort_rallies();
  select f.owner_tribe_id into owner_id from public.strategic_forts f where f.id='royal_palace';
  if owner_id is not null then
   select t.leader_id into sultan_id from public.tribes t where t.id=owner_id;
   update public.commanders c set gems=c.gems+100,hero_xp_books=c.hero_xp_books+5,
    forge_materials=coalesce(c.forge_materials,'{}'::jsonb)||jsonb_build_object(
     'iron',coalesce((c.forge_materials->>'iron')::int,0)+20,
     'leather',coalesce((c.forge_materials->>'leather')::int,0)+10,
     'wood',coalesce((c.forge_materials->>'wood')::int,0)+10),updated_at=now()
   from public.tribe_members tm where tm.tribe_id=owner_id and tm.user_id=c.user_id;
   insert into public.palace_reward_grants(cycle_no,user_id,reward_type)
   select v.cycle_no,tm.user_id,'conqueror' from public.tribe_members tm where tm.tribe_id=owner_id on conflict do nothing;
  end if;
  update public.palace_war_state set winner_tribe_id=owner_id,sultan_user_id=sultan_id,settled_at=now(),updated_at=now()
   where id=1 returning * into v;
 end if;
 if v.settled_at is not null and v.settled_at<=now()-interval '24 hours' then
  update public.palace_war_state set cycle_no=cycle_no+1,starts_at=ends_at,ends_at=ends_at+interval '7 days',
   winner_tribe_id=null,sultan_user_id=null,settled_at=null,updated_at=now() where id=1 returning * into v;
 end if;
 return v;
end $$;

create or replace function private.create_tribe_crusade_raid(p_units jsonb)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare u uuid:=auth.uid(); tm public.tribe_members%rowtype; c public.commanders%rowtype; r public.tribe_crusade_raids%rowtype;
 inf int; ar int; cav int; p int;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into tm from public.tribe_members where user_id=u;
 if not found then raise exception 'انضم إلى قبيلة أولاً'; end if;
 update public.tribe_crusade_raids set status='battle',updated_at=now()
  where tribe_id=tm.tribe_id and status='gathering' and gather_ends_at<=now();
 update public.tribe_crusade_raids set status='expired',updated_at=now()
  where tribe_id=tm.tribe_id and status='battle' and ends_at<=now();
 select * into c from public.commanders where user_id=u for update;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 inf:=greatest(0,coalesce((p_units->>'infantry')::int,0)); ar:=greatest(0,coalesce((p_units->>'archers')::int,0)); cav:=greatest(0,coalesce((p_units->>'cavalry')::int,0));
 if inf+ar+cav=0 or inf>coalesce((c.units->>'infantry')::int,0) or ar>coalesce((c.units->>'archers')::int,0) or cav>coalesce((c.units->>'cavalry')::int,0) then raise exception 'أعداد الجنود غير صالحة'; end if;
 p:=inf*12+ar*17+cav*32;
 insert into public.tribe_crusade_raids(tribe_id,cycle_no,creator_id,gather_ends_at,ends_at)
 values(tm.tribe_id,coalesce((select max(cycle_no)+1 from public.tribe_crusade_raids where tribe_id=tm.tribe_id),1),u,now()+interval '5 minutes',now()+interval '45 minutes') returning * into r;
 insert into public.tribe_crusade_raid_members(raid_id,user_id,commander_name,troop_power,units)
 values(r.id,u,c.commander_name,p,jsonb_build_object('infantry',inf,'archers',ar,'cavalry',cav));
 return jsonb_build_object('raid_id',r.id,'gather_ends_at',r.gather_ends_at,'current_hp',r.current_hp,'max_hp',r.max_hp,'troop_power',p);
end $$;
