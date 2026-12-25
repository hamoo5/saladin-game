alter table private.campaign_battle_sessions add column if not exists activated_hero_skills jsonb not null default '[]'::jsonb, add column if not exists skill_attack_bonus numeric not null default 0, add column if not exists skill_defense_bonus numeric not null default 0, add column if not exists skill_support_bonus numeric not null default 0;
alter table private.campaign_stage_results add column if not exists skill_effects jsonb not null default '[]'::jsonb;
create or replace function private.activate_campaign_hero_skill(p_hero_id text) returns jsonb language plpgsql security definer set search_path='' as $function$
declare u uuid:=auth.uid(); b private.campaign_battle_sessions%rowtype; h public.player_hero_progress%rowtype; effect text; skill_level integer; attack_add numeric:=0; defense_add numeric:=0; support_add numeric:=0;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 if p_hero_id is null or length(p_hero_id)>64 then raise exception 'البطل غير صالح'; end if;
 select * into b from private.campaign_battle_sessions where user_id=u for update;
 if not found then raise exception 'لا توجد معركة حملة نشطة'; end if;
 if extract(epoch from now()-b.started_at)<3.5 then raise exception 'طاقة البطل لم تكتمل بعد'; end if;
 if extract(epoch from now()-b.started_at)>1800 then raise exception 'انتهت صلاحية المعركة'; end if;
 if not ((coalesce(b.frontline_heroes,'[]'::jsonb)||coalesce(b.backline_heroes,'[]'::jsonb)) ? p_hero_id) then raise exception 'هذا البطل ليس ضمن تشكيلة المعركة'; end if;
 if coalesce(b.activated_hero_skills,'[]'::jsonb) ? p_hero_id then raise exception 'استخدم هذا البطل مهارته بالفعل'; end if;
 if not exists(select 1 from public.commanders c where c.user_id=u and coalesce((c.leaders->>p_hero_id)::int,0)>0) then raise exception 'البطل غير مملوك لحسابك'; end if;
 insert into public.player_hero_progress(user_id,hero_id) values(u,p_hero_id) on conflict(user_id,hero_id) do nothing;
 select * into h from public.player_hero_progress where user_id=u and hero_id=p_hero_id for update;
 skill_level:=greatest(1,coalesce((h.skill_levels->>'1')::int,1),coalesce((h.skill_levels->>'2')::int,1),coalesce((h.skill_levels->>'3')::int,1));
 effect:=case when p_hero_id in ('asad_al_din','turanshah','farrokh_shah','shah_shahin','saif_al_din','taqi','saladin') then 'strike' when p_hero_id in ('muzaffar_al_din','imad_al_din','isma_din') then 'shield' else 'support' end;
 if effect='strike' then attack_add:=least(0.18,0.10+skill_level*0.008); elsif effect='shield' then defense_add:=least(0.20,0.12+skill_level*0.008); else support_add:=least(0.16,0.08+skill_level*0.008); end if;
 update private.campaign_battle_sessions set activated_hero_skills=coalesce(activated_hero_skills,'[]'::jsonb)||jsonb_build_array(p_hero_id),skill_attack_bonus=least(0.55,skill_attack_bonus+attack_add),skill_defense_bonus=least(0.55,skill_defense_bonus+defense_add),skill_support_bonus=least(0.45,skill_support_bonus+support_add) where user_id=u;
 return jsonb_build_object('success',true,'hero_id',p_hero_id,'effect_type',effect,'attack_bonus',attack_add,'defense_bonus',defense_add,'support_bonus',support_add,'skill_level',skill_level);
end $function$;
create or replace function private.resolve_campaign_battle() returns jsonb language plpgsql security definer set search_path='' as $function$
declare u uuid:=auth.uid(); b private.campaign_battle_sessions%rowtype; d private.campaign_stage_definitions%rowtype; p private.campaign_player_progress%rowtype; ratio numeric; effective_power numeric; effective_required numeric; elapsed integer; res text; stars integer:=0; losses integer:=0; books integer:=0; v_medals integer:=0; v_gems integer:=0; v_gold integer:=0; v_wheat integer:=0; v_wood integer:=0; forge jsonb:='{}'::jsonb; rewards jsonb; skill_effects jsonb;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into b from private.campaign_battle_sessions where user_id=u for update; if not found then raise exception 'لا توجد معركة نشطة'; end if;
 elapsed:=greatest(0,extract(epoch from now()-b.started_at)::int); if elapsed<3 then raise exception 'انتظر اكتمال حركة المعركة'; end if;
 if elapsed>1800 then delete from private.campaign_battle_sessions where user_id=u; return jsonb_build_object('result','expired','stage_no',b.stage_no,'stars',0,'rewards','{}'::jsonb); end if;
 select * into d from private.campaign_stage_definitions where stage_no=b.stage_no;
 insert into private.campaign_player_progress(user_id) values(u) on conflict do nothing; select * into p from private.campaign_player_progress where user_id=u for update;
 effective_power:=b.army_power*(1+coalesce(b.skill_attack_bonus,0)+coalesce(b.skill_support_bonus,0)*0.5);
 effective_required:=d.required_power*(1-least(0.35,coalesce(b.skill_defense_bonus,0)));
 ratio:=effective_power/greatest(1,effective_required); res:=case when ratio>=0.82 then 'victory' else 'defeat' end;
 if res='victory' then
  losses:=greatest(0,round((1-least(1.5,ratio)/1.5)*((d.enemy_units->>'infantry')::int+(d.enemy_units->>'archers')::int+(d.enemy_units->>'cavalry')::int)*0.08*greatest(0.45,1-coalesce(b.skill_defense_bonus,0)-coalesce(b.skill_support_bonus,0)*0.5))::int);
  stars:=case when ratio>=1.55 and elapsed<=35 and losses<=2 then 3 when ratio>=1.18 and elapsed<=90 and losses<=6 then 2 else 1 end;
  books:=1+((b.stage_no-1)%4); v_medals:=1+case when b.stage_no%5=0 then 2 else 0 end; v_gems:=2+((b.stage_no-1)%5);
  v_gold:=25+b.stage_no*8; v_wheat:=20+b.stage_no*6; v_wood:=15+b.stage_no*5;
  forge:=jsonb_build_object('iron',1+(b.stage_no%3),'leather',1+(b.stage_no%2),'wood',1+(b.stage_no%4));
  update public.commanders c set hero_xp_books=c.hero_xp_books+books,hero_medals=c.hero_medals+v_medals,gems=c.gems+v_gems,gold=c.gold+v_gold,wheat=c.wheat+v_wheat,wood=c.wood+v_wood,forge_materials=jsonb_build_object('iron',coalesce((c.forge_materials->>'iron')::int,0)+(forge->>'iron')::int,'leather',coalesce((c.forge_materials->>'leather')::int,0)+(forge->>'leather')::int,'wood',coalesce((c.forge_materials->>'wood')::int,0)+(forge->>'wood')::int),updated_at=now() where c.user_id=u;
  update private.campaign_player_progress set unlocked_stage=greatest(unlocked_stage,least(30,b.stage_no+1)),best_stars=jsonb_set(best_stars,array[b.stage_no::text],to_jsonb(greatest(coalesce((best_stars->>b.stage_no::text)::int,0),stars)),true),total_victories=total_victories+1,updated_at=now() where user_id=u;
 end if;
 rewards:=jsonb_build_object('hero_xp_books',books,'medals',v_medals,'gems',v_gems,'gold',v_gold,'wheat',v_wheat,'wood',v_wood,'forge_materials',forge);
 skill_effects:=jsonb_build_object('heroes',coalesce(b.activated_hero_skills,'[]'::jsonb),'attack_bonus',coalesce(b.skill_attack_bonus,0),'defense_bonus',coalesce(b.skill_defense_bonus,0),'support_bonus',coalesce(b.skill_support_bonus,0),'effective_army_power',round(effective_power),'effective_required_power',round(effective_required));
 insert into private.campaign_stage_results(user_id,stage_no,result,stars,army_power,elapsed_seconds,estimated_losses,rewards,skill_effects) values(u,b.stage_no,res,stars,round(effective_power)::int,elapsed,losses,rewards,skill_effects);
 delete from private.campaign_battle_sessions where user_id=u;
 return jsonb_build_object('result',res,'stage_no',b.stage_no,'stars',stars,'army_power',round(effective_power)::int,'base_army_power',b.army_power,'required_power',round(effective_required)::int,'elapsed_seconds',elapsed,'estimated_losses',losses,'rewards',rewards,'skill_effects',skill_effects,'unlocked_stage',case when res='victory' then least(30,greatest(p.unlocked_stage,b.stage_no+1)) else p.unlocked_stage end);
end $function$;
create or replace function public.activate_campaign_hero_skill(p_hero_id text) returns jsonb language sql set search_path='' as $function$ select private.activate_campaign_hero_skill(p_hero_id); $function$;
revoke all on function private.activate_campaign_hero_skill(text) from public,anon,authenticated;
revoke all on function private.resolve_campaign_battle() from public,anon,authenticated;
grant execute on function private.activate_campaign_hero_skill(text) to authenticated;
grant execute on function private.resolve_campaign_battle() to authenticated;
revoke all on function public.activate_campaign_hero_skill(text) from public,anon;
grant execute on function public.activate_campaign_hero_skill(text) to authenticated;
