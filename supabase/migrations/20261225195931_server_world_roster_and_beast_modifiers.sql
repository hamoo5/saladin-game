create or replace function private.get_world_players()
returns table(user_id uuid,commander_name text,kingdom_name text,level integer,stage integer,army_power integer,created_at timestamptz,tribe_name text,tribe_emblem text,shield_until timestamptz)
language sql stable security definer set search_path=public,private,pg_temp as $$
 select c.user_id,c.commander_name,c.kingdom_name,c.level,c.stage,
  round((coalesce((c.units->>'infantry')::integer,0)*12+coalesce((c.units->>'archers')::integer,0)*17+coalesce((c.units->>'cavalry')::integer,0)*32+floor(coalesce((c.buildings->>'wall')::integer,1)*35*0.25))
   *(1+coalesce(t.bonus_percent,0)/100.0)*(1+private.active_leader_bonus(c.active_leaders,'power')/100.0))::integer,
  c.created_at,t.name,t.emblem,c.peace_shield_until
 from public.commanders c left join public.tribe_members tm on tm.user_id=c.user_id left join public.tribes t on t.id=tm.tribe_id
 where auth.uid() is not null and c.user_id<>auth.uid()
  and c.server_id=(select me.server_id from public.commanders me where me.user_id=auth.uid())
  and c.castle_founded
 order by c.level desc,c.xp desc,c.created_at asc limit 30;
$$;

create or replace function public.get_war_council_state()
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid();c public.commanders%rowtype;b jsonb;beasts jsonb;formations jsonb;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة';end if;
 select * into c from public.commanders where user_id=u;if not found then raise exception 'أنشئ مملكتك أولاً';end if;
 insert into private.player_beast_progress(user_id,beast_id) select u,beast_id from private.beast_catalog on conflict do nothing;
 insert into private.player_formations(user_id,formation_no,formation_name) select u,n,'الفيلق '||n from generate_series(1,4) n on conflict do nothing;
 select jsonb_agg(jsonb_build_object('building_id',d.building_id,'name',d.building_name,'group',d.building_group,'description',d.description,'icon',d.icon_key,
  'level',case when d.building_id='palace' then c.castle_level else coalesce((c.buildings->>d.building_id)::int,1) end,
  'max_level',d.max_level,'sort_order',d.sort_order) order by d.sort_order) into b from private.game_building_catalog d;
 select jsonb_agg(jsonb_build_object('beast_id',d.beast_id,'name',d.beast_name,'role',d.beast_role,'description',d.description,
  'level',p.beast_level,'quality',p.quality_level,'skill',p.skill_level,
  'health',d.base_health+(p.beast_level-1)*14+(p.quality_level-1)*35,
  'attack',d.base_attack+(p.beast_level-1)*7+(p.quality_level-1)*18,
  'damage_reduction',d.base_reduction+(p.skill_level-1)*0.35,
  'hero_attack_bonus_pct',round(least(12,greatest(0,p.beast_level-1)*0.12+p.quality_level*0.55+p.skill_level*0.4+d.base_attack*0.008)::numeric,2),
  'army_power_bonus_pct',round((least(12,greatest(0,p.beast_level-1)*0.12+p.quality_level*0.55+p.skill_level*0.4+d.base_attack*0.008)
   +least(10,p.beast_level*0.05+p.quality_level*0.5+p.skill_level*0.25)*0.25)::numeric,2),
  'assigned_hero',p.assigned_hero) order by d.sort_order)
 into beasts from private.beast_catalog d join private.player_beast_progress p on p.beast_id=d.beast_id and p.user_id=u;
 select jsonb_agg(jsonb_build_object('formation_no',formation_no,'name',formation_name,'front',to_jsonb(front_heroes),'back',to_jsonb(back_heroes),'mode',formation_mode)
  order by formation_no) into formations from private.player_formations where user_id=u;
 return jsonb_build_object('iron',c.iron,'vip_level',c.vip_level,'vip_points',c.vip_points,'builder_slots',c.builder_slots,
  'buildings',coalesce(b,'[]'::jsonb),'beasts',coalesce(beasts,'[]'::jsonb),'formations',coalesce(formations,'[]'::jsonb));
end $$;