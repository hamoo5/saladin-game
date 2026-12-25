create or replace function private.get_commander_modifiers(p_user uuid,p_heroes jsonb default '[]'::jsonb,p_leader text default null)
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare a int:=0;t int:=0;ta int:=0;bl int:=0;l int:=0;ba numeric:=0;br numeric:=0;bh numeric:=0;ap numeric:=0;bp numeric:=0;
begin
 select coalesce(max(level) filter(where research_id='construction'),0),coalesce(max(level) filter(where research_id='training'),0),
  coalesce(max(level) filter(where research_id='tactics'),0),coalesce(max(level) filter(where research_id='beast_lore'),0),
  coalesce(max(level) filter(where research_id='logistics'),0)
 into a,t,ta,bl,l from private.player_academy_research where user_id=p_user;
 select least(25,coalesce(sum(least(12,greatest(0,b.beast_level-1)*0.12+b.quality_level*0.55+b.skill_level*0.4+bc.base_attack*0.008)),0)),
  least(20,coalesce(sum(least(10,bc.base_reduction+b.quality_level*0.35+b.skill_level*0.25)),0)),
  least(20,coalesce(sum(least(10,b.beast_level*0.05+b.quality_level*0.5+b.skill_level*0.25)),0))
 into ba,br,bh from private.player_beast_progress b join private.beast_catalog bc on bc.beast_id=b.beast_id
 where b.user_id=p_user and ((p_leader is not null and b.assigned_hero=p_leader) or (p_leader is null and coalesce(p_heroes,'[]'::jsonb) ? b.assigned_hero));
 select least(10,
  greatest(0,coalesce((c.buildings->>'academy')::int,1)-1)*0.025+
  greatest(0,coalesce((c.buildings->>'barracks')::int,1)-1)*0.04+
  greatest(0,coalesce((c.buildings->>'archery')::int,1)-1)*0.04+
  greatest(0,coalesce((c.buildings->>'stable')::int,1)-1)*0.05+
  greatest(0,coalesce((c.buildings->>'siege_workshop')::int,1)-1)*0.05+
  greatest(0,coalesce((c.buildings->>'forge')::int,1)-1)*0.03)
 into bp from public.commanders c where c.user_id=p_user;
 ap:=least(35,ta*1.5+bl*1.25+ba+bh*0.25+bp);
 return jsonb_build_object('build_speed_pct',least(30,a*2+l*0.75),'training_speed_pct',least(30,t*2+l*0.75),
  'academy_army_pct',least(25,ta*1.5+bl*1.25),'beast_attack_pct',ba,'beast_reduction_pct',br,'beast_health_pct',bh,
  'building_army_pct',bp,'army_power_pct',ap,
  'research_levels',jsonb_build_object('construction',a,'training',t,'tactics',ta,'beast_lore',bl,'logistics',l));
end $$;

create or replace function private.get_world_players()
returns table(user_id uuid,commander_name text,kingdom_name text,level integer,stage integer,army_power integer,created_at timestamptz,tribe_name text,tribe_emblem text,shield_until timestamptz)
language sql stable security definer set search_path=public,private,pg_temp as $$
 select c.user_id,c.commander_name,c.kingdom_name,c.level,c.stage,
  round((coalesce((c.units->>'infantry')::integer,0)*12+coalesce((c.units->>'archers')::integer,0)*17+
   coalesce((c.units->>'cavalry')::integer,0)*32+coalesce((c.units->>'siege')::integer,0)*45+
   floor(coalesce((c.buildings->>'wall')::integer,1)*35*0.25))
   *(1+coalesce(t.bonus_percent,0)/100.0)
   *(1+(private.active_leader_bonus(c.active_leaders,'power')+private.hero_progress_bonus(c.user_id,c.active_leaders,'power'))/100.0)
   *(1+coalesce((private.get_commander_modifiers(c.user_id,coalesce(c.frontline_heroes,'[]'::jsonb)||coalesce(c.backline_heroes,'[]'::jsonb),null)->>'army_power_pct')::numeric,0)/100.0))::integer,
  c.created_at,t.name,t.emblem,c.peace_shield_until
 from public.commanders c left join public.tribe_members tm on tm.user_id=c.user_id left join public.tribes t on t.id=tm.tribe_id
 where auth.uid() is not null and c.user_id<>auth.uid()
  and c.server_id=(select me.server_id from public.commanders me where me.user_id=auth.uid()) and c.castle_founded
 order by c.level desc,c.xp desc,c.created_at asc limit 30;
$$;