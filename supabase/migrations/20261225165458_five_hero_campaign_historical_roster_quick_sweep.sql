CREATE OR REPLACE FUNCTION private.begin_campaign_battle(p_stage_no integer, p_units jsonb, p_front jsonb DEFAULT '[]'::jsonb, p_back jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare u uuid:=auth.uid(); c public.commanders%rowtype; d private.campaign_stage_definitions%rowtype; p private.campaign_player_progress%rowtype; ids jsonb; hp integer:=0; up integer; ap integer;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 if jsonb_typeof(coalesce(p_units,'{}'::jsonb))<>'object' or jsonb_typeof(coalesce(p_front,'[]'::jsonb))<>'array' or jsonb_typeof(coalesce(p_back,'[]'::jsonb))<>'array' then raise exception 'التشكيلة غير صالحة'; end if;
 if jsonb_array_length(coalesce(p_front,'[]'::jsonb))>3 or jsonb_array_length(coalesce(p_back,'[]'::jsonb))>2 then raise exception 'الصف الأمامي يستوعب 3 أبطال والخلفي بطلين'; end if;
 ids:=coalesce(p_front,'[]'::jsonb)||coalesce(p_back,'[]'::jsonb);
 if (select count(*) from jsonb_array_elements_text(ids))<>(select count(distinct value) from jsonb_array_elements_text(ids)) then raise exception 'لا يمكن تكرار البطل'; end if;
 select * into c from public.commanders where user_id=u for update; if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 if exists(select 1 from private.campaign_battle_sessions where user_id=u) then raise exception 'هناك معركة حملة قيد التنفيذ بالفعل'; end if;
 insert into private.campaign_player_progress(user_id) values(u) on conflict do nothing;
 select * into p from private.campaign_player_progress where user_id=u for update;
 select * into d from private.campaign_stage_definitions where stage_no=p_stage_no;
 if not found then raise exception 'المرحلة غير موجودة'; end if;
 if p_stage_no>p.unlocked_stage then raise exception 'أكمل المرحلة السابقة أولاً'; end if;
 if exists(select 1 from jsonb_array_elements_text(ids) x where coalesce((c.leaders->>x.value)::int,0)<=0) then raise exception 'اختر أبطالاً تم تجنيدهم فقط'; end if;
 if coalesce((p_units->>'infantry')::int,0)<0 or coalesce((p_units->>'archers')::int,0)<0 or coalesce((p_units->>'cavalry')::int,0)<0 or coalesce((p_units->>'siege')::int,0)<0 then raise exception 'أعداد الجنود غير صالحة'; end if;
 if coalesce((p_units->>'infantry')::int,0)>coalesce((c.units->>'infantry')::int,0) or coalesce((p_units->>'archers')::int,0)>coalesce((c.units->>'archers')::int,0) or coalesce((p_units->>'cavalry')::int,0)>coalesce((c.units->>'cavalry')::int,0) or coalesce((p_units->>'siege')::int,0)>coalesce((c.units->>'siege')::int,0) then raise exception 'عدد الجنود أكبر من جيشك المتاح'; end if;
 if coalesce((p_units->>'infantry')::int,0)+coalesce((p_units->>'archers')::int,0)+coalesce((p_units->>'cavalry')::int,0)+coalesce((p_units->>'siege')::int,0)=0 then raise exception 'اختر جنوداً أولاً'; end if;
 select coalesce(sum(round((100+h.hero_level*18+h.star_level*75+(select coalesce(sum(value::int),0)*22 from jsonb_each_text(h.skill_levels))+coalesce((select sum((coalesce((e.stats->>'attack')::int,0)+coalesce((e.stats->>'defense')::int,0)+coalesce((e.stats->>'health')::int,0)/10.0)*e.level) from private.player_hero_equipment e where e.user_id=u and e.equipped_hero_id=h.hero_id),0))*(1+h.star_level*0.08))::int),0) into hp from public.player_hero_progress h where h.user_id=u and h.hero_id in (select value from jsonb_array_elements_text(ids));
 up:=coalesce((p_units->>'infantry')::int,0)*12+coalesce((p_units->>'archers')::int,0)*17+coalesce((p_units->>'cavalry')::int,0)*32+coalesce((p_units->>'siege')::int,0)*45;
 ap:=up+round(hp*0.55)::int+jsonb_array_length(coalesce(p_front,'[]'::jsonb))*90+jsonb_array_length(coalesce(p_back,'[]'::jsonb))*65;
 insert into private.campaign_battle_sessions(user_id,stage_no,selected_units,frontline_heroes,backline_heroes,army_power) values(u,p_stage_no,p_units,coalesce(p_front,'[]'::jsonb),coalesce(p_back,'[]'::jsonb),ap);
 return jsonb_build_object('stage_no',p_stage_no,'army_power',ap,'required_power',d.required_power,'enemy_name',d.enemy_name,'enemy_units',d.enemy_units);
end $function$
;
CREATE OR REPLACE FUNCTION public.recruit_hero(p_hero_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
declare u uuid:=auth.uid(); c public.commanders%rowtype;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 if p_hero_id not in (
  'muzaffar_al_din','asad_al_din','saif_al_din','imad_al_din','izz_al_din_isa',
  'sit_al_mulk','al_qadi_al_fadil','isma_din','muin_al_din','turanshah',
  'shah_shahin','usama_ibn_munqidh','kamal_al_din','taqi','farrokh_shah',
  'shihab_al_din','al_idrisi','qarq','lu_lu','khalid_ibn_al_walid','saif_al_din_qutuz','al_zahir_baybars','nur_al_din_zengi'
 ) then raise exception 'البطل غير متاح للتجنيد'; end if;
 select * into c from public.commanders where user_id=u for update;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 if coalesce((c.leaders->>p_hero_id)::int,0)>0 then raise exception 'هذا البطل ضمن جيشك بالفعل'; end if;
 if c.hero_medals<5 then raise exception 'تحتاج إلى 5 ميداليات لتجنيد البطل'; end if;
 update public.commanders set leaders=leaders||jsonb_build_object(p_hero_id,1),hero_medals=hero_medals-5 where user_id=u;
 insert into public.player_hero_progress(user_id,hero_id) values(u,p_hero_id) on conflict do nothing;
 return public.get_hero_roster();
end $function$
;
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
   'medals',c.hero_medals,'talent_points',coalesce(h.talent_points,0),'talents',coalesce(h.talents,'{}'::jsonb)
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
 return jsonb_build_object('heroes',coalesce(result,'[]'::jsonb),'medals',c.hero_medals,'gems',c.gems,
   'frontline',c.frontline_heroes,'backline',c.backline_heroes,'defense',c.defense_heroes,
   'reserve',coalesce(c.units,'{}'::jsonb));
end $function$
;
CREATE OR REPLACE FUNCTION public.quick_sweep_campaign_stage(p_stage_no integer, p_runs integer DEFAULT 1)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
declare u uuid:=auth.uid(); c public.commanders%rowtype; p private.campaign_player_progress%rowtype; d private.campaign_stage_definitions%rowtype;
 stars integer; runs integer; gold_gain integer; wheat_gain integer; wood_gain integer; books_gain integer; iron_gain integer; leather_gain integer; rewards jsonb;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة';end if;
 runs:=greatest(1,least(10,coalesce(p_runs,1)));
 select * into c from public.commanders where user_id=u for update;if not found then raise exception 'أنشئ مملكتك أولاً';end if;
 if exists(select 1 from private.campaign_battle_sessions where user_id=u) then raise exception 'أنه المعركة النشطة أولاً';end if;
 insert into private.campaign_player_progress(user_id) values(u) on conflict do nothing;
 select * into p from private.campaign_player_progress where user_id=u for update;
 select * into d from private.campaign_stage_definitions where stage_no=p_stage_no;if not found then raise exception 'المرحلة غير موجودة';end if;
 stars:=coalesce((p.best_stars->>p_stage_no::text)::int,0);
 if p_stage_no>=p.unlocked_stage or stars<1 then raise exception 'المسح السريع متاح للمراحل التي حققت فيها انتصاراً سابقاً فقط';end if;
 gold_gain:=floor((25+p_stage_no*8)*0.5)*runs;wheat_gain:=floor((20+p_stage_no*6)*0.5)*runs;
 wood_gain:=floor((15+p_stage_no*5)*0.5)*runs;books_gain:=greatest(1,ceil((1+((p_stage_no-1)%4))*0.5))*runs;
 iron_gain:=(1+(p_stage_no%3))*runs;leather_gain:=(1+(p_stage_no%2))*runs;
 rewards:=jsonb_build_object('gold',gold_gain,'wheat',wheat_gain,'wood',wood_gain,'hero_xp_books',books_gain,'forge_materials',jsonb_build_object('iron',iron_gain,'leather',leather_gain),'runs',runs,'quick_sweep',true);
 update public.commanders set gold=gold+gold_gain,wheat=wheat+wheat_gain,wood=wood+wood_gain,hero_xp_books=hero_xp_books+books_gain,
 forge_materials=jsonb_build_object('iron',coalesce((forge_materials->>'iron')::int,0)+iron_gain,'leather',coalesce((forge_materials->>'leather')::int,0)+leather_gain,'wood',coalesce((forge_materials->>'wood')::int,0))
 where user_id=u;
 insert into private.campaign_stage_results(user_id,stage_no,result,stars,army_power,elapsed_seconds,estimated_losses,rewards,skill_effects)
 values(u,p_stage_no,'victory',stars,0,0,0,rewards,jsonb_build_object('quick_sweep',true));
 return jsonb_build_object('stage_no',p_stage_no,'runs',runs,'stars',stars,'rewards',rewards);
end $function$
;
revoke all on function public.quick_sweep_campaign_stage(integer,integer) from public,anon;
grant execute on function public.quick_sweep_campaign_stage(integer,integer) to authenticated;
