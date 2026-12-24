alter table public.player_hero_progress add column if not exists talent_points integer not null default 0 check (talent_points>=0), add column if not exists talents jsonb not null default '{}'::jsonb;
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
   'category',v.hero_category,
   'owned',coalesce((c.leaders->>v.hero_id)::int,0)>0,
   'level',coalesce(h.hero_level,1),'star',coalesce(h.star_level,1),
   'skills',coalesce(h.skill_levels,'{"1":1,"2":1,"3":1}'::jsonb),
   'power',round((100+coalesce(h.hero_level,1)*18+coalesce(h.star_level,1)*75+
     (select coalesce(sum(value::int),0)*22 from jsonb_each_text(coalesce(h.skill_levels,'{"1":1,"2":1,"3":1}'::jsonb))))*
     (1+coalesce(h.star_level,1)*0.08))::int,
   'medals',c.hero_medals,'talent_points',coalesce(h.talent_points,0),'talents',coalesce(h.talents,'{}'::jsonb)
 ) order by v.sort_order) into result
 from (values
  ('saladin','صلاح الدين الأيوبي','القائد الأعلى','قيادة متوازنة وهجوم مضاد','front',1),
  ('muzaffar_al_din','مظفر الدين','الدفاع','ثبات الحامية ورفع دفاع الصف الأمامي','front',2),
  ('asad_al_din','أسد الدين','الهجوم','اندفاع هجومي وتعزيز ضرر الصف الأمامي','front',3),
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
  ('lu_lu','حسام الدين لؤلؤ','الأسطول','قائد الأسطول والإمداد','siege',20)
 ) as v(hero_id,hero_name,hero_role,hero_desc,hero_category,sort_order)
 left join public.player_hero_progress h on h.user_id=u and h.hero_id=v.hero_id;
 return jsonb_build_object('heroes',coalesce(result,'[]'::jsonb),'medals',c.hero_medals,'gems',c.gems,
   'frontline',c.frontline_heroes,'backline',c.backline_heroes,'defense',c.defense_heroes,
   'reserve',coalesce(c.units,'{}'::jsonb));
end $function$
;
CREATE OR REPLACE FUNCTION public.upgrade_hero(p_hero_id text, p_track text, p_skill integer DEFAULT 1)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
declare u uuid:=auth.uid(); c public.commanders%rowtype; h public.player_hero_progress%rowtype;
 v_cost integer; v_level integer;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into c from public.commanders where user_id=u for update;
 if not found or coalesce((c.leaders->>p_hero_id)::int,0)<=0 then raise exception 'يجب تجنيد البطل أولاً'; end if;
 insert into public.player_hero_progress(user_id,hero_id) values(u,p_hero_id) on conflict do nothing;
 select * into h from public.player_hero_progress where user_id=u and hero_id=p_hero_id for update;
 if p_track='level' then
   if h.hero_level>=100 then raise exception 'وصل البطل إلى الحد الأقصى للمستوى'; end if;
   v_cost:=h.hero_level*2;
   update public.player_hero_progress set hero_level=hero_level+1,talent_points=talent_points+case when hero_level % 5=4 then 1 else 0 end,updated_at=now() where user_id=u and hero_id=p_hero_id;
 elsif p_track='star' then
   if h.star_level>=20 then raise exception 'وصل البطل إلى الحد الأقصى للنجوم'; end if;
   v_cost:=h.star_level*10;
   update public.player_hero_progress set star_level=star_level+1,updated_at=now() where user_id=u and hero_id=p_hero_id;
 elsif p_track='skill' then
   if p_skill not between 1 and 3 then raise exception 'المهارة غير صالحة'; end if;
   v_level:=coalesce((h.skill_levels->>p_skill::text)::int,1);
   if v_level>=20 then raise exception 'وصلت المهارة إلى الحد الأقصى'; end if;
   v_cost:=v_level*3;
   update public.player_hero_progress set skill_levels=jsonb_set(skill_levels,array[p_skill::text],to_jsonb(v_level+1),true),updated_at=now()
    where user_id=u and hero_id=p_hero_id;
 else raise exception 'نوع التطوير غير معروف'; end if;
 if c.hero_medals<v_cost then raise exception 'الميداليات غير كافية. المطلوب %',v_cost; end if;
 update public.commanders set hero_medals=hero_medals-v_cost where user_id=u;
 return public.get_hero_roster();
end $function$
;

create or replace function public.upgrade_hero_talent(p_hero_id text,p_talent_id text)
returns jsonb language plpgsql security definer
set search_path=public,private,pg_temp
as $function$
declare u uuid:=auth.uid(); h public.player_hero_progress%rowtype; lv integer;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 if p_talent_id not in ('attack','defense','leadership') then raise exception 'الموهبة غير معروفة'; end if;
 if not exists(select 1 from public.commanders where user_id=u and coalesce((leaders->>p_hero_id)::int,0)>0) then raise exception 'يجب تجنيد البطل أولاً'; end if;
 insert into public.player_hero_progress(user_id,hero_id) values(u,p_hero_id) on conflict do nothing;
 select * into h from public.player_hero_progress where user_id=u and hero_id=p_hero_id for update;
 lv:=coalesce((h.talents->>p_talent_id)::int,0);
 if lv>=5 then raise exception 'وصلت الموهبة إلى الحد الأقصى'; end if;
 if h.talent_points<1 then raise exception 'لا توجد نقاط مواهب كافية؛ احصل على نقطة كل خمسة مستويات'; end if;
 update public.player_hero_progress
 set talent_points=talent_points-1,
     talents=jsonb_set(coalesce(talents,'{}'::jsonb),array[p_talent_id],to_jsonb(lv+1),true),
     updated_at=now()
 where user_id=u and hero_id=p_hero_id;
 return public.get_hero_roster();
end $function$;
revoke all on function public.upgrade_hero_talent(text,text) from public,anon;
grant execute on function public.upgrade_hero_talent(text,text) to authenticated;

