CREATE OR REPLACE FUNCTION private.attack_crusader_patrol(p_location_id uuid, p_leader_id text, p_units jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare u uuid:=auth.uid();c public.commanders%rowtype;l public.world_locations%rowtype;inf int;arc int;cav int;total int;power int;enemy int;won boolean;loss numeric;
 wi int;wa int;wc int;ki int;ka int;kc int;si int;sa int;sc int;cap int;room int;loot jsonb:='{}'::jsonb;xp_gain int;mods jsonb;bonus int;today text;q text;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة';end if;
 select * into c from public.commanders where user_id=u for update;if not found then raise exception 'أنشئ مملكتك أولاً';end if;
 select * into l from public.world_locations where id=p_location_id for update;
 if not found or l.location_type not in ('bandit','crusader_patrol') then raise exception 'هذه ليست دورية صليبية متاحة';end if;
 if l.available_at>now() or l.occupied_until>now() then raise exception 'الدورية تتعافى أو تقاتل حالياً';end if;
 if coalesce((c.leaders->>p_leader_id)::int,0)<=0 then raise exception 'اختر قائداً تمتلكه';end if;
 inf:=greatest(0,coalesce((p_units->>'infantry')::int,0));arc:=greatest(0,coalesce((p_units->>'archers')::int,0));cav:=greatest(0,coalesce((p_units->>'cavalry')::int,0));total:=inf+arc+cav;
 if total=0 or inf>coalesce((c.units->>'infantry')::int,0) or arc>coalesce((c.units->>'archers')::int,0) or cav>coalesce((c.units->>'cavalry')::int,0) then raise exception 'تشكيلة الجنود غير صالحة';end if;
 if total>(case p_leader_id when 'saladin' then 500 when 'taqi' then 650 when 'qarq' then 550 when 'lu_lu' then 600 when 'asad_al_din' then 700 when 'saif_al_din' then 650 when 'imad_al_din' then 600 when 'muin_al_din' then 550 when 'izz_al_din_isa' then 620 when 'khalid_ibn_al_walid' then 700 when 'saif_al_din_qutuz' then 650 when 'al_zahir_baybars' then 700 when 'nur_al_din_zengi' then 650 else 300 end) then raise exception 'تجاوزت سعة هذا القائد';end if;
 mods:=private.get_commander_modifiers(u,'[]'::jsonb,p_leader_id);
 bonus:=private.active_leader_bonus(c.active_leaders,'attack')+private.hero_progress_bonus(u,coalesce(c.active_leaders,'[]'::jsonb),'attack')+
 case when coalesce(c.active_leaders,'[]'::jsonb) ? p_leader_id then 0 else private.hero_progress_bonus(u,jsonb_build_array(p_leader_id),'attack') end+
 case p_leader_id when 'saladin' then 10 when 'taqi' then 12 when 'qarq' then 5 when 'lu_lu' then 8 when 'asad_al_din' then 15 when 'saif_al_din' then 12 when 'imad_al_din' then 10 when 'muin_al_din' then 7 when 'izz_al_din_isa' then 12 when 'khalid_ibn_al_walid' then 15 when 'saif_al_din_qutuz' then 12 when 'al_zahir_baybars' then 14 when 'nur_al_din_zengi' then 9 else 0 end;
 power:=round((inf*12+arc*17+cav*32)*(1+bonus/100.0)*(1+coalesce((mods->>'army_power_pct')::numeric,0)/100.0))::int;
 enemy:=greatest(1,l.enemy_power);won:=power>=enemy;
 loss:=case when won then 0.08 else 0.22 end;
 loss:=greatest(0.02,loss*(1-least(20,coalesce((mods->>'beast_reduction_pct')::numeric,0))/100.0));
 wi:=ceil(inf*loss)::int;wa:=ceil(arc*loss)::int;wc:=ceil(cav*loss)::int;
 cap:=coalesce((c.buildings->>'hospital')::int,1)*100;
 room:=greatest(0,cap-coalesce((c.wounded->>'infantry')::int,0)-coalesce((c.wounded->>'archers')::int,0)-coalesce((c.wounded->>'cavalry')::int,0));
 ki:=greatest(0,wi-room);room:=greatest(0,room-wi);ka:=greatest(0,wa-room);room:=greatest(0,room-wa);kc:=greatest(0,wc-room);
 wi:=wi-ki;wa:=wa-ka;wc:=wc-kc;si:=inf-wi-ki;sa:=arc-wa-ka;sc:=cav-wc-kc;
 xp_gain:=case when won then 55*l.level else 18*l.level end;
 if won then loot:=jsonb_build_object('gold',60*l.level,'wheat',35*l.level,'wood',25*l.level);end if;
 update public.commanders set units=jsonb_build_object('infantry',coalesce((units->>'infantry')::int,0)-inf+si,'archers',coalesce((units->>'archers')::int,0)-arc+sa,'cavalry',coalesce((units->>'cavalry')::int,0)-cav+sc,'siege',coalesce((units->>'siege')::int,0)),
 wounded=jsonb_build_object('infantry',coalesce((wounded->>'infantry')::int,0)+wi,'archers',coalesce((wounded->>'archers')::int,0)+wa,'cavalry',coalesce((wounded->>'cavalry')::int,0)+wc),
 gold=gold+coalesce((loot->>'gold')::int,0),wheat=wheat+coalesce((loot->>'wheat')::int,0),wood=wood+coalesce((loot->>'wood')::int,0),xp=xp+xp_gain,updated_at=now() where user_id=u;
 insert into public.battle_reports(attacker_id,defender_id,battle_type,attacker_name,defender_name,result,attacker_power,defender_power,loot,attacker_casualties,defender_casualties)
 values(u,null,'crusader_patrol',c.commander_name,l.name,case when won then 'victory' else 'defeat' end,power,enemy,loot,
 jsonb_build_object('killed',ki+ka+kc,'injured',wi+wa+wc,'survivors',si+sa+sc,'infantry',jsonb_build_object('killed',ki,'injured',wi,'survivors',si),'archers',jsonb_build_object('killed',ka,'injured',wa,'survivors',sa),'cavalry',jsonb_build_object('killed',kc,'injured',wc,'survivors',sc)),'{}'::jsonb);
 update public.world_locations set available_at=now()+interval '10 minutes',occupied_by=null,occupied_until=null where id=l.id;
 today:=to_char(now() at time zone 'utc','YYYY-MM-DD');q:=to_char(now() at time zone 'utc','YYYY')||'-Q'||extract(quarter from now() at time zone 'utc')::int;
 insert into public.game_mission_progress(user_id,period_type,period_key) values(u,'daily',today),(u,'season',q) on conflict do nothing;
 update public.game_mission_progress set progress=jsonb_set(progress,'{battles}',to_jsonb(coalesce((progress->>'battles')::int,0)+1),true),updated_at=now()
 where user_id=u and ((period_type='daily' and period_key=today) or (period_type='season' and period_key=q));
 if won then update public.game_mission_progress set progress=jsonb_set(progress,'{wins}',to_jsonb(coalesce((progress->>'wins')::int,0)+1),true),updated_at=now() where user_id=u and period_type='season' and period_key=q;end if;
 return jsonb_build_object('won',won,'patrol_name',l.name,'level',l.level,'army_power',power,'enemy_power',enemy,'loot',loot,'xp',xp_gain,'wounded',jsonb_build_object('infantry',wi,'archers',wa,'cavalry',wc),'killed',ki+ka+kc,'survivors',jsonb_build_object('infantry',si,'archers',sa,'cavalry',sc),'hospital_capacity',cap,'modifiers',mods);
end $function$
;
CREATE OR REPLACE FUNCTION private.hero_progress_bonus(p_user_id uuid, p_lineup jsonb, p_mode text)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
 select coalesce(sum(
   greatest(0,coalesce(h.hero_level,1)-1)/5
   +greatest(0,coalesce(h.star_level,1)-1)*2
   +greatest(0,coalesce((h.skill_levels->>'1')::int,1)-1)
   +greatest(0,coalesce((h.skill_levels->>'2')::int,1)-1)
   +greatest(0,coalesce((h.skill_levels->>'3')::int,1)-1)
   +floor(coalesce((select sum((coalesce((e.stats->>'attack')::int,0)+coalesce((e.stats->>'defense')::int,0)+coalesce((e.stats->>'health')::int,0)/10.0)*e.level) from private.player_hero_equipment e where e.user_id=p_user_id and e.equipped_hero_id=h.hero_id),0)/20)::int
 ),0)::int
 from public.player_hero_progress h
 where h.user_id=p_user_id and coalesce(p_lineup,'[]'::jsonb) ? h.hero_id;
$function$
;
