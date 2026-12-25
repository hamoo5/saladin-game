
-- Forge inventory and server-authoritative equipment lifecycle.
create table if not exists private.player_hero_equipment (
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null references auth.users(id) on delete cascade,
 slot text not null check(slot in ('weapon','armor','helmet','boots')),
 rarity text not null default 'common' check(rarity in ('common','rare','epic')),
 level smallint not null default 1 check(level between 1 and 20),
 stats jsonb not null default '{}'::jsonb,
 equipped_hero_id text,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
create index if not exists player_hero_equipment_owner_idx on private.player_hero_equipment(user_id,created_at desc);
create unique index if not exists player_hero_equipment_equipped_slot_uq on private.player_hero_equipment(user_id,equipped_hero_id,slot) where equipped_hero_id is not null;
alter table private.player_hero_equipment enable row level security;
revoke all on private.player_hero_equipment from public,anon,authenticated;
alter table public.commanders alter column forge_materials set default '{"iron":0,"leather":0,"wood":0}'::jsonb;
update public.commanders set forge_materials=coalesce(forge_materials,'{"iron":0,"leather":0,"wood":0}'::jsonb) where forge_materials is null;

create or replace function public.get_forge_state()
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid(); c public.commanders%rowtype; items jsonb;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into c from public.commanders where user_id=u;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',e.id,'slot',e.slot,'rarity',e.rarity,'level',e.level,'stats',e.stats,'equipped_hero_id',e.equipped_hero_id,'created_at',e.created_at) order by e.created_at desc),'[]'::jsonb)
 into items from private.player_hero_equipment e where e.user_id=u;
 return jsonb_build_object('materials',coalesce(c.forge_materials,'{"iron":0,"leather":0,"wood":0}'::jsonb),'equipment',items,'forge_level',coalesce((c.buildings->>'forge')::int,1));
end $$;

create or replace function public.craft_hero_equipment(p_slot text,p_rarity text default 'common')
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid(); c public.commanders%rowtype; mult integer; ci integer; cl integer; cw integer; stats jsonb;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 if p_slot not in ('weapon','armor','helmet','boots') then raise exception 'خانة العتاد غير صالحة'; end if;
 if p_rarity not in ('common','rare','epic') then raise exception 'درجة العتاد غير صالحة'; end if;
 select * into c from public.commanders where user_id=u for update;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 mult:=case p_rarity when 'common' then 1 when 'rare' then 2 else 4 end;
 ci:=6*mult;cl:=5*mult;cw:=6*mult;
 if coalesce((c.forge_materials->>'iron')::int,0)<ci or coalesce((c.forge_materials->>'leather')::int,0)<cl or coalesce((c.forge_materials->>'wood')::int,0)<cw then raise exception 'مواد الحدادة غير كافية: تحتاج % حديد و% جلد و% خشب',ci,cl,cw; end if;
 stats:=case p_rarity when 'common' then jsonb_build_object('attack',4,'defense',4,'health',20) when 'rare' then jsonb_build_object('attack',9,'defense',9,'health',45) else jsonb_build_object('attack',18,'defense',18,'health',90) end;
 update public.commanders set forge_materials=jsonb_build_object('iron',coalesce((forge_materials->>'iron')::int,0)-ci,'leather',coalesce((forge_materials->>'leather')::int,0)-cl,'wood',coalesce((forge_materials->>'wood')::int,0)-cw) where user_id=u;
 insert into private.player_hero_equipment(user_id,slot,rarity,stats) values(u,p_slot,p_rarity,stats);
 return public.get_forge_state();
end $$;

create or replace function public.equip_hero_equipment(p_item_id uuid,p_hero_id text)
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid(); item private.player_hero_equipment%rowtype; c public.commanders%rowtype;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 if p_hero_id is null or length(trim(p_hero_id))=0 then raise exception 'اختر بطلاً أولاً'; end if;
 select * into c from public.commanders where user_id=u for update;
 if not found or coalesce((c.leaders->>p_hero_id)::int,0)<=0 then raise exception 'لا يمكنك تجهيز بطل لم يتم تجنيده'; end if;
 select * into item from private.player_hero_equipment where id=p_item_id and user_id=u for update;
 if not found then raise exception 'قطعة العتاد غير موجودة في مخزونك'; end if;
 update private.player_hero_equipment set equipped_hero_id=null,updated_at=now() where user_id=u and equipped_hero_id=p_hero_id and slot=item.slot;
 update private.player_hero_equipment set equipped_hero_id=p_hero_id,updated_at=now() where id=p_item_id and user_id=u;
 return public.get_forge_state();
end $$;

create or replace function public.upgrade_hero_equipment(p_item_id uuid)
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid(); c public.commanders%rowtype; item private.player_hero_equipment%rowtype; mult integer; ci integer;cl integer;cw integer;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into c from public.commanders where user_id=u for update;
 select * into item from private.player_hero_equipment where id=p_item_id and user_id=u for update;
 if not found then raise exception 'قطعة العتاد غير موجودة'; end if;
 if item.level>=20 then raise exception 'وصل العتاد إلى المستوى الأقصى'; end if;
 mult:=case item.rarity when 'common' then 1 when 'rare' then 2 else 4 end;
 ci:=4*mult*item.level;cl:=3*mult*item.level;cw:=4*mult*item.level;
 if coalesce((c.forge_materials->>'iron')::int,0)<ci or coalesce((c.forge_materials->>'leather')::int,0)<cl or coalesce((c.forge_materials->>'wood')::int,0)<cw then raise exception 'مواد التطوير غير كافية: تحتاج % حديد و% جلد و% خشب',ci,cl,cw; end if;
 update public.commanders set forge_materials=jsonb_build_object('iron',coalesce((forge_materials->>'iron')::int,0)-ci,'leather',coalesce((forge_materials->>'leather')::int,0)-cl,'wood',coalesce((forge_materials->>'wood')::int,0)-cw) where user_id=u;
 update private.player_hero_equipment set level=level+1,updated_at=now() where id=p_item_id and user_id=u;
 return public.get_forge_state();
end $$;

create or replace function public.get_hero_roster()
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $function$
declare u uuid:=auth.uid(); c public.commanders%rowtype; result jsonb;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into c from public.commanders where user_id=u;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 select jsonb_agg(jsonb_build_object('hero_id',v.hero_id,'name',v.hero_name,'role',v.hero_role,'description',v.hero_desc,'category',v.hero_category,
 'owned',coalesce((c.leaders->>v.hero_id)::int,0)>0,'level',coalesce(h.hero_level,1),'star',coalesce(h.star_level,1),
 'skills',coalesce(h.skill_levels,'{"1":1,"2":1,"3":1}'::jsonb),'equipment',coalesce(eq.items,'[]'::jsonb),
 'power',round((100+coalesce(h.hero_level,1)*18+coalesce(h.star_level,1)*75+(select coalesce(sum(value::int),0)*22 from jsonb_each_text(coalesce(h.skill_levels,'{"1":1,"2":1,"3":1}'::jsonb)))+coalesce(eq.power_bonus,0))*(1+coalesce(h.star_level,1)*0.08))::int,
 'medals',c.hero_medals,'talent_points',coalesce(h.talent_points,0),'talents',coalesce(h.talents,'{}'::jsonb)) order by v.sort_order) into result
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
 ) v(hero_id,hero_name,hero_role,hero_desc,hero_category,sort_order)
 left join public.player_hero_progress h on h.user_id=u and h.hero_id=v.hero_id
 left join lateral (select jsonb_agg(jsonb_build_object('id',e.id,'slot',e.slot,'rarity',e.rarity,'level',e.level,'stats',e.stats) order by e.slot) items,
 coalesce(sum((coalesce((e.stats->>'attack')::int,0)+coalesce((e.stats->>'defense')::int,0)+coalesce((e.stats->>'health')::int,0)/10.0)*e.level),0)::numeric power_bonus
 from private.player_hero_equipment e where e.user_id=u and e.equipped_hero_id=v.hero_id) eq on true;
 return jsonb_build_object('heroes',coalesce(result,'[]'::jsonb),'medals',c.hero_medals,'gems',c.gems,'frontline',c.frontline_heroes,'backline',c.backline_heroes,'defense',c.defense_heroes,'reserve',coalesce(c.units,'{}'::jsonb));
end $function$;

create or replace function private.start_game_action_job(p_type text,p_target text)
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $function$
declare u uuid:=auth.uid(); c public.commanders%rowtype; j public.game_action_jobs%rowtype; lv integer; clv integer; g integer; w integer; v_cost_wood integer; secs integer; next_level integer;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into c from public.commanders where user_id=u for update;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 update public.commanders set gold=gold+((buildings->>'mine')::integer*greatest(0,least(3600,floor(extract(epoch from(now()-last_tick)))::integer))),
 wheat=wheat+((buildings->>'farm')::integer*2*greatest(0,least(3600,floor(extract(epoch from(now()-last_tick)))::integer))),
 wood=wood+((buildings->>'sawmill')::integer*greatest(0,least(3600,floor(extract(epoch from(now()-last_tick)))::integer))),last_tick=now(),updated_at=now()
 where user_id=u returning * into c;
 select * into j from public.game_action_jobs where user_id=u for update;
 if found then if j.completes_at>now() then raise exception 'هناك أمر قيد التنفيذ بالفعل'; end if;perform private.complete_game_action_job(u);select * into c from public.commanders where user_id=u for update;end if;
 clv:=coalesce(c.castle_level,1);
 if p_type='build' then
  if p_target not in ('farm','mine','sawmill','wall','castle') then raise exception 'مبنى غير معروف'; end if;
  lv:=case when p_target='castle' then coalesce(c.castle_level,1) else coalesce((c.buildings->>p_target)::integer,1) end;next_level:=lv+1;
  if p_target<>'castle' and next_level>clv then raise exception 'يجب ترقية القلعة الرئيسية إلى المستوى % أولاً',next_level;end if;
  g:=ceil((case p_target when 'farm' then 35 when 'mine' then 55 when 'sawmill' then 30 else 65 end)*power(1.48,lv-1))::integer;
  v_cost_wood:=ceil((case p_target when 'farm' then 12 when 'mine' then 18 when 'sawmill' then 0 else 45 end)*power(1.48,lv-1))::integer;
  w:=ceil((case when p_target='sawmill' then 15 else 0 end)*power(1.48,lv-1))::integer;secs:=case when p_target in ('wall','castle') then 60 else 35 end+(lv-1)*25;
 elsif p_type='train' then
  if p_target='cavalry' and clv<2 then raise exception 'يتطلب تدريب الفرسان ترقية القصر الرئيسي إلى المستوى 2';end if;
  if p_target='siege' then if clv<3 then raise exception 'يتطلب مصنع آلات الحصار ترقية القصر إلى المستوى 3';end if;if coalesce((c.buildings->>'siege_workshop')::int,1)<1 then raise exception 'مصنع آلات الحصار غير متاح';end if;end if;
  if p_target not in ('infantry','archers','cavalry','siege') then raise exception 'وحدة غير معروفة';end if;
  lv:=1;next_level:=1;g:=case p_target when 'infantry' then 18 when 'archers' then 25 when 'cavalry' then 45 else 70 end;
  w:=case p_target when 'infantry' then 12 when 'archers' then 15 when 'cavalry' then 22 else 35 end;
  v_cost_wood:=case p_target when 'archers' then 4 when 'siege' then 55 else 0 end;
  secs:=case p_target when 'infantry' then 12 when 'archers' then 16 when 'cavalry' then 24 else 55 end;
 else raise exception 'نوع أمر غير معروف';end if;
 if c.gold<g or c.wheat<w or c.wood<v_cost_wood then raise exception 'الموارد غير كافية';end if;
 update public.commanders set gold=gold-g,wheat=wheat-w,wood=wood-v_cost_wood,updated_at=now() where user_id=u returning * into c;
 insert into public.game_action_jobs(user_id,job_type,target,target_level,started_at,completes_at,duration_seconds) values(u,p_type,p_target,next_level,now(),now()+make_interval(secs=>secs),secs) returning * into j;
 return jsonb_build_object('job_type',j.job_type,'target',j.target,'target_level',j.target_level,'started_at',j.started_at,'completes_at',j.completes_at,'duration_seconds',j.duration_seconds,'gold',c.gold,'wheat',c.wheat,'wood',c.wood);
end $function$;

create or replace function private.complete_game_action_job(p_user uuid)
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $function$
declare j public.game_action_jobs%rowtype; c public.commanders%rowtype;
begin
 select * into j from public.game_action_jobs where user_id=p_user for update;if not found then return null;end if;
 if j.completes_at>now() then raise exception 'لم ينتهِ وقت التنفيذ بعد';end if;
 select * into c from public.commanders where user_id=p_user for update;if not found then raise exception 'المملكة غير موجودة';end if;
 if j.job_type='build' then
  if j.target='castle' then update public.commanders set castle_level=j.target_level,xp=xp+12,updated_at=now() where user_id=p_user returning * into c;
  else update public.commanders set buildings=jsonb_set(coalesce(buildings,'{}'::jsonb),array[j.target],to_jsonb(j.target_level),true),xp=xp+12,updated_at=now() where user_id=p_user returning * into c;end if;
 else update public.commanders set units=jsonb_set(coalesce(units,'{}'::jsonb),array[j.target],to_jsonb(coalesce((units->>j.target)::integer,0)+1),true),xp=xp+3,updated_at=now() where user_id=p_user returning * into c;end if;
 while c.xp>=c.level*100 loop update public.commanders set xp=xp-(level*100),level=level+1,gold=gold+40,updated_at=now() where user_id=p_user returning * into c;end loop;
 delete from public.game_action_jobs where user_id=p_user;
 return jsonb_build_object('completed',true,'job_type',j.job_type,'target',j.target,'target_level',j.target_level,'commander',to_jsonb(c));
end $function$;

revoke all on function public.get_forge_state() from public,anon;
revoke all on function public.craft_hero_equipment(text,text) from public,anon;
revoke all on function public.equip_hero_equipment(uuid,text) from public,anon;
revoke all on function public.upgrade_hero_equipment(uuid) from public,anon;
grant execute on function public.get_forge_state() to authenticated;
grant execute on function public.craft_hero_equipment(text,text) to authenticated;
grant execute on function public.equip_hero_equipment(uuid,text) to authenticated;
grant execute on function public.upgrade_hero_equipment(uuid) to authenticated;
