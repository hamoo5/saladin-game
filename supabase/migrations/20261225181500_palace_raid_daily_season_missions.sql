-- Palace War, tribe-wide Crusade Rally and daily/season mission systems.
-- All player-facing mutations are routed through authenticated RPC wrappers.
create table if not exists public.palace_war_state (
 id smallint primary key check(id=1), cycle_no integer not null default 1,
 starts_at timestamptz not null default now(), ends_at timestamptz not null default(now()+interval '7 days'),
 winner_tribe_id uuid, sultan_user_id uuid, settled_at timestamptz, updated_at timestamptz not null default now()
);
insert into public.palace_war_state(id) values(1) on conflict(id) do nothing;
create table if not exists public.palace_royal_titles (
 cycle_no integer not null, title_key text not null check(title_key in('scholar','engineer','general','commander')),
 user_id uuid not null references auth.users(id) on delete cascade,
 assigned_by uuid not null references auth.users(id), assigned_at timestamptz not null default now(),
 primary key(cycle_no,title_key), unique(cycle_no,user_id)
);
create table if not exists public.palace_reward_grants (
 cycle_no integer not null, user_id uuid not null references auth.users(id) on delete cascade,
 reward_type text not null check(reward_type in('conqueror','royal_chest')),
 granted_by uuid, granted_at timestamptz not null default now(), primary key(cycle_no,user_id,reward_type)
);
create table if not exists public.tribe_crusade_raids (
 id uuid primary key default gen_random_uuid(), tribe_id uuid not null references public.tribes(id) on delete cascade,
 cycle_no bigint not null, boss_name text not null default 'قائد الحملة الصليبية',
 max_hp bigint not null default 150000, current_hp bigint not null default 150000,
 status text not null default 'gathering' check(status in('gathering','battle','defeated','expired')),
 creator_id uuid not null references auth.users(id), created_at timestamptz not null default now(),
 gather_ends_at timestamptz not null, ends_at timestamptz not null, rewarded_at timestamptz, updated_at timestamptz not null default now()
);
create unique index if not exists tribe_crusade_one_active_idx on public.tribe_crusade_raids(tribe_id) where status in('gathering','battle');
create table if not exists public.tribe_crusade_raid_members (
 raid_id uuid not null references public.tribe_crusade_raids(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete cascade, commander_name text not null,
 troop_power integer not null check(troop_power>0), units jsonb not null default '{}'::jsonb,
 damage bigint not null default 0, last_attack_at timestamptz, joined_at timestamptz not null default now(),
 primary key(raid_id,user_id)
);
create index if not exists tribe_crusade_members_user_idx on public.tribe_crusade_raid_members(user_id);
create table if not exists public.game_mission_progress (
 user_id uuid not null references auth.users(id) on delete cascade,
 period_type text not null check(period_type in('daily','season')), period_key text not null,
 progress jsonb not null default '{}'::jsonb, claimed jsonb not null default '[]'::jsonb,
 updated_at timestamptz not null default now(), primary key(user_id,period_type,period_key)
);
create index if not exists game_mission_progress_period_idx on public.game_mission_progress(period_type,period_key);

alter table public.palace_war_state enable row level security;
alter table public.palace_royal_titles enable row level security;
alter table public.palace_reward_grants enable row level security;
alter table public.tribe_crusade_raids enable row level security;
alter table public.tribe_crusade_raid_members enable row level security;
alter table public.game_mission_progress enable row level security;
revoke all on public.palace_war_state,public.palace_royal_titles,public.palace_reward_grants,
 public.tribe_crusade_raids,public.tribe_crusade_raid_members,public.game_mission_progress from anon,authenticated;

create or replace function private.ensure_palace_cycle()
returns public.palace_war_state language plpgsql security definer set search_path=''
as $$
declare v public.palace_war_state%rowtype; owner_id uuid; sultan_id uuid;
begin
 select * into v from public.palace_war_state where id=1 for update;
 if not found then insert into public.palace_war_state(id) values(1) returning * into v; end if;
 if v.ends_at<=now() and v.settled_at is null then
  select f.owner_tribe_id into owner_id from public.strategic_forts f where f.id='royal_palace';
  if owner_id is not null then
   select t.leader_id into sultan_id from public.tribes t where t.id=owner_id;
   update public.commanders c set gems=c.gems+100,hero_xp_books=c.hero_xp_books+5,
    forge_materials=coalesce(c.forge_materials,'{}'::jsonb)||jsonb_build_object(
     'iron',coalesce((c.forge_materials->>'iron')::int,0)+20,
     'leather',coalesce((c.forge_materials->>'leather')::int,0)+10,
     'wood',coalesce((c.forge_materials->>'wood')::int,0)+10),updated_at=now()
   from public.tribe_members tm where tm.tribe_id=owner_id and tm.user_id=c.user_id;
   insert into public.palace_reward_grants(cycle_no,user_id,reward_type)
   select v.cycle_no,tm.user_id,'conqueror' from public.tribe_members tm where tm.tribe_id=owner_id on conflict do nothing;
  end if;
  update public.palace_war_state set winner_tribe_id=owner_id,sultan_user_id=sultan_id,settled_at=now(),updated_at=now()
   where id=1 returning * into v;
 end if;
 -- The finished cycle remains available for 24 hours for royal appointments and chest distribution.
 if v.settled_at is not null and v.settled_at<=now()-interval '24 hours' then
  update public.palace_war_state set cycle_no=cycle_no+1,starts_at=ends_at,ends_at=ends_at+interval '7 days',
   winner_tribe_id=null,sultan_user_id=null,settled_at=null,updated_at=now() where id=1 returning * into v;
 end if;
 return v;
end $$;

create or replace function private.get_palace_war()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v public.palace_war_state%rowtype; f public.strategic_forts%rowtype; titles jsonb;
begin
 if auth.uid() is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 v:=private.ensure_palace_cycle();
 select * into f from public.strategic_forts where id='royal_palace';
 select coalesce(jsonb_agg(jsonb_build_object('title_key',t.title_key,'user_id',t.user_id,'commander_name',c.commander_name) order by t.title_key),'[]'::jsonb)
 into titles from public.palace_royal_titles t left join public.commanders c on c.user_id=t.user_id where t.cycle_no=v.cycle_no;
 return jsonb_build_object('cycle_no',v.cycle_no,'starts_at',v.starts_at,'ends_at',v.ends_at,
  'seconds_left',greatest(0,extract(epoch from(v.ends_at-now()))::bigint),
  'owner_tribe_id',f.owner_tribe_id,'owner_tribe_name',(select name from public.tribes where id=f.owner_tribe_id),
  'sultan_user_id',v.sultan_user_id,'winner_tribe_id',v.winner_tribe_id,'settled_at',v.settled_at,
  'garrison_power',f.garrison_power,'titles',titles,'is_sultan',v.sultan_user_id=auth.uid(),
  'my_tribe_id',(select tribe_id from public.tribe_members where user_id=auth.uid() limit 1));
end $$;

create or replace function private.assign_palace_title(p_title_key text,p_target_user_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v public.palace_war_state%rowtype;
begin
 if auth.uid() is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 v:=private.ensure_palace_cycle();
 if v.sultan_user_id is distinct from auth.uid() then raise exception 'صلاحية التعيين للسلطان الحالي فقط'; end if;
 if p_title_key not in('scholar','engineer','general','commander') then raise exception 'اللقب غير صالح'; end if;
 if not exists(select 1 from public.commanders where user_id=p_target_user_id) then raise exception 'القائد المستهدف غير موجود'; end if;
 insert into public.palace_royal_titles(cycle_no,title_key,user_id,assigned_by)
 values(v.cycle_no,p_title_key,p_target_user_id,auth.uid())
 on conflict(cycle_no,title_key) do update set user_id=excluded.user_id,assigned_by=excluded.assigned_by,assigned_at=now();
 return private.get_palace_war();
end $$;

create or replace function private.distribute_palace_chest(p_target_user_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v public.palace_war_state%rowtype; player_name text;
begin
 v:=private.ensure_palace_cycle();
 if v.sultan_user_id is distinct from auth.uid() then raise exception 'توزيع الصناديق من صلاحية السلطان فقط'; end if;
 if not exists(select 1 from public.commanders where user_id=p_target_user_id) then raise exception 'اللاعب غير موجود'; end if;
 insert into public.palace_reward_grants(cycle_no,user_id,reward_type,granted_by)
 values(v.cycle_no,p_target_user_id,'royal_chest',auth.uid()) on conflict do nothing;
 if not found then raise exception 'سبق توزيع الصندوق لهذا اللاعب في هذه الدورة'; end if;
 update public.commanders set gems=gems+25,hero_xp_books=hero_xp_books+2,
  forge_materials=coalesce(forge_materials,'{}'::jsonb)||jsonb_build_object(
   'iron',coalesce((forge_materials->>'iron')::int,0)+5,
   'leather',coalesce((forge_materials->>'leather')::int,0)+3),updated_at=now()
 where user_id=p_target_user_id returning commander_name into player_name;
 return jsonb_build_object('user_id',p_target_user_id,'commander_name',player_name,'gems',25,'hero_xp_books',2,'iron',5,'leather',3);
end $$;

create or replace function private.create_tribe_crusade_raid(p_units jsonb)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare u uuid:=auth.uid(); tm public.tribe_members%rowtype; c public.commanders%rowtype; r public.tribe_crusade_raids%rowtype;
 inf int; ar int; cav int; p int;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into tm from public.tribe_members where user_id=u;
 if not found then raise exception 'انضم إلى قبيلة أولاً'; end if;
 select * into c from public.commanders where user_id=u for update;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 inf:=greatest(0,coalesce((p_units->>'infantry')::int,0)); ar:=greatest(0,coalesce((p_units->>'archers')::int,0)); cav:=greatest(0,coalesce((p_units->>'cavalry')::int,0));
 if inf+ar+cav=0 or inf>coalesce((c.units->>'infantry')::int,0) or ar>coalesce((c.units->>'archers')::int,0) or cav>coalesce((c.units->>'cavalry')::int,0) then raise exception 'أعداد الجنود غير صالحة'; end if;
 p:=inf*12+ar*17+cav*32;
 insert into public.tribe_crusade_raids(tribe_id,cycle_no,creator_id,gather_ends_at,ends_at)
 values(tm.tribe_id,coalesce((select max(cycle_no)+1 from public.tribe_crusade_raids where tribe_id=tm.tribe_id),1),u,now()+interval '5 minutes',now()+interval '45 minutes') returning * into r;
 insert into public.tribe_crusade_raid_members(raid_id,user_id,commander_name,troop_power,units)
 values(r.id,u,c.commander_name,p,jsonb_build_object('infantry',inf,'archers',ar,'cavalry',cav));
 return jsonb_build_object('raid_id',r.id,'gather_ends_at',r.gather_ends_at,'current_hp',r.current_hp,'max_hp',r.max_hp,'troop_power',p);
end $$;

create or replace function private.join_tribe_crusade_raid(p_raid_id uuid,p_units jsonb)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare u uuid:=auth.uid(); tm public.tribe_members%rowtype; c public.commanders%rowtype; r public.tribe_crusade_raids%rowtype;
 inf int; ar int; cav int; p int;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into tm from public.tribe_members where user_id=u;
 if not found then raise exception 'انضم إلى قبيلة أولاً'; end if;
 select * into r from public.tribe_crusade_raids where id=p_raid_id for update;
 if not found or r.status<>'gathering' or r.gather_ends_at<=now() then raise exception 'انتهى وقت الانضمام للحشد'; end if;
 if r.tribe_id<>tm.tribe_id then raise exception 'هذا الحشد لقبيلتك فقط'; end if;
 select * into c from public.commanders where user_id=u for update;
 inf:=greatest(0,coalesce((p_units->>'infantry')::int,0)); ar:=greatest(0,coalesce((p_units->>'archers')::int,0)); cav:=greatest(0,coalesce((p_units->>'cavalry')::int,0));
 if inf+ar+cav=0 or inf>coalesce((c.units->>'infantry')::int,0) or ar>coalesce((c.units->>'archers')::int,0) or cav>coalesce((c.units->>'cavalry')::int,0) then raise exception 'أعداد الجنود غير صالحة'; end if;
 p:=inf*12+ar*17+cav*32;
 insert into public.tribe_crusade_raid_members(raid_id,user_id,commander_name,troop_power,units)
 values(r.id,u,c.commander_name,p,jsonb_build_object('infantry',inf,'archers',ar,'cavalry',cav));
 return jsonb_build_object('joined',true,'troop_power',p);
end $$;

create or replace function private.get_tribe_crusade_raid()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare u uuid:=auth.uid(); tm public.tribe_members%rowtype; r public.tribe_crusade_raids%rowtype; members jsonb;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into tm from public.tribe_members where user_id=u;
 if not found then return jsonb_build_object('in_tribe',false); end if;
 select * into r from public.tribe_crusade_raids where tribe_id=tm.tribe_id and status in('gathering','battle') order by created_at desc limit 1 for update;
 if not found then return jsonb_build_object('in_tribe',true,'active',false); end if;
 if r.status='gathering' and r.gather_ends_at<=now() then
  update public.tribe_crusade_raids set status='battle',updated_at=now() where id=r.id returning * into r;
 elsif r.status='battle' and r.ends_at<=now() then
  update public.tribe_crusade_raids set status='expired',updated_at=now() where id=r.id returning * into r;
  return jsonb_build_object('in_tribe',true,'active',false,'last_raid_status','expired');
 end if;
 select coalesce(jsonb_agg(jsonb_build_object('user_id',m.user_id,'commander_name',m.commander_name,'troop_power',m.troop_power,'damage',m.damage) order by m.damage desc),'[]'::jsonb)
 into members from public.tribe_crusade_raid_members m where m.raid_id=r.id;
 return jsonb_build_object('in_tribe',true,'active',true,'raid_id',r.id,'boss_name',r.boss_name,'status',r.status,
  'current_hp',r.current_hp,'max_hp',r.max_hp,'damage',r.max_hp-r.current_hp,'gather_ends_at',r.gather_ends_at,'ends_at',r.ends_at,
  'seconds_left',greatest(0,extract(epoch from(case when r.status='gathering' then r.gather_ends_at else r.ends_at end-now()))::bigint),
  'my_member',exists(select 1 from public.tribe_crusade_raid_members where raid_id=r.id and user_id=u),
  'my_damage',(select damage from public.tribe_crusade_raid_members where raid_id=r.id and user_id=u),'members',members);
end $$;

create or replace function private.attack_tribe_crusade_boss(p_raid_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare u uuid:=auth.uid(); tm public.tribe_members%rowtype; r public.tribe_crusade_raids%rowtype; m public.tribe_crusade_raid_members%rowtype;
 dmg bigint; hp bigint; rewarded boolean:=false; member_count int;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into tm from public.tribe_members where user_id=u;
 if not found then raise exception 'انضم إلى قبيلة أولاً'; end if;
 select * into r from public.tribe_crusade_raids where id=p_raid_id for update;
 if not found or r.tribe_id<>tm.tribe_id then raise exception 'الغارة غير متاحة لقبيلتك'; end if;
 if r.status='gathering' and r.gather_ends_at<=now() then update public.tribe_crusade_raids set status='battle' where id=r.id returning * into r; end if;
 if r.status<>'battle' or r.ends_at<=now() then raise exception 'الغارة ليست في مرحلة القتال'; end if;
 select * into m from public.tribe_crusade_raid_members where raid_id=r.id and user_id=u for update;
 if not found then raise exception 'يجب الانضمام للحشد أولاً'; end if;
 if m.last_attack_at>now()-interval '20 seconds' then raise exception 'انتظر 20 ثانية بين الهجمات'; end if;
 dmg:=least(r.current_hp,greatest(100,least(6000,round(m.troop_power*0.7)::bigint)));
 hp:=greatest(0,r.current_hp-dmg);
 update public.tribe_crusade_raid_members set damage=damage+dmg,last_attack_at=now() where raid_id=r.id and user_id=u;
 update public.tribe_crusade_raids set current_hp=hp,status=case when hp=0 then 'defeated' else 'battle' end,
  rewarded_at=case when hp=0 then now() else rewarded_at end,updated_at=now() where id=r.id;
 if hp=0 then
  update public.commanders c set gems=c.gems+25,hero_xp_books=c.hero_xp_books+3,
   forge_materials=coalesce(c.forge_materials,'{}'::jsonb)||jsonb_build_object(
    'iron',coalesce((c.forge_materials->>'iron')::int,0)+15,
    'leather',coalesce((c.forge_materials->>'leather')::int,0)+8,
    'wood',coalesce((c.forge_materials->>'wood')::int,0)+10),updated_at=now()
  from public.tribe_members t where t.tribe_id=tm.tribe_id and t.user_id=c.user_id;
  rewarded:=true;
 end if;
 select count(*) into member_count from public.tribe_crusade_raid_members where raid_id=r.id;
 return jsonb_build_object('damage',dmg,'current_hp',hp,'max_hp',r.max_hp,'defeated',hp=0,'rewards_distributed',rewarded,'member_count',member_count);
end $$;

create or replace function private.get_game_missions()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare u uuid:=auth.uid(); d text:=to_char(now() at time zone 'utc','YYYY-MM-DD');
 q text:=to_char(now() at time zone 'utc','YYYY')||'-Q'||extract(quarter from now() at time zone 'utc')::int;
 dp jsonb; dc jsonb; sp jsonb; sc jsonb;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 insert into public.game_mission_progress(user_id,period_type,period_key) values(u,'daily',d),(u,'season',q) on conflict do nothing;
 select progress,claimed into dp,dc from public.game_mission_progress where user_id=u and period_type='daily' and period_key=d;
 select progress,claimed into sp,sc from public.game_mission_progress where user_id=u and period_type='season' and period_key=q;
 return jsonb_build_object('daily',jsonb_build_object('period_key',d,'missions',jsonb_build_array(
  jsonb_build_object('key','daily_battles','title','قائد الميدان','description','أكمل 3 معارك اليوم','target',3,'progress',coalesce((dp->>'battles')::int,0),'gems',8,'medals',1,'claimed',dc?'daily_battles'),
  jsonb_build_object('key','daily_scouts','title','عين الاستطلاع','description','أكمل عمليتي استطلاع اليوم','target',2,'progress',coalesce((dp->>'scouts')::int,0),'gems',5,'medals',0,'claimed',dc?'daily_scouts'),
  jsonb_build_object('key','daily_gathers','title','جامع المؤن','description','اجمع الموارد 3 مرات اليوم','target',3,'progress',coalesce((dp->>'gathers')::int,0),'gems',5,'medals',0,'claimed',dc?'daily_gathers'))),
 'season',jsonb_build_object('period_key',q,'missions',jsonb_build_array(
  jsonb_build_object('key','season_battles','title','بطل الموسم','description','أكمل 30 معركة خلال الفصل','target',30,'progress',coalesce((sp->>'battles')::int,0),'gems',100,'medals',10,'claimed',sc?'season_battles'),
  jsonb_build_object('key','season_wins','title','فاتح الحصون','description','حقق 15 انتصاراً خلال الفصل','target',15,'progress',coalesce((sp->>'wins')::int,0),'gems',150,'medals',15,'claimed',sc?'season_wins'),
  jsonb_build_object('key','season_scouts','title','عين المملكة','description','أكمل 20 استطلاعاً خلال الفصل','target',20,'progress',coalesce((sp->>'scouts')::int,0),'gems',80,'medals',8,'claimed',sc?'season_scouts'))));
end $$;

create or replace function private.claim_all_game_missions()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare u uuid:=auth.uid(); d text:=to_char(now() at time zone 'utc','YYYY-MM-DD');
 q text:=to_char(now() at time zone 'utc','YYYY')||'-Q'||extract(quarter from now() at time zone 'utc')::int;
 p public.game_mission_progress%rowtype; gems_add int:=0; medals_add int:=0; keys jsonb:='[]'::jsonb; m record;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 perform private.get_game_missions();
 for p in select * from public.game_mission_progress where user_id=u and ((period_type='daily' and period_key=d) or (period_type='season' and period_key=q)) for update loop
  for m in select * from (values
   ('daily','daily_battles','battles',3,8,1),('daily','daily_scouts','scouts',2,5,0),('daily','daily_gathers','gathers',3,5,0),
   ('season','season_battles','battles',30,100,10),('season','season_wins','wins',15,150,15),('season','season_scouts','scouts',20,80,8)
  ) v(scope,key,metric,target,reward_gems,reward_medals) where scope=p.period_type loop
   if coalesce((p.progress->>m.metric)::int,0)>=m.target and not(p.claimed?m.key) then
    gems_add:=gems_add+m.reward_gems; medals_add:=medals_add+m.reward_medals; keys:=keys||to_jsonb(m.key);
    update public.game_mission_progress set claimed=claimed||to_jsonb(m.key),updated_at=now()
    where user_id=u and period_type=p.period_type and period_key=p.period_key;
   end if;
  end loop;
 end loop;
 if gems_add+medals_add=0 then return jsonb_build_object('claimed',0,'gems',0,'medals',0,'missions',private.get_game_missions()); end if;
 update public.commanders set gems=gems+gems_add,hero_medals=hero_medals+medals_add,updated_at=now() where user_id=u;
 return jsonb_build_object('claimed',jsonb_array_length(keys),'gems',gems_add,'medals',medals_add,'keys',keys,'missions',private.get_game_missions());
end $$;

create or replace function private.record_monthly_game_activity()
returns trigger language plpgsql security definer set search_path=''
as $$
declare points_add int:=case new.battle_type when 'pvp' then 20 when 'campaign' then 15 when 'bandit' then 12 when 'scout' then 5 when 'gather' then 3 else 0 end;
 d text:=to_char(coalesce(new.created_at,now()) at time zone 'utc','YYYY-MM-DD');
 q text:=to_char(coalesce(new.created_at,now()) at time zone 'utc','YYYY')||'-Q'||extract(quarter from coalesce(new.created_at,now()) at time zone 'utc')::int;
begin
 insert into public.monthly_player_progress(user_id,month_key,points)
 values(new.attacker_id,date_trunc('month',coalesce(new.created_at,now()))::date,points_add)
 on conflict(user_id,month_key) do update set points=public.monthly_player_progress.points+excluded.points,updated_at=now();
 insert into public.game_mission_progress(user_id,period_type,period_key,progress)
 values(new.attacker_id,'daily',d,'{}'::jsonb),(new.attacker_id,'season',q,'{}'::jsonb) on conflict do nothing;
 if new.battle_type in('pvp','campaign','bandit') then
  update public.game_mission_progress set progress=jsonb_set(progress,'{battles}',to_jsonb(coalesce((progress->>'battles')::int,0)+1),true),updated_at=now()
  where user_id=new.attacker_id and ((period_type='daily' and period_key=d) or (period_type='season' and period_key=q));
 end if;
 if new.battle_type='scout' then
  update public.game_mission_progress set progress=jsonb_set(progress,'{scouts}',to_jsonb(coalesce((progress->>'scouts')::int,0)+1),true),updated_at=now()
  where user_id=new.attacker_id and ((period_type='daily' and period_key=d) or (period_type='season' and period_key=q));
 end if;
 if new.battle_type='gather' then
  update public.game_mission_progress set progress=jsonb_set(progress,'{gathers}',to_jsonb(coalesce((progress->>'gathers')::int,0)+1),true),updated_at=now()
  where user_id=new.attacker_id and period_type='daily' and period_key=d;
 end if;
 if new.result in('victory','gathered') then
  update public.commanders set hero_medals=hero_medals+1 where user_id=new.attacker_id;
  update public.game_mission_progress set progress=jsonb_set(progress,'{wins}',to_jsonb(coalesce((progress->>'wins')::int,0)+1),true),updated_at=now()
  where user_id=new.attacker_id and period_type='season' and period_key=q;
 end if;
 return new;
end $$;

create or replace function public.get_palace_war() returns jsonb language sql security invoker set search_path='' as $$ select private.get_palace_war() $$;
create or replace function public.assign_palace_title(p_title_key text,p_target_user_id uuid) returns jsonb language sql security invoker set search_path='' as $$ select private.assign_palace_title(p_title_key,p_target_user_id) $$;
create or replace function public.distribute_palace_chest(p_target_user_id uuid) returns jsonb language sql security invoker set search_path='' as $$ select private.distribute_palace_chest(p_target_user_id) $$;
create or replace function public.create_tribe_crusade_raid(p_units jsonb) returns jsonb language sql security invoker set search_path='' as $$ select private.create_tribe_crusade_raid(p_units) $$;
create or replace function public.join_tribe_crusade_raid(p_raid_id uuid,p_units jsonb) returns jsonb language sql security invoker set search_path='' as $$ select private.join_tribe_crusade_raid(p_raid_id,p_units) $$;
create or replace function public.get_tribe_crusade_raid() returns jsonb language sql security invoker set search_path='' as $$ select private.get_tribe_crusade_raid() $$;
create or replace function public.attack_tribe_crusade_boss(p_raid_id uuid) returns jsonb language sql security invoker set search_path='' as $$ select private.attack_tribe_crusade_boss(p_raid_id) $$;
create or replace function public.get_game_missions() returns jsonb language sql security invoker set search_path='' as $$ select private.get_game_missions() $$;
create or replace function public.claim_all_game_missions() returns jsonb language sql security invoker set search_path='' as $$ select private.claim_all_game_missions() $$;
grant usage on schema private to authenticated;
grant execute on function private.get_palace_war(),private.assign_palace_title(text,uuid),private.distribute_palace_chest(uuid),
 private.create_tribe_crusade_raid(jsonb),private.join_tribe_crusade_raid(uuid,jsonb),private.get_tribe_crusade_raid(),
 private.attack_tribe_crusade_boss(uuid),private.get_game_missions(),private.claim_all_game_missions() to authenticated;
revoke execute on function private.get_palace_war(),private.assign_palace_title(text,uuid),private.distribute_palace_chest(uuid),
 private.create_tribe_crusade_raid(jsonb),private.join_tribe_crusade_raid(uuid,jsonb),private.get_tribe_crusade_raid(),
 private.attack_tribe_crusade_boss(uuid),private.get_game_missions(),private.claim_all_game_missions() from public,anon;
revoke all on function public.get_palace_war(),public.assign_palace_title(text,uuid),public.distribute_palace_chest(uuid),
 public.create_tribe_crusade_raid(jsonb),public.join_tribe_crusade_raid(uuid,jsonb),public.get_tribe_crusade_raid(),
 public.attack_tribe_crusade_boss(uuid),public.get_game_missions(),public.claim_all_game_missions() from public,anon;
grant execute on function public.get_palace_war(),public.assign_palace_title(text,uuid),public.distribute_palace_chest(uuid),
 public.create_tribe_crusade_raid(jsonb),public.join_tribe_crusade_raid(uuid,jsonb),public.get_tribe_crusade_raid(),
 public.attack_tribe_crusade_boss(uuid),public.get_game_missions(),public.claim_all_game_missions() to authenticated;
