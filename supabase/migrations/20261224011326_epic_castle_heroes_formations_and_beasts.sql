
alter table public.commanders
 add column if not exists iron bigint not null default 150 check (iron >= 0),
 add column if not exists vip_level smallint not null default 0 check (vip_level between 0 and 15),
 add column if not exists vip_points bigint not null default 0 check (vip_points >= 0),
 add column if not exists builder_slots smallint not null default 1 check (builder_slots between 1 and 3);

create table if not exists private.game_building_catalog (
 building_id text primary key, building_name text not null,
 building_group text not null check (building_group in ('command','military','economy','support')),
 description text not null, icon_key text not null,
 max_level smallint not null default 30 check (max_level between 1 and 50),
 sort_order smallint not null
);
insert into private.game_building_catalog(building_id,building_name,building_group,description,icon_key,sort_order) values
 ('palace','القصر السلطاني','command','مقر الحكم ويفتح مستويات المباني والقوات.','crown',1),
 ('barracks','الثكنات','military','تدريب المشاة ورفع كفاءة الصف الأمامي.','swords',2),
 ('archery','ميدان الرماة','military','تدريب الرماة وتعزيز نيران الصف الخلفي.','bow',3),
 ('stable','إسطبل الفرسان','military','تدريب الفرسان والهجمات السريعة.','horse',4),
 ('siege_workshop','مصنع آلات الحصار','military','تصنيع وحدات الحصار المتخصصة في جمع الموارد وكسر التحصينات.','catapult',5),
 ('academy','الأكاديمية','command','أبحاث الاقتصاد والعسكرية وفتح مستويات T1 إلى T5.','book',6),
 ('hospital','المستشفى العسكري','support','استيعاب المصابين وعلاجهم على دفعات.','hospital',7),
 ('forge','ورشة الحدادة','support','تصنيع وصقل عتاد الأبطال من المواد الخام.','anvil',8),
 ('wall','السور','support','تحصين القلعة وتعيين أبطال الحامية.','shield',9),
 ('market','السوق','economy','إرسال الموارد للحلفاء وإدارة الإمدادات.','coins',10),
 ('beast_palace','قصر الحيوان الخارق','support','تربية الحيوانات المرافقة وتطوير مستوياتها وجودتها ومهاراتها.','paw',11),
 ('farm','مزرعة القمح','economy','إنتاج الطعام اللازم لإمداد الجيش.','wheat',12),
 ('mine','منجم الذهب','economy','إنتاج الذهب المستخدم في التطوير والتدريب.','coins',13),
 ('sawmill','ورشة الخشب','economy','إنتاج الأخشاب لأعمال البناء.','wood',14)
on conflict(building_id) do update set building_name=excluded.building_name,building_group=excluded.building_group,description=excluded.description,icon_key=excluded.icon_key,max_level=excluded.max_level,sort_order=excluded.sort_order;

create table if not exists private.beast_catalog (
 beast_id text primary key, beast_name text not null, beast_role text not null,
 description text not null, base_health integer not null, base_attack integer not null,
 base_reduction numeric(5,2) not null default 0, sort_order smallint not null
);
insert into private.beast_catalog(beast_id,beast_name,beast_role,description,base_health,base_attack,base_reduction,sort_order) values
 ('elephant','الفيل','حصار ودفاع','قوة هائلة تزيد صمود الجيش وتدعم كسر التحصينات.',180,28,2.0,1),
 ('lion','الأسد','هجوم قريب','رفيق هجومي يعزز ضرر الصف الأمامي.',90,62,1.0,2),
 ('horse','الحصان','سرعة ومناورة','يرفع سرعة المسير وقوة الفرسان.',110,42,1.5,3),
 ('falcon','الصقر','استطلاع ومدى بعيد','يعزز دقة الرماة ويقلل أثر هجمات العدو.',70,48,3.0,4)
on conflict(beast_id) do update set beast_name=excluded.beast_name,beast_role=excluded.beast_role,description=excluded.description,base_health=excluded.base_health,base_attack=excluded.base_attack,base_reduction=excluded.base_reduction,sort_order=excluded.sort_order;

create table if not exists private.player_beast_progress (
 user_id uuid not null references auth.users(id) on delete cascade,
 beast_id text not null references private.beast_catalog(beast_id),
 beast_level smallint not null default 1 check (beast_level between 1 and 100),
 quality_level smallint not null default 1 check (quality_level between 1 and 10),
 skill_level smallint not null default 1 check (skill_level between 1 and 20),
 assigned_hero text, updated_at timestamptz not null default now(),
 primary key(user_id,beast_id)
);
create index if not exists player_beast_progress_user_idx on private.player_beast_progress(user_id);

create table if not exists private.player_formations (
 user_id uuid not null references auth.users(id) on delete cascade,
 formation_no smallint not null check (formation_no between 1 and 4),
 formation_name text not null default 'الفيلق',
 front_heroes text[] not null default '{}', back_heroes text[] not null default '{}',
 formation_mode text not null default 'march' check (formation_mode in ('march','defense')),
 updated_at timestamptz not null default now(), primary key(user_id,formation_no),
 check (cardinality(front_heroes) <= 3), check (cardinality(back_heroes) <= 3)
);
create index if not exists player_formations_user_idx on private.player_formations(user_id);
alter table private.player_beast_progress enable row level security;
alter table private.player_formations enable row level security;
revoke all on private.player_beast_progress,private.player_formations,private.game_building_catalog,private.beast_catalog from anon,authenticated;
grant usage on schema private to authenticated;
grant execute on all functions in schema private to authenticated;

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
   'medals',c.hero_medals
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


CREATE OR REPLACE FUNCTION public.get_war_council_state()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
declare u uuid:=auth.uid(); c public.commanders%rowtype; b jsonb; beasts jsonb; formations jsonb;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into c from public.commanders where user_id=u;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 insert into private.player_beast_progress(user_id,beast_id)
 select u,beast_id from private.beast_catalog on conflict do nothing;
 insert into private.player_formations(user_id,formation_no,formation_name)
 select u,n,'الفيلق '||n from generate_series(1,4) n on conflict do nothing;
 select jsonb_agg(jsonb_build_object('building_id',d.building_id,'name',d.building_name,
   'group',d.building_group,'description',d.description,'icon',d.icon_key,'level',
   case when d.building_id='palace' then c.castle_level else coalesce((c.buildings->>d.building_id)::int,1) end,
   'max_level',d.max_level,'sort_order',d.sort_order) order by d.sort_order)
 into b from private.game_building_catalog d;
 select jsonb_agg(jsonb_build_object('beast_id',d.beast_id,'name',d.beast_name,'role',d.beast_role,
   'description',d.description,'level',p.beast_level,'quality',p.quality_level,'skill',p.skill_level,
   'health',d.base_health+(p.beast_level-1)*14+(p.quality_level-1)*35,
   'attack',d.base_attack+(p.beast_level-1)*7+(p.quality_level-1)*18,
   'damage_reduction',d.base_reduction+(p.skill_level-1)*0.35,
   'assigned_hero',p.assigned_hero) order by d.sort_order)
 into beasts from private.beast_catalog d join private.player_beast_progress p on p.beast_id=d.beast_id and p.user_id=u;
 select jsonb_agg(jsonb_build_object('formation_no',formation_no,'name',formation_name,
   'front',to_jsonb(front_heroes),'back',to_jsonb(back_heroes),'mode',formation_mode)
   order by formation_no) into formations from private.player_formations where user_id=u;
 return jsonb_build_object('iron',c.iron,'vip_level',c.vip_level,'vip_points',c.vip_points,
   'builder_slots',c.builder_slots,'buildings',coalesce(b,'[]'::jsonb),
   'beasts',coalesce(beasts,'[]'::jsonb),'formations',coalesce(formations,'[]'::jsonb));
end $function$


CREATE OR REPLACE FUNCTION public.save_war_formation(p_formation_no smallint, p_front text[], p_back text[], p_mode text DEFAULT 'march'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
declare u uuid:=auth.uid(); c public.commanders%rowtype; ids text[];
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 if p_formation_no not between 1 and 4 then raise exception 'رقم الفيلق غير صالح'; end if;
 if cardinality(coalesce(p_front,'{}'))>3 or cardinality(coalesce(p_back,'{}'))>3 then raise exception 'كل صف يستوعب ثلاثة أبطال'; end if;
 if p_mode not in ('march','defense') then raise exception 'وضع الفيلق غير صالح'; end if;
 ids:=coalesce(p_front,'{}')||coalesce(p_back,'{}');
 if cardinality(ids)<>(select count(distinct x) from unnest(ids) x) then raise exception 'لا يمكن تكرار البطل في التشكيل'; end if;
 select * into c from public.commanders where user_id=u for update;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 if exists(select 1 from unnest(ids) x where coalesce((c.leaders->>x)::int,0)<=0) then raise exception 'لا يمكن استخدام بطل غير مجند'; end if;
 insert into private.player_formations(user_id,formation_no,front_heroes,back_heroes,formation_mode)
 values(u,p_formation_no,coalesce(p_front,'{}'),coalesce(p_back,'{}'),p_mode)
 on conflict(user_id,formation_no) do update set front_heroes=excluded.front_heroes,
 back_heroes=excluded.back_heroes,formation_mode=excluded.formation_mode,updated_at=now();
 if p_formation_no=1 then
   update public.commanders set frontline_heroes=to_jsonb(coalesce(p_front,'{}')),
    backline_heroes=to_jsonb(coalesce(p_back,'{}')),
    active_leaders=to_jsonb(ids),
    defense_heroes=case when p_mode='defense' then to_jsonb(ids) else defense_heroes end
   where user_id=u;
 end if;
 return public.get_war_council_state();
end $function$


CREATE OR REPLACE FUNCTION public.upgrade_advanced_building(p_building_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
declare
 u uuid:=auth.uid(); c public.commanders%rowtype; d private.game_building_catalog%rowtype;
 lv integer; v_gold bigint; v_wheat bigint; v_wood bigint; v_iron bigint;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into d from private.game_building_catalog where building_id=p_building_id;
 if not found then raise exception 'المبنى غير معروف'; end if;
 select * into c from public.commanders where user_id=u for update;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 lv:=case when p_building_id='palace' then c.castle_level else coalesce((c.buildings->>p_building_id)::int,1) end;
 if lv>=d.max_level then raise exception 'وصل المبنى إلى المستوى الأقصى'; end if;
 if p_building_id<>'palace' and lv+1>c.castle_level then raise exception 'يتطلب القصر السلطاني المستوى %',lv+1; end if;
 v_gold:=ceil(80*power(1.38,lv-1)); v_wheat:=ceil(45*power(1.35,lv-1)); v_wood:=ceil(55*power(1.36,lv-1)); v_iron:=ceil(18*power(1.34,lv-1));
 if c.gold<v_gold or c.wheat<v_wheat or c.wood<v_wood or c.iron<v_iron then
  raise exception 'الموارد غير كافية: ذهب %، قمح %، خشب %، حديد %',v_gold,v_wheat,v_wood,v_iron;
 end if;
 if p_building_id='palace' then
  update public.commanders set gold=gold-v_gold,wheat=wheat-v_wheat,wood=wood-v_wood,iron=iron-v_iron,castle_level=castle_level+1 where user_id=u;
 else
  update public.commanders set gold=gold-v_gold,wheat=wheat-v_wheat,wood=wood-v_wood,iron=iron-v_iron,
   buildings=jsonb_set(coalesce(buildings,'{}'::jsonb),array[p_building_id],to_jsonb(lv+1),true)
  where user_id=u;
 end if;
 return public.get_war_council_state();
end $function$


CREATE OR REPLACE FUNCTION public.upgrade_companion_beast(p_beast_id text, p_track text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
declare u uuid:=auth.uid(); c public.commanders%rowtype; p private.player_beast_progress%rowtype;
 v_cost bigint;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into c from public.commanders where user_id=u for update;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 insert into private.player_beast_progress(user_id,beast_id) values(u,p_beast_id) on conflict do nothing;
 select * into p from private.player_beast_progress where user_id=u and beast_id=p_beast_id for update;
 if p_track='level' then
   if p.beast_level>=100 then raise exception 'وصل الحيوان إلى المستوى الأقصى'; end if;
   v_cost:=p.beast_level*120;
   if c.gold<v_cost or c.iron<p.beast_level*8 then raise exception 'الموارد غير كافية: ذهب وحديد'; end if;
   update public.commanders set gold=gold-v_cost,iron=iron-p.beast_level*8 where user_id=u;
   update private.player_beast_progress set beast_level=beast_level+1,updated_at=now() where user_id=u and beast_id=p_beast_id;
 elsif p_track='quality' then
   if p.quality_level>=10 then raise exception 'وصلت الجودة إلى الحد الأقصى'; end if;
   v_cost:=p.quality_level*8;
   if c.hero_medals<v_cost then raise exception 'ميداليات الأبطال غير كافية'; end if;
   update public.commanders set hero_medals=hero_medals-v_cost where user_id=u;
   update private.player_beast_progress set quality_level=quality_level+1,updated_at=now() where user_id=u and beast_id=p_beast_id;
 elsif p_track='skill' then
   if p.skill_level>=20 then raise exception 'وصلت المهارة إلى الحد الأقصى'; end if;
   v_cost:=p.skill_level*5;
   if c.gems<v_cost then raise exception 'الجواهر غير كافية'; end if;
   update public.commanders set gems=gems-v_cost where user_id=u;
   update private.player_beast_progress set skill_level=skill_level+1,updated_at=now() where user_id=u and beast_id=p_beast_id;
 else raise exception 'مسار التطوير غير صالح'; end if;
 return public.get_war_council_state();
end $function$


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
   update public.player_hero_progress set hero_level=hero_level+1,updated_at=now() where user_id=u and hero_id=p_hero_id;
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


revoke all on function public.get_hero_roster() from public,anon;
revoke all on function public.upgrade_hero(text,text,integer) from public,anon;
revoke all on function public.get_war_council_state() from public,anon;
revoke all on function public.save_war_formation(smallint,text[],text[],text) from public,anon;
revoke all on function public.upgrade_companion_beast(text,text) from public,anon;
revoke all on function public.upgrade_advanced_building(text) from public,anon;
grant execute on function public.get_hero_roster() to authenticated;
grant execute on function public.upgrade_hero(text,text,integer) to authenticated;
grant execute on function public.get_war_council_state() to authenticated;
grant execute on function public.save_war_formation(smallint,text[],text[],text) to authenticated;
grant execute on function public.upgrade_companion_beast(text,text) to authenticated;
grant execute on function public.upgrade_advanced_building(text) to authenticated;
