-- Persistent world map, resource sites, bandit camps, and server-timed marches.
alter table public.commanders
  add column if not exists world_x integer not null default 0,
  add column if not exists world_y integer not null default 0,
  add column if not exists leader_xp jsonb not null default '{}'::jsonb;

create or replace function private.assign_world_position()
returns trigger language plpgsql set search_path=public,pg_temp as $$
declare hx bigint; hy bigint;
begin
  if tg_op='INSERT' or new.region is distinct from old.region or new.world_x=0 or new.world_y=0 then
    hx:=mod(abs(hashtextextended(new.user_id::text,17)),320);
    hy:=mod(abs(hashtextextended(new.user_id::text,29)),260);
    if coalesce(new.region,'مصر')='مصر' then new.world_x:=180+hx; new.world_y:=590+hy;
    elsif new.region='الشام' then new.world_x:=650+hx; new.world_y:=180+hy;
    else new.world_x:=1080+hx; new.world_y:=410+hy; end if;
  end if;
  return new;
end $$;
drop trigger if exists commanders_world_position on public.commanders;
create trigger commanders_world_position before insert or update of region,world_x,world_y
on public.commanders for each row execute function private.assign_world_position();
update public.commanders set world_x=0,world_y=0 where world_x=0 or world_y=0;

create table if not exists public.world_locations (
 id uuid primary key default gen_random_uuid(),code text not null unique,name text not null,
 location_type text not null check(location_type in ('gold','wheat','wood','bandit')),
 x integer not null check(x between 40 and 1560),y integer not null check(y between 40 and 960),
 level integer not null default 1 check(level between 1 and 10),
 resource_type text check(resource_type in ('gold','wheat','wood')),
 enemy_power integer not null default 0 check(enemy_power>=0),
 gather_seconds integer not null default 75 check(gather_seconds between 30 and 900),
 available_at timestamptz not null default now(),
 occupied_by uuid references public.commanders(user_id) on delete set null,
 occupied_until timestamptz,created_at timestamptz not null default now()
);
create index if not exists world_locations_type_idx on public.world_locations(location_type,level);
create index if not exists world_locations_available_idx on public.world_locations(available_at);
insert into public.world_locations(code,name,location_type,x,y,level,resource_type,enemy_power,gather_seconds) values
('gold-eg-1','منجم الذهب · وادي النيل','gold',330,700,1,'gold',0,75),
('gold-eg-2','منجم الذهب · الفيوم','gold',470,820,2,'gold',0,90),
('wheat-eg-1','حقول القمح · الدلتا','wheat',190,570,1,'wheat',0,75),
('wheat-eg-2','حقول القمح · الصعيد','wheat',520,880,2,'wheat',0,90),
('wood-eg-1','غابة الأخشاب · سيناء','wood',520,620,1,'wood',0,75),
('bandit-eg-1','معسكر قطاع الطرق · الواحات','bandit',130,800,1,null,65,60),
('bandit-eg-2','حصن اللصوص · شرق النيل','bandit',590,760,2,null,145,60),
('gold-sh-1','منجم الذهب · حوران','gold',770,350,2,'gold',0,90),
('gold-sh-2','منجم الذهب · أطراف دمشق','gold',930,240,3,'gold',0,120),
('wheat-sh-1','سهول القمح · حلب','wheat',690,190,2,'wheat',0,90),
('wood-sh-1','غابة الأرز · لبنان','wood',610,420,2,'wood',0,90),
('bandit-sh-1','معسكر قطاع الطرق · البادية','bandit',1030,350,2,null,170,60),
('bandit-sh-2','قلعة اللصوص · شمال الشام','bandit',820,110,3,null,260,75),
('gold-jz-1','منجم الذهب · الموصل','gold',1190,470,3,'gold',0,120),
('gold-jz-2','منجم الذهب · الجزيرة العليا','gold',1420,620,4,'gold',0,150),
('wheat-jz-1','حقول القمح · الرقة','wheat',1100,300,3,'wheat',0,120),
('wood-jz-1','غابة الأخشاب · دجلة','wood',1320,790,3,'wood',0,120),
('bandit-jz-1','معسكر قطاع الطرق · الجزيرة','bandit',1490,390,3,null,310,75),
('bandit-jz-2','حصن قطاع الطرق · الفرات','bandit',1030,690,4,null,430,90),
('gold-mid-1','منجم الذهب · طريق القوافل','gold',850,610,2,'gold',0,90),
('wheat-mid-1','مزارع القمح · السهول','wheat',760,760,1,'wheat',0,75),
('wood-mid-1','غابة السرو · الجبال','wood',980,130,3,'wood',0,120),
('bandit-mid-1','وكر الغزاة · الطريق القديم','bandit',390,330,2,null,185,60),
('bandit-mid-2','حصن الغزاة · الممر الجبلي','bandit',1260,170,4,null,480,90)
on conflict(code) do nothing;

create table if not exists public.world_marches (
 id uuid primary key default gen_random_uuid(),
 owner_id uuid not null references public.commanders(user_id) on delete cascade,
 march_type text not null check(march_type in ('gather','attack','scout')),
 target_location_id uuid references public.world_locations(id) on delete set null,
 target_player_id uuid references public.commanders(user_id) on delete set null,
 target_name text not null,leader_id text not null,units jsonb not null default '{}'::jsonb,
 troop_power integer not null default 0,origin_x integer not null,origin_y integer not null,
 target_x integer not null,target_y integer not null,
 status text not null default 'marching' check(status in ('marching','gathering','returning','completed')),
 depart_at timestamptz not null default now(),arrives_at timestamptz not null,
 gather_until timestamptz not null,returns_at timestamptz not null,
 completed_at timestamptz,result jsonb not null default '{}'::jsonb,created_at timestamptz not null default now()
);
create index if not exists world_marches_owner_active_idx on public.world_marches(owner_id,status,returns_at);
create index if not exists world_marches_location_idx on public.world_marches(target_location_id,status);
alter table public.world_locations enable row level security;
alter table public.world_marches enable row level security;
revoke all on public.world_locations,public.world_marches from anon,authenticated;

create or replace function private.advance_my_world_marches()
returns void language plpgsql security definer set search_path=public,private,pg_temp as $$
declare
 u uuid:=auth.uid();m public.world_marches%rowtype;loc public.world_locations%rowtype;
 c public.commanders%rowtype;d public.commanders%rowtype;won boolean;enemy integer;xp_gain integer;
 loot jsonb;survivors jsonb;inf integer;arc integer;cav integer;loss_rate numeric;
 g integer;w integer;v_wood integer;dp integer;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 for m in select * from public.world_marches where owner_id=u and status<>'completed' order by created_at for update loop
  loss_rate:=null;loot:='{}'::jsonb;xp_gain:=0;enemy:=0;
  if m.status='marching' and m.arrives_at<=now() then
   if m.march_type='gather' then update public.world_marches set status='gathering' where id=m.id;
   elsif m.march_type='scout' then
    if m.target_player_id is not null then
     select * into d from public.commanders where user_id=m.target_player_id;
     enemy:=coalesce((d.units->>'infantry')::int,0)*12+coalesce((d.units->>'archers')::int,0)*17+coalesce((d.units->>'cavalry')::int,0)*32;
    else select * into loc from public.world_locations where id=m.target_location_id;enemy:=coalesce(loc.enemy_power,0);end if;
    update public.world_marches set status='returning',result=jsonb_build_object('scouted',true,'enemy_power',enemy,'xp',5,'loot','{}'::jsonb) where id=m.id;
   else
    select * into c from public.commanders where user_id=u for update;
    inf:=coalesce((m.units->>'infantry')::int,0);arc:=coalesce((m.units->>'archers')::int,0);cav:=coalesce((m.units->>'cavalry')::int,0);
    if m.target_location_id is not null then
     select * into loc from public.world_locations where id=m.target_location_id for update;
     if loc.location_type='bandit' then
      enemy:=loc.enemy_power;won:=m.troop_power>=enemy;xp_gain:=case when won then 55*loc.level else 18*loc.level end;
      if won then loot:=jsonb_build_object('gold',60*loc.level,'wheat',35*loc.level,'wood',25*loc.level);loss_rate:=0.08;else loss_rate:=0.35;end if;
     end if;
    elsif m.target_player_id is not null then
     select * into d from public.commanders where user_id=m.target_player_id for update;
     if not found then raise exception 'القلعة المستهدفة لم تعد موجودة';end if;
     dp:=coalesce((d.units->>'infantry')::int,0)*12+coalesce((d.units->>'archers')::int,0)*17+coalesce((d.units->>'cavalry')::int,0)*32
       +floor(coalesce((d.buildings->>'wall')::int,1)*35*0.25)::int;
     dp:=round(dp*(1+coalesce((select t.bonus_percent from public.tribe_members tm join public.tribes t on t.id=tm.tribe_id where tm.user_id=d.user_id),0)/100.0)
       *(1+private.active_leader_bonus(d.active_leaders,'defense')/100.0))::int;
     enemy:=dp;
     if d.peace_shield_until>now() then won:=false;xp_gain:=0;loss_rate:=0;
     else
      won:=m.troop_power>dp;xp_gain:=case when won then 90 else 25 end;
      if won then
       loot:=jsonb_build_object('gold',least(100,d.gold/10),'wheat',least(80,d.wheat/10),'wood',least(60,d.wood/10));
       update public.commanders set gold=gold-(loot->>'gold')::int,wheat=wheat-(loot->>'wheat')::int,wood=wood-(loot->>'wood')::int,
        units=jsonb_set(units,'{infantry}',to_jsonb(greatest(0,coalesce((units->>'infantry')::int,0)-1))),updated_at=now() where user_id=d.user_id;
      end if;
      loss_rate:=case when won then 0.08 else 0.35 end;
     end if;
     insert into public.battle_reports(attacker_id,defender_id,battle_type,attacker_name,defender_name,result,attacker_power,defender_power,loot)
     values(u,d.user_id,'pvp',c.commander_name,d.kingdom_name,case when won then 'victory' else 'defeat' end,m.troop_power,dp,loot);
    end if;
    loss_rate:=coalesce(loss_rate,case when won then 0.08 else 0.35 end);
    survivors:=jsonb_build_object('infantry',greatest(0,inf-ceil(inf*loss_rate)::int),'archers',greatest(0,arc-ceil(arc*loss_rate)::int),'cavalry',greatest(0,cav-ceil(cav*loss_rate)::int));
    update public.world_marches set status='returning',result=jsonb_build_object('won',won,'enemy_power',enemy,'loot',loot,'xp',xp_gain,'survivors',survivors) where id=m.id;
   end if;
  elsif m.status='gathering' and m.gather_until<=now() then update public.world_marches set status='returning' where id=m.id;
  elsif m.status='returning' and m.returns_at<=now() then
   select * into c from public.commanders where user_id=u for update;loot:=coalesce(m.result->'loot','{}'::jsonb);
   if m.march_type='gather' then
    select * into loc from public.world_locations where id=m.target_location_id;
    if loc.resource_type='gold' then loot:=jsonb_build_object('gold',120*loc.level);
    elsif loc.resource_type='wheat' then loot:=jsonb_build_object('wheat',180*loc.level);
    else loot:=jsonb_build_object('wood',130*loc.level);end if;
    xp_gain:=8*loc.level;survivors:=m.units;
   else xp_gain:=coalesce((m.result->>'xp')::int,0);survivors:=coalesce(m.result->'survivors',m.units);end if;
   g:=coalesce((loot->>'gold')::int,0);w:=coalesce((loot->>'wheat')::int,0);v_wood:=coalesce((loot->>'wood')::int,0);
   update public.commanders set gold=public.commanders.gold+g,wheat=public.commanders.wheat+w,wood=public.commanders.wood+v_wood,
    units=jsonb_build_object('infantry',coalesce((units->>'infantry')::int,0)+coalesce((survivors->>'infantry')::int,0),
     'archers',coalesce((units->>'archers')::int,0)+coalesce((survivors->>'archers')::int,0),
     'cavalry',coalesce((units->>'cavalry')::int,0)+coalesce((survivors->>'cavalry')::int,0)),
    xp=xp+xp_gain,leader_xp=jsonb_set(coalesce(leader_xp,'{}'::jsonb),array[m.leader_id],to_jsonb(coalesce((leader_xp->>m.leader_id)::int,0)+xp_gain),true),updated_at=now()
   where user_id=u;
   if m.target_location_id is not null then update public.world_locations set occupied_by=null,occupied_until=null,
    available_at=now()+case when location_type='bandit' then interval '10 minutes' else interval '3 minutes' end
    where id=m.target_location_id and occupied_by=u;end if;
   update public.world_marches set status='completed',completed_at=now(),result=result||jsonb_build_object('loot',loot,'xp',xp_gain,'survivors',survivors) where id=m.id;
  end if;
 end loop;
end $$;

create or replace function private.dispatch_world_march(p_type text,p_target_id uuid default null,p_target_player_id uuid default null,p_leader_id text default null,p_units jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare
 u uuid:=auth.uid();c public.commanders%rowtype;d public.commanders%rowtype;loc public.world_locations%rowtype;m public.world_marches%rowtype;
 inf integer;arc integer;cav integer;troop integer;bonus integer:=0;dist numeric;travel integer;gather_secs integer:=0;
 tx integer;ty integer;target_label text;target_type text;now_at timestamptz:=now();
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة';end if;
 if p_type not in ('gather','attack','scout') then raise exception 'نوع المهمة غير معروف';end if;
 perform private.advance_my_world_marches();
 select * into c from public.commanders where user_id=u for update;if not found then raise exception 'أنشئ مملكتك أولاً';end if;
 if p_leader_id is null or coalesce((c.leaders->>p_leader_id)::int,0)<=0 then raise exception 'اختر قائداً تمتلكه';end if;
 inf:=greatest(0,coalesce((p_units->>'infantry')::int,0));arc:=greatest(0,coalesce((p_units->>'archers')::int,0));cav:=greatest(0,coalesce((p_units->>'cavalry')::int,0));
 if inf+arc+cav=0 then raise exception 'اختر جندياً واحداً على الأقل';end if;
 if inf>coalesce((c.units->>'infantry')::int,0) or arc>coalesce((c.units->>'archers')::int,0) or cav>coalesce((c.units->>'cavalry')::int,0) then raise exception 'عدد الجنود المختار أكبر من المتاح في القلعة';end if;
 bonus:=case p_leader_id when 'saladin' then 10 when 'taqi' then 8 when 'lu_lu' then 6 else 0 end;
 troop:=round((inf*12+arc*17+cav*32)*(1+bonus/100.0))::int;
 if p_target_player_id is not null then
  if p_target_id is not null or p_target_player_id=u then raise exception 'هدف القلعة غير صالح';end if;
  select * into d from public.commanders where user_id=p_target_player_id;if not found then raise exception 'القلعة المستهدفة غير موجودة';end if;
  if d.peace_shield_until>now() and p_type<>'scout' then raise exception 'هذه القلعة محمية بدرع السلام';end if;
  if p_type='gather' then raise exception 'لا يمكن جمع الموارد من قلعة لاعب';end if;
  tx:=d.world_x;ty:=d.world_y;target_label:=d.kingdom_name;target_type:='player';
  if p_type='attack' and c.last_pvp_at is not null and c.last_pvp_at>now()-interval '5 minutes' then raise exception 'انتظر خمس دقائق قبل الهجوم التالي';end if;
 else
  if p_target_id is null then raise exception 'اختر هدفاً على الخريطة';end if;
  select * into loc from public.world_locations where id=p_target_id for update;if not found then raise exception 'الموقع لم يعد موجوداً';end if;
  if loc.available_at>now() then raise exception 'هذا الموقع يجدد موارده حالياً';end if;
  if loc.occupied_until>now() then raise exception 'هناك فيلق آخر في هذا الموقع حتى انتهاء مهمته';end if;
  if p_type='gather' and loc.location_type='bandit' then raise exception 'هذا معسكر أعداء ويحتاج إلى هجوم';end if;
  if p_type='attack' and loc.location_type<>'bandit' then raise exception 'اختر معسكر قطاع طرق للهجوم';end if;
  tx:=loc.x;ty:=loc.y;target_label:=loc.name;target_type:=loc.location_type;gather_secs:=case when p_type='gather' then loc.gather_seconds else 0 end;
 end if;
 dist:=sqrt(power((tx-c.world_x)::numeric,2)+power((ty-c.world_y)::numeric,2));travel:=greatest(12,least(180,round(dist/22)::int+12));
 if p_type='gather' then update public.world_locations set occupied_by=u,occupied_until=now_at+make_interval(secs=>travel*2+gather_secs) where id=p_target_id;
 elsif p_target_id is not null then update public.world_locations set occupied_by=u,occupied_until=now_at+make_interval(secs=>travel*2) where id=p_target_id;end if;
 update public.commanders set units=jsonb_build_object('infantry',coalesce((units->>'infantry')::int,0)-inf,'archers',coalesce((units->>'archers')::int,0)-arc,'cavalry',coalesce((units->>'cavalry')::int,0)-cav),
  last_pvp_at=case when p_target_player_id is not null and p_type='attack' then now() else last_pvp_at end where user_id=u;
 insert into public.world_marches(owner_id,march_type,target_location_id,target_player_id,target_name,leader_id,units,troop_power,origin_x,origin_y,target_x,target_y,status,depart_at,arrives_at,gather_until,returns_at)
 values(u,p_type,p_target_id,p_target_player_id,target_label,p_leader_id,jsonb_build_object('infantry',inf,'archers',arc,'cavalry',cav),troop,c.world_x,c.world_y,tx,ty,'marching',
  now_at,now_at+make_interval(secs=>travel),now_at+make_interval(secs=>travel+gather_secs),now_at+make_interval(secs=>travel*2+gather_secs)) returning * into m;
 return jsonb_build_object('id',m.id,'target_name',target_label,'travel_seconds',travel,'gather_seconds',gather_secs,'arrives_at',m.arrives_at,'returns_at',m.returns_at,'troop_power',troop,'target_type',target_type);
end $$;

create or replace function private.get_world_map()
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid();result jsonb;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة';end if;perform private.advance_my_world_marches();
 select jsonb_build_object(
  'server_now',now(),
  'players',coalesce((select jsonb_agg(jsonb_build_object('user_id',c.user_id,'commander_name',c.commander_name,'kingdom_name',c.kingdom_name,
   'level',c.level,'castle_level',c.castle_level,'stage',c.stage,'army_power',
   round((coalesce((c.units->>'infantry')::int,0)*12+coalesce((c.units->>'archers')::int,0)*17+coalesce((c.units->>'cavalry')::int,0)*32+floor(coalesce((c.buildings->>'wall')::int,1)*35*0.25))
    *(1+coalesce(t.bonus_percent,0)/100.0)*(1+private.active_leader_bonus(c.active_leaders,'power')/100.0))::int,
   'tribe_name',t.name,'tribe_emblem',t.emblem,'shield_until',c.peace_shield_until,'x',c.world_x,'y',c.world_y) order by c.level desc,c.xp desc)
   from public.commanders c left join public.tribe_members tm on tm.user_id=c.user_id left join public.tribes t on t.id=tm.tribe_id),'[]'::jsonb),
  'locations',coalesce((select jsonb_agg(jsonb_build_object('id',l.id,'code',l.code,'name',l.name,'type',l.location_type,'resource_type',l.resource_type,
   'level',l.level,'enemy_power',l.enemy_power,'x',l.x,'y',l.y,'gather_seconds',l.gather_seconds,'available_at',l.available_at,
   'occupied_until',l.occupied_until,'occupied',l.occupied_until>now()) order by l.code) from public.world_locations l),'[]'::jsonb),
  'marches',coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'type',m.march_type,'target_name',m.target_name,'leader_id',m.leader_id,'units',m.units,
   'troop_power',m.troop_power,'origin_x',m.origin_x,'origin_y',m.origin_y,'target_x',m.target_x,'target_y',m.target_y,'status',m.status,
   'depart_at',m.depart_at,'arrives_at',m.arrives_at,'gather_until',m.gather_until,'returns_at',m.returns_at,'result',m.result)
   order by m.created_at desc) from public.world_marches m where m.owner_id=u and m.status<>'completed'),'[]'::jsonb)
 ) into result;return result;
end $$;

create or replace function public.get_world_map() returns jsonb language sql security invoker set search_path=public,private,pg_temp as $$ select private.get_world_map() $$;
create or replace function public.dispatch_world_march(p_type text,p_target_id uuid default null,p_target_player_id uuid default null,p_leader_id text default null,p_units jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path=public,private,pg_temp as $$ select private.dispatch_world_march(p_type,p_target_id,p_target_player_id,p_leader_id,p_units) $$;
revoke all on function private.assign_world_position(),private.advance_my_world_marches(),private.dispatch_world_march(text,uuid,uuid,text,jsonb),private.get_world_map() from public,anon;
grant execute on function private.advance_my_world_marches(),private.dispatch_world_march(text,uuid,uuid,text,jsonb),private.get_world_map() to authenticated;
revoke all on function public.get_world_map(),public.dispatch_world_march(text,uuid,uuid,text,jsonb) from public,anon;
grant execute on function public.get_world_map(),public.dispatch_world_march(text,uuid,uuid,text,jsonb) to authenticated;
