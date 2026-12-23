alter table public.commanders
  add column if not exists hero_medals integer not null default 0,
  add column if not exists gems integer not null default 0,
  add column if not exists frontline_heroes jsonb not null default '[]'::jsonb,
  add column if not exists backline_heroes jsonb not null default '[]'::jsonb,
  add column if not exists defense_heroes jsonb not null default '[]'::jsonb;

create table if not exists public.player_hero_progress (
  user_id uuid not null references auth.users(id) on delete cascade,
  hero_id text not null,
  hero_level integer not null default 1 check(hero_level between 1 and 60),
  star_level integer not null default 1 check(star_level between 1 and 5),
  skill_levels jsonb not null default '{"1":1,"2":1,"3":1}'::jsonb,
  updated_at timestamptz not null default now(),
  primary key(user_id,hero_id)
);
alter table public.player_hero_progress enable row level security;

create table if not exists public.monthly_player_progress (
  user_id uuid not null references auth.users(id) on delete cascade,
  month_key date not null,
  points integer not null default 0,
  claimed_rewards jsonb not null default '[]'::jsonb,
  updated_at timestamptz not null default now(),
  primary key(user_id,month_key)
);
alter table public.monthly_player_progress enable row level security;

create table if not exists public.world_chat_messages (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  commander_name text not null,
  message text not null check(char_length(message) between 1 and 180),
  created_at timestamptz not null default now()
);
create index if not exists world_chat_messages_created_idx on public.world_chat_messages(created_at desc);
alter table public.world_chat_messages enable row level security;

create or replace function private.record_monthly_game_activity()
returns trigger language plpgsql security definer
set search_path=public,private,pg_temp as $$
declare v_points integer:=case new.battle_type when 'pvp' then 20 when 'campaign' then 15 when 'scout' then 5 when 'gather' then 3 else 0 end;
begin
  insert into public.monthly_player_progress(user_id,month_key,points)
  values(new.attacker_id,date_trunc('month',coalesce(new.created_at,now()))::date,v_points)
  on conflict(user_id,month_key) do update
    set points=public.monthly_player_progress.points+excluded.points,updated_at=now();
  if new.result in ('victory','gathered') then
    update public.commanders set hero_medals=hero_medals+1 where user_id=new.attacker_id;
  end if;
  return new;
end $$;
drop trigger if exists battle_reports_monthly_activity on public.battle_reports;
create trigger battle_reports_monthly_activity after insert on public.battle_reports
for each row execute function private.record_monthly_game_activity();

create or replace function public.get_hero_roster()
returns jsonb language plpgsql security definer
set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid(); c public.commanders%rowtype; result jsonb;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into c from public.commanders where user_id=u;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 select jsonb_agg(jsonb_build_object(
   'hero_id',v.hero_id,'name',v.hero_name,'role',v.hero_role,'description',v.hero_desc,
   'owned',coalesce((c.leaders->>v.hero_id)::int,0)>0,
   'level',coalesce(h.hero_level,1),'star',coalesce(h.star_level,1),
   'skills',coalesce(h.skill_levels,'{"1":1,"2":1,"3":1}'::jsonb),
   'power',round((100+coalesce(h.hero_level,1)*18+coalesce(h.star_level,1)*75+
     (select coalesce(sum(value::int),0)*22 from jsonb_each_text(coalesce(h.skill_levels,'{"1":1,"2":1,"3":1}'::jsonb))))*
     (1+coalesce(h.star_level,1)*0.08))::int,
   'medals',c.hero_medals
 ) order by v.sort_order) into result
 from (values
  ('saladin','صلاح الدين الأيوبي','القائد الأعلى','قيادة متوازنة وهجوم مضاد','1'),
  ('asad_al_din','أسد الدين','الهجوم','اندفاع هجومي وتعزيز ضرر الصف الأمامي','2'),
  ('saif_al_din','سيف الدين','الفرسان','سرعة المسيرة وقوة سلاح الفرسان','3'),
  ('imad_al_din','عماد الدين','الدفاع','تقوية الصف الأمامي وتقليل الخسائر','4'),
  ('muin_al_din','معين الدين','الإمداد','رفع غنائم الموارد وكفاءة الجيش','5'),
  ('izz_al_din_isa','عز الدين عيسى بن مالك','الرماة','دقة الرماة وتعزيز الصف الخلفي','6')
 ) as v(hero_id,hero_name,hero_role,hero_desc,sort_order)
 left join public.player_hero_progress h on h.user_id=u and h.hero_id=v.hero_id;
 return jsonb_build_object('heroes',coalesce(result,'[]'::jsonb),'medals',c.hero_medals,'gems',c.gems,
   'frontline',c.frontline_heroes,'backline',c.backline_heroes,'defense',c.defense_heroes,
   'reserve',coalesce(c.units,'{}'::jsonb));
end $$;

create or replace function public.recruit_hero(p_hero_id text)
returns jsonb language plpgsql security definer
set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid(); c public.commanders%rowtype;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 if p_hero_id not in ('asad_al_din','saif_al_din','imad_al_din','muin_al_din','izz_al_din_isa') then raise exception 'البطل غير متاح للتجنيد'; end if;
 select * into c from public.commanders where user_id=u for update;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 if coalesce((c.leaders->>p_hero_id)::int,0)>0 then raise exception 'هذا البطل ضمن جيشك بالفعل'; end if;
 if c.hero_medals<5 then raise exception 'تحتاج إلى 5 ميداليات لتجنيد البطل'; end if;
 update public.commanders set leaders=leaders||jsonb_build_object(p_hero_id,1),hero_medals=hero_medals-5 where user_id=u;
 insert into public.player_hero_progress(user_id,hero_id) values(u,p_hero_id) on conflict do nothing;
 return public.get_hero_roster();
end $$;

create or replace function public.upgrade_hero(p_hero_id text,p_track text,p_skill integer default 1)
returns jsonb language plpgsql security definer
set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid(); c public.commanders%rowtype; h public.player_hero_progress%rowtype;
 v_cost integer; v_level integer;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into c from public.commanders where user_id=u for update;
 if not found or coalesce((c.leaders->>p_hero_id)::int,0)<=0 then raise exception 'يجب تجنيد البطل أولاً'; end if;
 insert into public.player_hero_progress(user_id,hero_id) values(u,p_hero_id) on conflict do nothing;
 select * into h from public.player_hero_progress where user_id=u and hero_id=p_hero_id for update;
 if p_track='level' then
   if h.hero_level>=60 then raise exception 'وصل البطل إلى الحد الأقصى للمستوى'; end if;
   v_cost:=h.hero_level*2; update public.player_hero_progress set hero_level=hero_level+1,updated_at=now() where user_id=u and hero_id=p_hero_id;
 elsif p_track='star' then
   if h.star_level>=5 then raise exception 'وصل البطل إلى الحد الأقصى للنجوم'; end if;
   v_cost:=h.star_level*10; update public.player_hero_progress set star_level=star_level+1,updated_at=now() where user_id=u and hero_id=p_hero_id;
 elsif p_track='skill' then
   if p_skill not between 1 and 3 then raise exception 'المهارة غير صالحة'; end if;
   v_level:=coalesce((h.skill_levels->>p_skill::text)::int,1);
   if v_level>=10 then raise exception 'وصلت المهارة إلى الحد الأقصى'; end if;
   v_cost:=v_level*3;
   update public.player_hero_progress set skill_levels=jsonb_set(skill_levels,array[p_skill::text],to_jsonb(v_level+1),true),updated_at=now()
    where user_id=u and hero_id=p_hero_id;
 else raise exception 'نوع التطوير غير معروف'; end if;
 if c.hero_medals<v_cost then raise exception 'الميداليات غير كافية. المطلوب %',v_cost; end if;
 update public.commanders set hero_medals=hero_medals-v_cost where user_id=u;
 return public.get_hero_roster();
end $$;

create or replace function public.save_hero_formation(p_front jsonb,p_back jsonb,p_mode text default 'march')
returns jsonb language plpgsql security definer
set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid(); c public.commanders%rowtype; all_ids jsonb;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 if jsonb_typeof(coalesce(p_front,'[]'::jsonb))<>'array' or jsonb_typeof(coalesce(p_back,'[]'::jsonb))<>'array' then raise exception 'التشكيل غير صالح'; end if;
 if jsonb_array_length(coalesce(p_front,'[]'::jsonb))>2 or jsonb_array_length(coalesce(p_back,'[]'::jsonb))>2 then raise exception 'كل صف يستوعب بطلين فقط'; end if;
 all_ids:=coalesce(p_front,'[]'::jsonb)||coalesce(p_back,'[]'::jsonb);
 if (select count(*) from jsonb_array_elements_text(all_ids))<>(select count(distinct value) from jsonb_array_elements_text(all_ids)) then raise exception 'لا يمكن تكرار البطل في أكثر من خانة'; end if;
 select * into c from public.commanders where user_id=u for update;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 if exists(select 1 from jsonb_array_elements_text(all_ids) x where coalesce((c.leaders->>x.value)::int,0)<=0) then raise exception 'لا يمكن وضع بطل غير مجند في التشكيل'; end if;
 if p_mode='defense' then
  update public.commanders set frontline_heroes=coalesce(p_front,'[]'),backline_heroes=coalesce(p_back,'[]'),defense_heroes=all_ids where user_id=u;
 else
  update public.commanders set frontline_heroes=coalesce(p_front,'[]'),backline_heroes=coalesce(p_back,'[]'),active_leaders=all_ids where user_id=u;
 end if;
 return public.get_hero_roster();
end $$;

create or replace function public.get_monthly_missions()
returns jsonb language plpgsql security definer
set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid(); c public.commanders%rowtype; p public.monthly_player_progress%rowtype; mk date:=date_trunc('month',now())::date;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into c from public.commanders where user_id=u;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 insert into public.monthly_player_progress(user_id,month_key) values(u,mk) on conflict do nothing;
 select * into p from public.monthly_player_progress where user_id=u and month_key=mk;
 return jsonb_build_object('month',mk,'points',p.points,'gems',c.gems,'medals',c.hero_medals,'missions',jsonb_build_array(
  jsonb_build_object('key','monthly_100','title','قائد نشيط','description','اجمع 100 نقطة نشاط هذا الشهر','target',100,'gems',20,'medals',2,'claimed',p.claimed_rewards?'monthly_100'),
  jsonb_build_object('key','monthly_300','title','بطل الميدان','description','اجمع 300 نقطة نشاط هذا الشهر','target',300,'gems',50,'medals',5,'claimed',p.claimed_rewards?'monthly_300'),
  jsonb_build_object('key','monthly_600','title','سيد الحملة','description','اجمع 600 نقطة نشاط هذا الشهر','target',600,'gems',100,'medals',10,'claimed',p.claimed_rewards?'monthly_600'),
  jsonb_build_object('key','monthly_1000','title','أسطورة المملكة','description','اجمع 1000 نقطة نشاط هذا الشهر','target',1000,'gems',200,'medals',20,'claimed',p.claimed_rewards?'monthly_1000')
 ));
end $$;

create or replace function public.claim_monthly_reward(p_key text)
returns jsonb language plpgsql security definer
set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid(); c public.commanders%rowtype; p public.monthly_player_progress%rowtype;
 v_target integer; v_gems integer; v_medals integer; mk date:=date_trunc('month',now())::date;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into c from public.commanders where user_id=u for update;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 select target,gems,medals into v_target,v_gems,v_medals from (values
  ('monthly_100',100,20,2),('monthly_300',300,50,5),('monthly_600',600,100,10),('monthly_1000',1000,200,20)
 ) as r(key,target,gems,medals) where key=p_key;
 if v_target is null then raise exception 'المكافأة غير معروفة'; end if;
 insert into public.monthly_player_progress(user_id,month_key) values(u,mk) on conflict do nothing;
 select * into p from public.monthly_player_progress where user_id=u and month_key=mk for update;
 if p.points<v_target then raise exception 'لم تصل إلى نقاط النشاط المطلوبة'; end if;
 if p.claimed_rewards ? p_key then raise exception 'استلمت هذه المكافأة من قبل'; end if;
 update public.monthly_player_progress set claimed_rewards=claimed_rewards||to_jsonb(p_key),updated_at=now() where user_id=u and month_key=mk;
 update public.commanders set gems=gems+v_gems,hero_medals=hero_medals+v_medals where user_id=u;
 return public.get_monthly_missions();
end $$;

create or replace function public.get_world_chat()
returns jsonb language plpgsql security definer
set search_path=public,private,pg_temp as $$
begin
 if auth.uid() is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object('name',commander_name,'message',message,'created_at',created_at) order by created_at desc)
  from (select * from public.world_chat_messages order by created_at desc limit 12) q),'[]'::jsonb);
end $$;

create or replace function public.send_world_chat(p_message text)
returns jsonb language plpgsql security definer
set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid(); n text;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 if char_length(trim(coalesce(p_message,''))) not between 1 and 180 then raise exception 'الرسالة يجب أن تكون من 1 إلى 180 حرفاً'; end if;
 select commander_name into n from public.commanders where user_id=u;
 if n is null then raise exception 'أنشئ مملكتك أولاً'; end if;
 insert into public.world_chat_messages(user_id,commander_name,message) values(u,n,trim(p_message));
 delete from public.world_chat_messages where created_at<now()-interval '3 days';
 return public.get_world_chat();
end $$;

create or replace function private.active_leader_bonus(p_lineup jsonb,p_mode text)
returns integer language sql immutable set search_path=public,pg_temp as $$
 select (case when coalesce(p_lineup,'[]'::jsonb) ? 'saladin' then 10 else 0 end)
 +(case when coalesce(p_lineup,'[]'::jsonb) ? 'taqi' and p_mode<>'defense' then 8 else 0 end)
 +(case when coalesce(p_lineup,'[]'::jsonb) ? 'qarq' and p_mode<>'attack' then 10 else 0 end)
 +(case when coalesce(p_lineup,'[]'::jsonb) ? 'lu_lu' and p_mode<>'defense' then 6 else 0 end)
 +(case when coalesce(p_lineup,'[]'::jsonb) ? 'asad_al_din' then 12 else 0 end)
 +(case when coalesce(p_lineup,'[]'::jsonb) ? 'saif_al_din' and p_mode<>'defense' then 10 else 0 end)
 +(case when coalesce(p_lineup,'[]'::jsonb) ? 'imad_al_din' and p_mode<>'attack' then 12 else 0 end)
 +(case when coalesce(p_lineup,'[]'::jsonb) ? 'muin_al_din' then 7 else 0 end)
 +(case when coalesce(p_lineup,'[]'::jsonb) ? 'izz_al_din_isa' and p_mode<>'defense' then 9 else 0 end);
$$;

grant execute on function public.get_hero_roster() to authenticated;
grant execute on function public.recruit_hero(text) to authenticated;
grant execute on function public.upgrade_hero(text,text,integer) to authenticated;
grant execute on function public.save_hero_formation(jsonb,jsonb,text) to authenticated;
grant execute on function public.get_monthly_missions() to authenticated;
grant execute on function public.claim_monthly_reward(text) to authenticated;
grant execute on function public.get_world_chat() to authenticated;
grant execute on function public.send_world_chat(text) to authenticated;