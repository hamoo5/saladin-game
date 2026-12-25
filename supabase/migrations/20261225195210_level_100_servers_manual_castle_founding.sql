alter table private.game_building_catalog drop constraint if exists game_building_catalog_max_level_check;
alter table private.game_building_catalog add constraint game_building_catalog_max_level_check check (max_level between 1 and 100);
alter table public.commanders add column if not exists server_id text not null default 'cairo';
alter table public.commanders add column if not exists castle_founded boolean not null default true;
update public.commanders set server_id=case region when 'الشام' then 'damascus' when 'الجزيرة' then 'jerusalem' else 'cairo' end;
alter table public.commanders drop constraint if exists commanders_server_id_check;
alter table public.commanders add constraint commanders_server_id_check check(server_id in ('jerusalem','damascus','cairo'));
alter table public.commanders drop constraint if exists commanders_castle_level_check;
alter table public.commanders add constraint commanders_castle_level_check check(castle_level between 1 and 100);
update private.game_building_catalog set max_level=100;

create or replace function private.guard_commander_progression()
returns trigger language plpgsql set search_path=public,private,pg_temp as $$
declare k text; lv integer;
begin
 if new.castle_level<1 or new.castle_level>100 then raise exception 'مستوى القلعة يجب أن يكون بين 1 و100'; end if;
 if new.buildings is null or jsonb_typeof(new.buildings)<>'object' then raise exception 'بيانات مستويات المباني غير صالحة'; end if;
 for k,lv in select key,value::int from jsonb_each_text(new.buildings) loop
  if lv<1 or lv>100 then raise exception 'مستوى المبنى % خارج النطاق 1-100',k; end if;
  if lv>new.castle_level then raise exception 'ترقية % تتطلب رفع القلعة إلى المستوى % أولاً',k,lv; end if;
 end loop;
 return new;
end $$;
drop trigger if exists commanders_progression_guard on public.commanders;
create trigger commanders_progression_guard before insert or update of castle_level,buildings on public.commanders
for each row execute function private.guard_commander_progression();

create or replace function private.assign_world_position()
returns trigger language plpgsql set search_path=public,pg_temp as $$
declare hx bigint; hy bigint;
begin
 if not coalesce(new.castle_founded,true) then new.world_x:=0;new.world_y:=0;return new;end if;
 if tg_op='INSERT' or new.region is distinct from old.region or new.world_x=0 or new.world_y=0 then
  hx:=mod(abs(hashtextextended(new.user_id::text,17)),320);hy:=mod(abs(hashtextextended(new.user_id::text,29)),260);
  if new.server_id='cairo' then new.world_x:=180+hx;new.world_y:=590+hy;
  elsif new.server_id='damascus' then new.world_x:=650+hx;new.world_y:=180+hy;
  else new.world_x:=1080+hx;new.world_y:=410+hy;end if;
 end if;return new;
end $$;

create or replace function private.register_commander(p_commander_name text,p_kingdom_name text,p_server_id text)
returns public.commanders language plpgsql security definer set search_path=public,pg_temp as $$
declare v_user uuid:=auth.uid();v_row public.commanders;v_region text;
begin
 if v_user is null then raise exception 'يجب تسجيل الدخول أولاً';end if;
 if p_server_id not in ('jerusalem','damascus','cairo') then raise exception 'السيرفر غير صالح';end if;
 if char_length(trim(p_commander_name)) not between 2 and 24 then raise exception 'اسم القائد يجب أن يكون من 2 إلى 24 حرفاً';end if;
 if char_length(trim(p_kingdom_name)) not between 2 and 32 then raise exception 'اسم المملكة يجب أن يكون من 2 إلى 32 حرفاً';end if;
 v_region:=case p_server_id when 'cairo' then 'مصر' else 'الشام' end;
 insert into public.commanders(user_id,commander_name,kingdom_name,gold,wheat,wood,region,server_id,castle_founded,world_x,world_y)
 values(v_user,trim(p_commander_name),trim(p_kingdom_name),300,200,200,v_region,p_server_id,false,0,0)
 on conflict(user_id) do update set commander_name=excluded.commander_name,kingdom_name=excluded.kingdom_name,
  server_id=case when not public.commanders.castle_founded then excluded.server_id else public.commanders.server_id end
 returning * into v_row;return v_row;
end $$;
create or replace function public.register_commander(p_commander_name text,p_kingdom_name text,p_server_id text)
returns public.commanders language plpgsql security definer set search_path=public,private,pg_temp as $$
begin return private.register_commander(p_commander_name,p_kingdom_name,p_server_id);end $$;
grant execute on function public.register_commander(text,text,text) to authenticated;

create or replace function public.found_castle(p_server_id text,p_x integer,p_y integer)
returns public.commanders language plpgsql security definer set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid();c public.commanders;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة';end if;
 if p_server_id not in ('jerusalem','damascus','cairo') then raise exception 'السيرفر غير صالح';end if;
 if p_x<70 or p_x>1530 or p_y<70 or p_y>930 then raise exception 'الموقع خارج حدود الخريطة';end if;
 select * into c from public.commanders where user_id=u for update;
 if not found then raise exception 'أنشئ اسم القائد أولاً';end if;
 if c.castle_founded then raise exception 'تم تأسيس قلعتك بالفعل';end if;
 if c.server_id<>p_server_id then raise exception 'السيرفر المختار لا يطابق تسجيل المملكة';end if;
 if exists(select 1 from public.commanders x where x.user_id<>u and x.server_id=p_server_id and x.castle_founded
  and power(x.world_x-p_x,2)+power(x.world_y-p_y,2)<8100) then raise exception 'الموقع قريب من قلعة أخرى، اختر مكاناً أبعد';end if;
 update public.commanders set world_x=p_x,world_y=p_y,castle_founded=true,
  region=case p_server_id when 'cairo' then 'مصر' else 'الشام' end,updated_at=now()
 where user_id=u returning * into c;return c;
end $$;
grant execute on function public.found_castle(text,integer,integer) to authenticated;

create or replace function private.ensure_same_server_march()
returns trigger language plpgsql security definer set search_path=public,pg_temp as $$
declare owner_server text;target_server text;
begin
 select server_id into owner_server from public.commanders where user_id=new.owner_id;
 if new.target_player_id is not null then
  select server_id into target_server from public.commanders where user_id=new.target_player_id and castle_founded;
  if target_server is null or target_server<>owner_server then raise exception 'لا يمكن إرسال جيش إلى قلعة في سيرفر آخر';end if;
 end if;return new;
end $$;
drop trigger if exists world_marches_same_server on public.world_marches;
create trigger world_marches_same_server before insert on public.world_marches for each row execute function private.ensure_same_server_march();

create or replace function private.get_world_map()
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid();v_server text;result jsonb;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة';end if;
 select server_id into v_server from public.commanders where user_id=u;
 if v_server is null then raise exception 'أنشئ مملكتك أولاً';end if;
 perform private.advance_my_world_marches();
 select jsonb_build_object('server_now',now(),'server_id',v_server,
  'players',coalesce((select jsonb_agg(jsonb_build_object(
   'user_id',c.user_id,'commander_name',c.commander_name,'kingdom_name',c.kingdom_name,'level',c.level,'castle_level',c.castle_level,'stage',c.stage,
   'army_power',round((coalesce((c.units->>'infantry')::int,0)*12+coalesce((c.units->>'archers')::int,0)*17+coalesce((c.units->>'cavalry')::int,0)*32+coalesce((c.units->>'siege')::int,0)*45+floor(coalesce((c.buildings->>'wall')::int,1)*35*0.25))
    *(1+coalesce(t.bonus_percent,0)/100.0)*(1+(private.active_leader_bonus(c.active_leaders,'power')+private.hero_progress_bonus(c.user_id,c.active_leaders,'power'))/100.0)
    *(1+coalesce((private.get_commander_modifiers(c.user_id,coalesce(c.frontline_heroes,'[]'::jsonb)||coalesce(c.backline_heroes,'[]'::jsonb),null)->>'army_power_pct')::numeric,0)/100.0))::int,
   'tribe_name',t.name,'tribe_emblem',t.emblem,'shield_until',c.peace_shield_until,'x',c.world_x,'y',c.world_y,'castle_founded',c.castle_founded,'server_id',c.server_id
  ) order by c.level desc,c.xp desc) from public.commanders c left join public.tribe_members tm on tm.user_id=c.user_id left join public.tribes t on t.id=tm.tribe_id
   where c.server_id=v_server and c.castle_founded),'[]'::jsonb),
  'locations',coalesce((select jsonb_agg(jsonb_build_object('id',l.id,'code',l.code,'name',l.name,'type',l.location_type,'resource_type',l.resource_type,
   'level',l.level,'enemy_power',l.enemy_power,'x',l.x,'y',l.y,'gather_seconds',l.gather_seconds,'available_at',l.available_at,'occupied_until',l.occupied_until,'occupied',l.occupied_until>now()) order by l.code)
   from public.world_locations l),'[]'::jsonb),
  'marches',coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'type',m.march_type,'target_name',m.target_name,'leader_id',m.leader_id,'units',m.units,
   'troop_power',m.troop_power,'origin_x',m.origin_x,'origin_y',m.origin_y,'target_x',m.target_x,'target_y',m.target_y,'status',m.status,
   'depart_at',m.depart_at,'arrives_at',m.arrives_at,'gather_until',m.gather_until,'returns_at',m.returns_at,'result',m.result)
   order by m.created_at desc) from public.world_marches m where m.owner_id=u and m.status<>'completed'),'[]'::jsonb)) into result;
 return result;
end $$;

create or replace function private.start_game_action_job(p_type text,p_target text)
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid();c public.commanders%rowtype;j public.game_action_jobs%rowtype;
 lv integer;clv integer;g bigint;w bigint;v_cost_wood bigint;v_iron bigint;v_stone bigint;secs integer;next_level integer;scale numeric;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة';end if;
 select * into c from public.commanders where user_id=u for update;
 if not found then raise exception 'أنشئ مملكتك أولاً';end if;
 if not c.castle_founded then raise exception 'أسس قلعتك على خريطة السيرفر أولاً';end if;
 update public.commanders set gold=gold+((buildings->>'mine')::integer*greatest(0,least(3600,floor(extract(epoch from(now()-last_tick)))::integer))),
  wheat=wheat+((buildings->>'farm')::integer*2*greatest(0,least(3600,floor(extract(epoch from(now()-last_tick)))::integer))),
  wood=wood+((buildings->>'sawmill')::integer*greatest(0,least(3600,floor(extract(epoch from(now()-last_tick)))::integer))),
  last_tick=now(),updated_at=now() where user_id=u returning * into c;
 select * into j from public.game_action_jobs where user_id=u for update;
 if found then if j.completes_at>now() then raise exception 'هناك أمر قيد التنفيذ بالفعل';end if;perform private.complete_game_action_job(u);select * into c from public.commanders where user_id=u for update;end if;
 clv:=coalesce(c.castle_level,1);
 if p_type='build' then
  if p_target not in ('farm','mine','sawmill','wall','castle','hospital','academy','barracks','archery','stable','siege_workshop','forge','market','beast_palace','quarry') then raise exception 'مبنى غير معروف';end if;
  lv:=case when p_target='castle' then clv else coalesce((c.buildings->>p_target)::integer,1) end;
  if lv>=100 then raise exception 'وصل المبنى إلى المستوى الأقصى 100';end if;
  next_level:=lv+1;if p_target<>'castle' and next_level>clv then raise exception 'يجب ترقية القلعة الرئيسية إلى المستوى % أولاً',next_level;end if;
  scale:=power(1.11::numeric,lv-1);
  g:=ceil((case p_target when 'castle' then 120 when 'farm' then 35 when 'mine' then 55 when 'sawmill' then 30 when 'wall' then 65 when 'hospital' then 90 when 'academy' then 120 when 'barracks' then 110 when 'archery' then 90 when 'stable' then 140 when 'siege_workshop' then 170 when 'forge' then 100 when 'market' then 85 when 'beast_palace' then 160 else 100 end)*scale);
  w:=ceil((case p_target when 'castle' then 70 when 'farm' then 20 when 'mine' then 15 when 'sawmill' then 15 when 'hospital' then 25 when 'academy' then 40 when 'barracks' then 25 when 'archery' then 25 when 'stable' then 40 when 'siege_workshop' then 50 when 'forge' then 25 when 'market' then 30 when 'beast_palace' then 45 when 'quarry' then 30 else 0 end)*scale);
  v_cost_wood:=ceil((case p_target when 'castle' then 90 when 'farm' then 15 when 'mine' then 25 when 'wall' then 45 when 'hospital' then 35 when 'academy' then 65 when 'barracks' then 60 when 'archery' then 55 when 'stable' then 85 when 'siege_workshop' then 110 when 'forge' then 70 when 'market' then 50 when 'beast_palace' then 95 when 'quarry' then 60 else 0 end)*scale);
  v_iron:=ceil((case p_target when 'castle' then 30 when 'mine' then 10 when 'wall' then 15 when 'hospital' then 20 when 'academy' then 35 when 'barracks' then 30 when 'archery' then 25 when 'stable' then 45 when 'siege_workshop' then 60 when 'forge' then 40 when 'market' then 15 when 'beast_palace' then 55 when 'quarry' then 20 else 0 end)*scale);
  v_stone:=case when p_target='quarry' then ceil(8*scale) else 0 end;
  secs:=least(7200,45+lv*15+floor(power(lv::numeric,1.25)*4)::integer);
 elsif p_type='train' then
  if p_target='cavalry' and clv<2 then raise exception 'يتطلب تدريب الفرسان ترقية القصر الرئيسي إلى المستوى 2';end if;
  if p_target='siege' and clv<3 then raise exception 'يتطلب مصنع آلات الحصار ترقية القصر إلى المستوى 3';end if;
  if p_target not in ('infantry','archers','cavalry','siege') then raise exception 'وحدة غير معروفة';end if;
  lv:=1;next_level:=1;g:=case p_target when 'infantry' then 18 when 'archers' then 25 when 'cavalry' then 45 else 70 end;
  w:=case p_target when 'infantry' then 12 when 'archers' then 15 when 'cavalry' then 22 else 35 end;
  v_cost_wood:=case p_target when 'archers' then 4 when 'siege' then 55 else 0 end;v_iron:=0;v_stone:=0;
  secs:=case p_target when 'infantry' then 12 when 'archers' then 16 when 'cavalry' then 24 else 55 end;
 else raise exception 'نوع أمر غير معروف';end if;
 if c.gold<g or c.wheat<w or c.wood<v_cost_wood or c.iron<v_iron or c.stone<v_stone then raise exception 'الموارد غير كافية';end if;
 update public.commanders set gold=gold-g,wheat=wheat-w,wood=wood-v_cost_wood,iron=iron-v_iron,stone=stone-v_stone,updated_at=now() where user_id=u returning * into c;
 insert into public.game_action_jobs(user_id,job_type,target,target_level,started_at,completes_at,duration_seconds)
 values(u,p_type,p_target,next_level,now(),now()+make_interval(secs=>secs),secs) returning * into j;
 return jsonb_build_object('job_type',j.job_type,'target',j.target,'target_level',j.target_level,'started_at',j.started_at,'completes_at',j.completes_at,'duration_seconds',j.duration_seconds,
 'gold',c.gold,'wheat',c.wheat,'wood',c.wood,'iron',c.iron,'stone',c.stone);
end $$;
create or replace function public.start_game_action_job(p_type text,p_target text)
returns jsonb language sql set search_path=public,private,pg_temp as $$ select private.start_game_action_job(p_type,p_target) $$;
create or replace function public.upgrade_advanced_building(p_building_id text)
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
begin return private.start_game_action_job('build',case when p_building_id='palace' then 'castle' else p_building_id end);end $$;

create or replace function public.upgrade_companion_beast(p_beast_id text,p_track text)
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid();c public.commanders%rowtype;p private.player_beast_progress%rowtype;v_cost bigint;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة';end if;
 select * into c from public.commanders where user_id=u for update;if not found then raise exception 'أنشئ مملكتك أولاً';end if;
 insert into private.player_beast_progress(user_id,beast_id) values(u,p_beast_id) on conflict do nothing;
 select * into p from private.player_beast_progress where user_id=u and beast_id=p_beast_id for update;
 if p_track='level' then
  if p.beast_level>=100 then raise exception 'وصل الحيوان إلى المستوى الأقصى 100';end if;
  if p.beast_level>=c.castle_level then raise exception 'يتطلب تطوير الحيوان رفع مستوى القلعة إلى % أولاً',p.beast_level+1;end if;
  v_cost:=greatest(120,p.beast_level*120);if c.gold<v_cost or c.iron<p.beast_level*8 then raise exception 'الموارد غير كافية: ذهب وحديد';end if;
  update public.commanders set gold=gold-v_cost,iron=iron-p.beast_level*8 where user_id=u;
  update private.player_beast_progress set beast_level=beast_level+1,updated_at=now() where user_id=u and beast_id=p_beast_id;
 elsif p_track='quality' then
  if p.quality_level>=10 then raise exception 'وصلت الجودة إلى المستوى الأقصى';end if;v_cost:=p.quality_level*8;
  if c.hero_medals<v_cost then raise exception 'ميداليات الأبطال غير كافية';end if;
  update public.commanders set hero_medals=hero_medals-v_cost where user_id=u;
  update private.player_beast_progress set quality_level=quality_level+1,updated_at=now() where user_id=u and beast_id=p_beast_id;
 elsif p_track='skill' then
  if p.skill_level>=20 then raise exception 'وصلت المهارة إلى المستوى الأقصى';end if;v_cost:=p.skill_level*5;
  if c.gems<v_cost then raise exception 'الجواهر غير كافية';end if;
  update public.commanders set gems=gems-v_cost where user_id=u;
  update private.player_beast_progress set skill_level=skill_level+1,updated_at=now() where user_id=u and beast_id=p_beast_id;
 else raise exception 'مسار التطوير غير صالح';end if;
 return public.get_war_council_state();
end $$;
