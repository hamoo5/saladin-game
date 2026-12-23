-- Persistent construction and training queue for the castle screen.
create table if not exists public.game_action_jobs (
  user_id uuid primary key references public.commanders(user_id) on delete cascade,
  job_type text not null check (job_type in ('build','train')),
  target text not null,
  target_level integer not null check (target_level >= 1),
  started_at timestamptz not null default now(),
  completes_at timestamptz not null,
  duration_seconds integer not null check (duration_seconds > 0),
  created_at timestamptz not null default now()
);
alter table public.game_action_jobs enable row level security;
revoke all on public.game_action_jobs from anon, authenticated;

create or replace function private.complete_game_action_job(p_user uuid)
returns jsonb
language plpgsql security definer
set search_path=public,private,pg_temp
as $$
declare j public.game_action_jobs%rowtype; c public.commanders%rowtype;
begin
  select * into j from public.game_action_jobs where user_id=p_user for update;
  if not found then return null; end if;
  if j.completes_at > now() then raise exception 'لم ينتهِ وقت التنفيذ بعد'; end if;
  select * into c from public.commanders where user_id=p_user for update;
  if not found then raise exception 'المملكة غير موجودة'; end if;
  if j.job_type='build' then
    update public.commanders
      set buildings=jsonb_set(coalesce(buildings,'{}'::jsonb),array[j.target],to_jsonb(j.target_level),true),
          xp=xp+12,updated_at=now()
      where user_id=p_user returning * into c;
  else
    update public.commanders
      set units=jsonb_set(coalesce(units,'{}'::jsonb),array[j.target],
          to_jsonb(coalesce((units->>j.target)::integer,0)+1),true),
          xp=xp+3,updated_at=now()
      where user_id=p_user returning * into c;
  end if;
  while c.xp >= c.level*100 loop
    update public.commanders set xp=xp-(level*100),level=level+1,gold=gold+40,updated_at=now()
      where user_id=p_user returning * into c;
  end loop;
  delete from public.game_action_jobs where user_id=p_user;
  return jsonb_build_object('completed',true,'job_type',j.job_type,'target',j.target,
    'target_level',j.target_level,'commander',to_jsonb(c));
end;
$$;

create or replace function private.start_game_action_job(p_type text,p_target text)
returns jsonb
language plpgsql security definer
set search_path=public,private,pg_temp
as $$
declare u uuid:=auth.uid(); c public.commanders%rowtype; j public.game_action_jobs%rowtype;
  lv integer; clv integer; g integer; w integer; v_cost_wood integer; secs integer; next_level integer;
begin
  if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
  select * into c from public.commanders where user_id=u for update;
  if not found then raise exception 'أنشئ مملكتك أولاً'; end if;

  -- Settle capped passive production before charging the new order.
  update public.commanders
    set gold=gold+((buildings->>'mine')::integer*greatest(0,least(3600,floor(extract(epoch from(now()-last_tick)))::integer))),
        wheat=wheat+((buildings->>'farm')::integer*2*greatest(0,least(3600,floor(extract(epoch from(now()-last_tick)))::integer))),
        wood=wood+((buildings->>'sawmill')::integer*greatest(0,least(3600,floor(extract(epoch from(now()-last_tick)))::integer))),
        last_tick=now(),updated_at=now()
    where user_id=u returning * into c;

  select * into j from public.game_action_jobs where user_id=u for update;
  if found then
    if j.completes_at>now() then raise exception 'هناك أمر قيد التنفيذ بالفعل'; end if;
    perform private.complete_game_action_job(u);
    select * into c from public.commanders where user_id=u for update;
  end if;

  clv:=coalesce((c.buildings->>'wall')::integer,1);
  if p_type='build' then
    if p_target not in ('farm','mine','sawmill','wall') then raise exception 'مبنى غير معروف'; end if;
    lv:=coalesce((c.buildings->>p_target)::integer,1);
    next_level:=lv+1;
    if p_target<>'wall' and next_level>clv then
      raise exception 'يجب ترقية القلعة الرئيسية إلى المستوى % أولاً',next_level;
    end if;
    g:=ceil((case p_target when 'farm' then 35 when 'mine' then 55 when 'sawmill' then 30 else 65 end)*power(1.48,lv-1))::integer;
    v_cost_wood:=ceil((case p_target when 'farm' then 12 when 'mine' then 18 when 'sawmill' then 0 else 45 end)*power(1.48,lv-1))::integer;
    w:=ceil((case when p_target='sawmill' then 15 else 0 end)*power(1.48,lv-1))::integer;
    secs:=case when p_target='wall' then 60 else 35 end + (lv-1)*25;
  elsif p_type='train' then
    if p_target not in ('infantry','archers','cavalry') then raise exception 'وحدة غير معروفة'; end if;
    lv:=1; next_level:=1;
    g:=case p_target when 'infantry' then 18 when 'archers' then 25 else 45 end;
    w:=case p_target when 'infantry' then 12 when 'archers' then 15 else 22 end;
    v_cost_wood:=case when p_target='archers' then 4 else 0 end;
    secs:=case p_target when 'infantry' then 12 when 'archers' then 16 else 24 end;
  else
    raise exception 'نوع أمر غير معروف';
  end if;
  if c.gold<g or c.wheat<w or c.wood<v_cost_wood then raise exception 'الموارد غير كافية'; end if;
  update public.commanders set gold=gold-g,wheat=wheat-w,wood=wood-v_cost_wood,updated_at=now()
    where user_id=u returning * into c;
  insert into public.game_action_jobs(user_id,job_type,target,target_level,started_at,completes_at,duration_seconds)
    values(u,p_type,p_target,next_level,now(),now()+make_interval(secs=>secs),secs)
    returning * into j;
  return jsonb_build_object('job_type',j.job_type,'target',j.target,'target_level',j.target_level,
    'started_at',j.started_at,'completes_at',j.completes_at,'duration_seconds',j.duration_seconds,
    'gold',c.gold,'wheat',c.wheat,'wood',c.wood);
end;
$$;

create or replace function private.get_game_action_job()
returns jsonb
language sql stable security definer
set search_path=public,private,pg_temp
as $$
  select case when j.user_id is null then null else jsonb_build_object(
    'job_type',j.job_type,'target',j.target,'target_level',j.target_level,
    'started_at',j.started_at,'completes_at',j.completes_at,'duration_seconds',j.duration_seconds,
    'server_now',now()) end
  from (select auth.uid() as uid) u
  left join public.game_action_jobs j on j.user_id=u.uid
  where u.uid is not null;
$$;

create or replace function private.claim_game_action_job()
returns jsonb
language plpgsql security definer
set search_path=public,private,pg_temp
as $$
begin
  if auth.uid() is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
  return private.complete_game_action_job(auth.uid());
end;
$$;

create or replace function public.start_game_action_job(p_type text,p_target text)
returns jsonb language sql security invoker set search_path=public,private,pg_temp
as $$ select private.start_game_action_job(p_type,p_target) $$;
create or replace function public.get_game_action_job()
returns jsonb language sql security invoker set search_path=public,private,pg_temp
as $$ select private.get_game_action_job() $$;
create or replace function public.claim_game_action_job()
returns jsonb language sql security invoker set search_path=public,private,pg_temp
as $$ select private.claim_game_action_job() $$;

revoke all on function private.complete_game_action_job(uuid) from public,anon,authenticated;
revoke all on function private.start_game_action_job(text,text) from public,anon,authenticated;
revoke all on function private.get_game_action_job() from public,anon,authenticated;
revoke all on function private.claim_game_action_job() from public,anon,authenticated;
revoke all on function public.start_game_action_job(text,text) from public,anon;
revoke all on function public.get_game_action_job() from public,anon;
revoke all on function public.claim_game_action_job() from public,anon;
grant execute on function public.start_game_action_job(text,text) to authenticated;
grant execute on function public.get_game_action_job() to authenticated;
grant execute on function public.claim_game_action_job() to authenticated;
