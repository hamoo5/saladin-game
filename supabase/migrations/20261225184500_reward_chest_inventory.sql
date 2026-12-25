-- Separate inventory counters for royal and tribal reward chests.
alter table public.commanders add column if not exists royal_reward_chests integer not null default 0;
alter table public.commanders add column if not exists tribe_crusade_chests integer not null default 0;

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
    royal_reward_chests=c.royal_reward_chests+1,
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

create or replace function private.distribute_palace_chest(p_target_user_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v public.palace_war_state%rowtype; player_name text;
begin
 v:=private.ensure_palace_cycle();
 if v.sultan_user_id is distinct from auth.uid() then raise exception 'توزيع الصناديق من صلاحية السلطان فقط'; end if;
 if not exists(select 1 from public.commanders where user_id=p_target_user_id) then raise exception 'اللاعب غير موجود'; end if;
 insert into public.palace_reward_grants(cycle_no,user_id,reward_type,granted_by)
 values(v.cycle_no,p_target_user_id,'royal_chest',auth.uid()) on conflict do nothing;
 if not found then raise exception 'سبق توزيع الصندوق لهذا اللاعب في هذه الدورة'; end if;
 update public.commanders set royal_reward_chests=royal_reward_chests+1,gems=gems+25,
  hero_xp_books=hero_xp_books+2,
  forge_materials=coalesce(forge_materials,'{}'::jsonb)||jsonb_build_object(
   'iron',coalesce((forge_materials->>'iron')::int,0)+5,
   'leather',coalesce((forge_materials->>'leather')::int,0)+3),updated_at=now()
 where user_id=p_target_user_id returning commander_name into player_name;
 return jsonb_build_object('user_id',p_target_user_id,'commander_name',player_name,'royal_chests',1,'gems',25,'hero_xp_books',2,'iron',5,'leather',3);
end $$;

create or replace function private.attack_tribe_crusade_boss(p_raid_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare u uuid:=auth.uid(); tm public.tribe_members%rowtype; r public.tribe_crusade_raids%rowtype; m public.tribe_crusade_raid_members%rowtype;
 dmg bigint; hp bigint; rewarded boolean:=false; member_count int;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into tm from public.tribe_members where user_id=u;
 if not found then raise exception 'انضم إلى قبيلة أولاً'; end if;
 select * into r from public.tribe_crusade_raids where id=p_raid_id for update;
 if not found or r.tribe_id<>tm.tribe_id then raise exception 'الغارة غير متاحة لقبيلتك'; end if;
 if r.status='gathering' and r.gather_ends_at<=now() then update public.tribe_crusade_raids set status='battle' where id=r.id returning * into r; end if;
 if r.status<>'battle' or r.ends_at<=now() then raise exception 'الغارة ليست في مرحلة القتال'; end if;
 select * into m from public.tribe_crusade_raid_members where raid_id=r.id and user_id=u for update;
 if not found then raise exception 'يجب الانضمام للحشد أولاً'; end if;
 if m.last_attack_at>now()-interval '20 seconds' then raise exception 'انتظر 20 ثانية بين الهجمات'; end if;
 dmg:=least(r.current_hp,greatest(100,least(6000,round(m.troop_power*0.7)::bigint)));
 hp:=greatest(0,r.current_hp-dmg);
 update public.tribe_crusade_raid_members set damage=damage+dmg,last_attack_at=now() where raid_id=r.id and user_id=u;
 update public.tribe_crusade_raids set current_hp=hp,status=case when hp=0 then 'defeated' else 'battle' end,
  rewarded_at=case when hp=0 then now() else rewarded_at end,updated_at=now() where id=r.id;
 if hp=0 then
  update public.commanders c set gems=c.gems+25,hero_xp_books=c.hero_xp_books+3,tribe_crusade_chests=c.tribe_crusade_chests+1,
   forge_materials=coalesce(c.forge_materials,'{}'::jsonb)||jsonb_build_object(
    'iron',coalesce((c.forge_materials->>'iron')::int,0)+15,
    'leather',coalesce((c.forge_materials->>'leather')::int,0)+8,
    'wood',coalesce((c.forge_materials->>'wood')::int,0)+10),updated_at=now()
  from public.tribe_members t where t.tribe_id=tm.tribe_id and t.user_id=c.user_id;
  rewarded:=true;
 end if;
 select count(*) into member_count from public.tribe_crusade_raid_members where raid_id=r.id;
 return jsonb_build_object('damage',dmg,'current_hp',hp,'max_hp',r.max_hp,'defeated',hp=0,'rewards_distributed',rewarded,'member_count',member_count);
end $$;
