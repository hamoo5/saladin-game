alter table public.commanders add column if not exists hero_shards jsonb not null default '{}'::jsonb;
CREATE OR REPLACE FUNCTION public.get_hero_roster()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
declare u uuid:=auth.uid(); c public.commanders%rowtype; result jsonb;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into c from public.commanders where user_id=u;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 select jsonb_agg(jsonb_build_object(
   'hero_id',v.hero_id,'name',v.hero_name,'role',v.hero_role,'description',v.hero_desc,
   'category',v.hero_category,'owned',coalesce((c.leaders->>v.hero_id)::int,0)>0,
   'level',coalesce(h.hero_level,1),'star',coalesce(h.star_level,1),
   'skills',coalesce(h.skill_levels,'{"1":1,"2":1,"3":1}'::jsonb),
   'equipment',coalesce(eq.items,'[]'::jsonb),
   'power',round((100+coalesce(h.hero_level,1)*18+coalesce(h.star_level,1)*75+
     (select coalesce(sum(value::int),0)*22 from jsonb_each_text(coalesce(h.skill_levels,'{"1":1,"2":1,"3":1}'::jsonb)))+
     coalesce(eq.power_bonus,0))*(1+coalesce(h.star_level,1)*0.08))::int,
   'medals',c.hero_medals,'shards',coalesce((c.hero_shards->>v.hero_id)::int,0),'shard_cost',coalesce(h.star_level,1)*10,'talent_points',coalesce(h.talent_points,0),'talents',coalesce(h.talents,'{}'::jsonb)
 ) order by v.sort_order) into result
 from (values
  ('saladin','صلاح الدين الأيوبي','القائد الأعلى','قيادة متوازنة وهجوم مضاد','front',1),
  ('muzaffar_al_din','مظفر الدين','الدفاع','ثبات الحامية ورفع دفاع الصف الأمامي','front',2),
  ('asad_al_din','أسد الدين شيركوه','الهجوم','قائد ميداني وخبير في الهجوم وتعزيز ضرر الصف الأمامي','front',3),
  ('imad_al_din','عماد الدين','الدفاع','تقوية الصف الأمامي وتقليل الخسائر','front',4),
  ('izz_al_din_isa','عز الدين عيسى بن مالك','الرماة','دقة الرماة وتعزيز الصف الخلفي','ranged',5),
  ('saif_al_din','سيف الدين','الفرسان','سرعة المسيرة وقوة سلاح الفرسان','front',6),
  ('sit_al_mulk','ست الملك','القيادة','دعم القيادة ورفع ثبات الجيش','ranged',7),
  ('al_qadi_al_fadil','القاضي الفاضل','الإمداد','رفع كفاءة الموارد والإمدادات','ranged',8),
  ('isma_din','عصمة الدين','الدفاع','تعزيز التحصينات وتقليل ضرر العدو','front',9),
  ('muin_al_din','معين الدين','الإمداد','رفع غنائم الموارد وكفاءة الجيش','ranged',10),
  ('turanshah','توران شاه','الفرسان','تعزيز اندفاع الفرسان ومطاردة العدو','front',11),
  ('shah_shahin','شاه شاهين','القتال','قيادة هجومية متوازنة','front',12),
  ('usama_ibn_munqidh','أسامة بن منقذ','الرماة','خبرة ميدانية ودقة الرماة','ranged',13),
  ('kamal_al_din','كمال الدين','الإمداد','تنظيم الجيش والإمدادات','ranged',14),
  ('taqi','تقي الدين','الفرسان','المناورة وتسريع الرحلة وقوة الفيلق','front',15),
  ('farrokh_shah','فروخ شاه','الفرسان','قوة الصدمة والاندفاع','front',16),
  ('shihab_al_din','شهاب الدين','الحصار','تعزيز آلات الحصار وكفاءة جمع الموارد','siege',17),
  ('al_idrisi','الإدريسي','الاستطلاع','تحسين الاستطلاع وكشف المواقع','siege',18),
  ('qarq','قراقوش','الحصار','مهندس الحصون وآلات الحصار','siege',19),
  ('lu_lu','حسام الدين لؤلؤ','الأسطول','قائد الأسطول والإمداد','siege',20),
 ('khalid_ibn_al_walid','خالد بن الوليد','القيادة والهجوم','سيف الله المسلول وقائد الفرسان والهجوم الخاطف','front',21),
 ('saif_al_din_qutuz','سيف الدين قطز','القيادة والدفاع','قائد حاسم في مواجهة الغزو وحماية الصفوف','front',22),
 ('al_zahir_baybars','الظاهر بيبرس','الهجوم والفرسان','قائد الفرسان والمناورة والهجوم المضاد','front',23),
 ('nur_al_din_zengi','نور الدين زنكي','القيادة والدعم','موحد الجبهة ومؤسس قواعد الإمداد والتحالف','ranged',24)
 ) as v(hero_id,hero_name,hero_role,hero_desc,hero_category,sort_order)
 left join public.player_hero_progress h on h.user_id=u and h.hero_id=v.hero_id
 left join lateral (
   select jsonb_agg(jsonb_build_object('id',e.id,'slot',e.slot,'rarity',e.rarity,'level',e.level,'stats',e.stats) order by e.slot) items,
    coalesce(sum((coalesce((e.stats->>'attack')::int,0)+coalesce((e.stats->>'defense')::int,0)+coalesce((e.stats->>'health')::int,0)/10.0)*e.level),0)::numeric power_bonus
   from private.player_hero_equipment e where e.user_id=u and e.equipped_hero_id=v.hero_id
 ) eq on true;
 return jsonb_build_object('heroes',coalesce(result,'[]'::jsonb),'medals',c.hero_medals,'gems',c.gems,'hero_xp_books',coalesce(c.hero_xp_books,0),'hero_shards',coalesce(c.hero_shards,'{}'::jsonb),
   'frontline',c.frontline_heroes,'backline',c.backline_heroes,'defense',c.defense_heroes,
   'reserve',coalesce(c.units,'{}'::jsonb));
end $function$
;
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
CREATE OR REPLACE FUNCTION public.upgrade_hero(p_hero_id text, p_track text, p_skill integer DEFAULT 1)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
declare u uuid:=auth.uid();c public.commanders%rowtype;h public.player_hero_progress%rowtype;v_cost integer;v_level integer;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة';end if;
 select * into c from public.commanders where user_id=u for update;
 if not found or coalesce((c.leaders->>p_hero_id)::int,0)<=0 then raise exception 'يجب تجنيد البطل أولاً';end if;
 insert into public.player_hero_progress(user_id,hero_id) values(u,p_hero_id) on conflict do nothing;
 select * into h from public.player_hero_progress where user_id=u and hero_id=p_hero_id for update;
 if p_track='level' then
  if h.hero_level>=100 then raise exception 'وصل البطل إلى الحد الأقصى للمستوى';end if;
  v_cost:=h.hero_level*2;
  if coalesce(c.hero_xp_books,0)<v_cost then raise exception 'كتب الخبرة غير كافية. المطلوب % كتاباً',v_cost;end if;
  update public.player_hero_progress set hero_level=hero_level+1,talent_points=talent_points+case when hero_level%5=4 then 1 else 0 end,updated_at=now() where user_id=u and hero_id=p_hero_id;
  update public.commanders set hero_xp_books=coalesce(hero_xp_books,0)-v_cost where user_id=u;
 elsif p_track='star' then
  if h.star_level>=20 then raise exception 'وصل البطل إلى الحد الأقصى للنجوم';end if;
  v_cost:=h.star_level*10;
  if coalesce((c.hero_shards->>p_hero_id)::int,0)<v_cost then raise exception 'شظايا هذا البطل غير كافية. المطلوب % شظية',v_cost;end if;
  update public.player_hero_progress set star_level=star_level+1,updated_at=now() where user_id=u and hero_id=p_hero_id;
  update public.commanders set hero_shards=jsonb_set(coalesce(hero_shards,'{}'::jsonb),array[p_hero_id],to_jsonb(coalesce((hero_shards->>p_hero_id)::int,0)-v_cost),true) where user_id=u;
 elsif p_track='skill' then
  if p_skill not between 1 and 3 then raise exception 'المهارة غير صالحة';end if;
  v_level:=coalesce((h.skill_levels->>p_skill::text)::int,1);
  if v_level>=20 then raise exception 'وصلت المهارة إلى الحد الأقصى';end if;
  v_cost:=v_level*3;
  if coalesce(c.hero_medals,0)<v_cost then raise exception 'الميداليات غير كافية. المطلوب %',v_cost;end if;
  update public.player_hero_progress set skill_levels=jsonb_set(skill_levels,array[p_skill::text],to_jsonb(v_level+1),true),updated_at=now() where user_id=u and hero_id=p_hero_id;
  update public.commanders set hero_medals=hero_medals-v_cost where user_id=u;
 else raise exception 'نوع التطوير غير معروف';end if;
 return public.get_hero_roster();
end $function$
;
