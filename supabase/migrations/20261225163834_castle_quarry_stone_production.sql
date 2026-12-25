
alter table public.commanders
  add column if not exists stone bigint not null default 0;

insert into private.game_building_catalog
  (building_id,building_name,building_group,description,icon_key,max_level,sort_order)
values
  ('quarry','محجر الحجر','economy','إنتاج الحجر اللازم لتوسعة القلعة والتحصينات.','mountain',30,15)
on conflict (building_id) do update
set building_name=excluded.building_name,
    description=excluded.description,
    building_group=excluded.building_group,
    icon_key=excluded.icon_key,
    max_level=greatest(private.game_building_catalog.max_level,excluded.max_level);

create table if not exists private.player_quarry_state (
  user_id uuid primary key references auth.users(id) on delete cascade,
  last_collected_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table private.player_quarry_state enable row level security;
revoke all on private.player_quarry_state from public, anon, authenticated;

create or replace function public.collect_quarry_production()
returns jsonb
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  u uuid := auth.uid();
  c public.commanders%rowtype;
  q private.player_quarry_state%rowtype;
  elapsed_hours integer;
  amount bigint;
  quarry_level integer;
begin
  if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
  select * into c from public.commanders where user_id=u for update;
  if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
  insert into private.player_quarry_state(user_id,last_collected_at)
  values(u,now()) on conflict(user_id) do nothing;
  select * into q from private.player_quarry_state where user_id=u for update;
  elapsed_hours := greatest(0,least(24,floor(extract(epoch from (now()-q.last_collected_at))/3600)::integer));
  quarry_level := greatest(1,least(30,coalesce((c.buildings->>'quarry')::integer,1)));
  amount := elapsed_hours * (12 + quarry_level * 4);
  if elapsed_hours > 0 then
    update public.commanders set stone=stone+amount where user_id=u returning * into c;
    update private.player_quarry_state
      set last_collected_at=last_collected_at + make_interval(hours=>elapsed_hours),updated_at=now()
      where user_id=u returning * into q;
  end if;
  return jsonb_build_object('stone',c.stone,'collected',amount,'elapsed_hours',elapsed_hours,
    'quarry_level',quarry_level,'next_collection_at',q.last_collected_at + interval '1 hour');
end;
$$;
revoke all on function public.collect_quarry_production() from public, anon;
grant execute on function public.collect_quarry_production() to authenticated;
