CREATE OR REPLACE FUNCTION private.resolve_campaign_battle()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare u uuid:=auth.uid();b private.campaign_battle_sessions%rowtype;d private.campaign_stage_definitions%rowtype;p private.campaign_player_progress%rowtype;
ratio numeric;effective_power numeric;effective_required numeric;elapsed integer;res text;stars integer:=0;losses integer:=0;books integer:=0;
v_medals integer:=0;v_gems integer:=0;v_gold integer:=0;v_wheat integer:=0;v_wood integer:=0;forge jsonb:='{}'::jsonb;
rewards jsonb;skill_effects jsonb;expansion jsonb;v_capacity integer:=0;v_scrolls integer:=0;shard_gain integer:=0;shard_rewards jsonb:='{}'::jsonb;v_hero_id text;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة';end if;
 select * into b from private.campaign_battle_sessions where user_id=u for update;if not found then raise exception 'لا توجد معركة نشطة';end if;
 elapsed:=greatest(0,extract(epoch from now()-b.started_at)::int);
 if elapsed<3 then raise exception 'انتظر اكتمال حركة المعركة';end if;
 if elapsed>1800 then delete from private.campaign_battle_sessions where user_id=u;return jsonb_build_object('result','expired','stage_no',b.stage_no,'stars',0,'rewards','{}'::jsonb);end if;
 select * into d from private.campaign_stage_definitions where stage_no=b.stage_no;
 insert into private.campaign_player_progress(user_id) values(u) on conflict do nothing;select * into p from private.campaign_player_progress where user_id=u for update;
 effective_power:=b.army_power*(1+coalesce(b.skill_attack_bonus,0)+coalesce(b.skill_support_bonus,0)*0.5+coalesce(b.tactical_control_bonus,0));
 effective_required:=d.required_power*(1-least(0.35,coalesce(b.skill_defense_bonus,0)));
 ratio:=effective_power/greatest(1,effective_required);res:=case when ratio>=0.82 then 'victory' else 'defeat' end;
 if res='victory' then
  losses:=greatest(0,round((1-least(1.5,ratio)/1.5)*((d.enemy_units->>'infantry')::int+(d.enemy_units->>'archers')::int+(d.enemy_units->>'cavalry')::int)*0.08*greatest(0.45,1-coalesce(b.skill_defense_bonus,0)-coalesce(b.skill_support_bonus,0)*0.5))::int);
  stars:=case when ratio>=1.55 and elapsed<=35 and losses<=2 then 3 when ratio>=1.18 and elapsed<=90 and losses<=6 then 2 else 1 end;
  books:=1+((b.stage_no-1)%4);v_medals:=1+case when b.stage_no%5=0 then 2 else 0 end;v_gems:=2+((b.stage_no-1)%5);
  v_gold:=25+b.stage_no*8;v_wheat:=20+b.stage_no*6;v_wood:=15+b.stage_no*5;
  forge:=jsonb_build_object('iron',1+(b.stage_no%3),'leather',1+(b.stage_no%2),'wood',1+(b.stage_no%4));
  shard_gain:=2+case when stars=3 then 1 else 0 end;
  v_capacity:=2;v_scrolls:=1;expansion:=jsonb_build_object('empire_level_gain',1,'resource_capacity_bonus_gain',v_capacity,'scroll_chests_gain',v_scrolls,'stage_no',b.stage_no);
  update public.commanders c set hero_xp_books=coalesce(c.hero_xp_books,0)+books,hero_medals=c.hero_medals+v_medals,gems=c.gems+v_gems,gold=c.gold+v_gold,wheat=c.wheat+v_wheat,wood=c.wood+v_wood,
   forge_materials=jsonb_build_object('iron',coalesce((c.forge_materials->>'iron')::int,0)+(forge->>'iron')::int,'leather',coalesce((c.forge_materials->>'leather')::int,0)+(forge->>'leather')::int,'wood',coalesce((c.forge_materials->>'wood')::int,0)+(forge->>'wood')::int),
   campaign_capacity_bonus=c.campaign_capacity_bonus+v_capacity,campaign_scroll_chests=c.campaign_scroll_chests+v_scrolls,updated_at=now() where c.user_id=u;
  for v_hero_id in select value from jsonb_array_elements_text(coalesce(b.frontline_heroes,'[]'::jsonb)||coalesce(b.backline_heroes,'[]'::jsonb)) loop
   update public.commanders set hero_shards=jsonb_set(coalesce(hero_shards,'{}'::jsonb),array[v_hero_id],to_jsonb(coalesce((hero_shards->>v_hero_id)::int,0)+shard_gain),true) where user_id=u;
   shard_rewards:=jsonb_set(shard_rewards,array[v_hero_id],to_jsonb(shard_gain),true);
  end loop;
  update private.campaign_player_progress set unlocked_stage=greatest(unlocked_stage,least(30,b.stage_no+1)),best_stars=jsonb_set(best_stars,array[b.stage_no::text],to_jsonb(greatest(coalesce((best_stars->>b.stage_no::text)::int,0),stars)),true),
   total_victories=total_victories+1,empire_level=empire_level+1,resource_capacity_bonus=resource_capacity_bonus+v_capacity,scroll_chests=scroll_chests+v_scrolls,updated_at=now() where user_id=u;
 else expansion:=jsonb_build_object('empire_level_gain',0,'resource_capacity_bonus_gain',0,'scroll_chests_gain',0,'stage_no',b.stage_no);end if;
 rewards:=jsonb_build_object('hero_xp_books',books,'medals',v_medals,'gems',v_gems,'gold',v_gold,'wheat',v_wheat,'wood',v_wood,'forge_materials',forge,'hero_shards',shard_rewards,'expansion',expansion);
 skill_effects:=jsonb_build_object('heroes',coalesce(b.activated_hero_skills,'[]'::jsonb),'attack_bonus',coalesce(b.skill_attack_bonus,0),'defense_bonus',coalesce(b.skill_defense_bonus,0),'support_bonus',coalesce(b.skill_support_bonus,0),'tactical_bonus',coalesce(b.tactical_control_bonus,0),'tactical_orders',coalesce(b.tactical_orders,'[]'::jsonb),'effective_army_power',round(effective_power),'effective_required_power',round(effective_required));
 insert into private.campaign_stage_results(user_id,stage_no,result,stars,army_power,elapsed_seconds,estimated_losses,rewards,skill_effects)
 values(u,b.stage_no,res,stars,round(effective_power)::int,elapsed,losses,rewards,skill_effects);delete from private.campaign_battle_sessions where user_id=u;
 return jsonb_build_object('result',res,'stage_no',b.stage_no,'stars',stars,'army_power',round(effective_power)::int,'base_army_power',b.army_power,'required_power',round(effective_required)::int,
 'elapsed_seconds',elapsed,'estimated_losses',losses,'rewards',rewards,'skill_effects',skill_effects,'expansion',expansion,
 'unlocked_stage',case when res='victory' then least(30,greatest(p.unlocked_stage,b.stage_no+1)) else p.unlocked_stage end);
end $function$
;
