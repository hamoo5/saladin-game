CREATE OR REPLACE FUNCTION private.resolve_campaign_battle()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare u uuid:=auth.uid(); b private.campaign_battle_sessions%rowtype; d private.campaign_stage_definitions%rowtype; p private.campaign_player_progress%rowtype; ratio numeric; elapsed integer; res text; stars integer:=0; losses integer:=0; books integer:=0; v_medals integer:=0; v_gems integer:=0; v_gold integer:=0; v_wheat integer:=0; v_wood integer:=0; forge jsonb:='{}'::jsonb; rewards jsonb;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into b from private.campaign_battle_sessions where user_id=u for update; if not found then raise exception 'لا توجد معركة نشطة'; end if;
 elapsed:=greatest(0,extract(epoch from now()-b.started_at)::int); if elapsed<3 then raise exception 'انتظر اكتمال حركة المعركة'; end if;
 if elapsed>1800 then delete from private.campaign_battle_sessions where user_id=u; raise exception 'انتهت صلاحية المعركة'; end if;
 select * into d from private.campaign_stage_definitions where stage_no=b.stage_no;
 insert into private.campaign_player_progress(user_id) values(u) on conflict do nothing;
 select * into p from private.campaign_player_progress where user_id=u for update;
 ratio:=b.army_power::numeric/greatest(1,d.required_power); res:=case when ratio>=0.82 then 'victory' else 'defeat' end;
 if res='victory' then
  losses:=greatest(0,round((1-least(1.5,ratio)/1.5)*((d.enemy_units->>'infantry')::int+(d.enemy_units->>'archers')::int+(d.enemy_units->>'cavalry')::int)*0.08)::int);
  stars:=case when ratio>=1.55 and elapsed<=35 and losses<=2 then 3 when ratio>=1.18 and elapsed<=90 and losses<=6 then 2 else 1 end;
  books:=1+((b.stage_no-1)%4); v_medals:=1+case when b.stage_no%5=0 then 2 else 0 end; v_gems:=2+((b.stage_no-1)%5);
  v_gold:=25+b.stage_no*8; v_wheat:=20+b.stage_no*6; v_wood:=15+b.stage_no*5;
  forge:=jsonb_build_object('iron',1+(b.stage_no%3),'leather',1+(b.stage_no%2),'wood',1+(b.stage_no%4));
  update public.commanders c set hero_xp_books=c.hero_xp_books+books,hero_medals=c.hero_medals+v_medals,gems=c.gems+v_gems,gold=c.gold+v_gold,wheat=c.wheat+v_wheat,wood=c.wood+v_wood,forge_materials=jsonb_build_object('iron',coalesce((c.forge_materials->>'iron')::int,0)+(forge->>'iron')::int,'leather',coalesce((c.forge_materials->>'leather')::int,0)+(forge->>'leather')::int,'wood',coalesce((c.forge_materials->>'wood')::int,0)+(forge->>'wood')::int),updated_at=now() where c.user_id=u;
  update private.campaign_player_progress set unlocked_stage=greatest(unlocked_stage,least(30,b.stage_no+1)),best_stars=jsonb_set(best_stars,array[b.stage_no::text],to_jsonb(greatest(coalesce((best_stars->>b.stage_no::text)::int,0),stars)),true),total_victories=total_victories+1,updated_at=now() where user_id=u;
 end if;
 rewards:=jsonb_build_object('hero_xp_books',books,'medals',v_medals,'gems',v_gems,'gold',v_gold,'wheat',v_wheat,'wood',v_wood,'forge_materials',forge);
 insert into private.campaign_stage_results(user_id,stage_no,result,stars,army_power,elapsed_seconds,estimated_losses,rewards) values(u,b.stage_no,res,stars,b.army_power,elapsed,losses,rewards);
 delete from private.campaign_battle_sessions where user_id=u;
 return jsonb_build_object('result',res,'stage_no',b.stage_no,'stars',stars,'army_power',b.army_power,'required_power',d.required_power,'elapsed_seconds',elapsed,'estimated_losses',losses,'rewards',rewards,'unlocked_stage',case when res='victory' then least(30,greatest(p.unlocked_stage,b.stage_no+1)) else p.unlocked_stage end);
end $function$

revoke all on function private.get_campaign_state(),private.begin_campaign_battle(integer,jsonb,jsonb,jsonb),private.resolve_campaign_battle(),private.claim_campaign_loot() from public,anon,authenticated;
grant execute on function private.get_campaign_state(),private.begin_campaign_battle(integer,jsonb,jsonb,jsonb),private.resolve_campaign_battle(),private.claim_campaign_loot() to authenticated;
revoke all on function public.get_campaign_state(),public.begin_campaign_battle(integer,jsonb,jsonb,jsonb),public.resolve_campaign_battle(),public.claim_campaign_loot() from public,anon;
grant execute on function public.get_campaign_state(),public.begin_campaign_battle(integer,jsonb,jsonb,jsonb),public.resolve_campaign_battle(),public.claim_campaign_loot() to authenticated;