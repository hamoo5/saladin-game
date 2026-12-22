-- Online world, player leaderboard, PvP battle records and server-side attacks.
-- Requires the existing online_commander_foundation migration (commanders + campaign RPCs).
alter table public.commanders add column if not exists last_pvp_at timestamptz;
create index if not exists commanders_rank_idx on public.commanders(level desc,xp desc,created_at asc);

create table if not exists public.battle_reports (
 id bigint generated always as identity primary key,
 attacker_id uuid not null references public.commanders(user_id) on delete cascade,
 defender_id uuid references public.commanders(user_id) on delete set null,
 battle_type text not null check (battle_type in ('campaign','pvp')),
 attacker_name text not null, defender_name text not null,
 result text not null check (result in ('victory','defeat')),
 attacker_power integer not null, defender_power integer not null,
 loot jsonb not null default '{}'::jsonb, created_at timestamptz not null default now()
);
create index if not exists battle_reports_attacker_idx on public.battle_reports(attacker_id,created_at desc);
create index if not exists battle_reports_defender_idx on public.battle_reports(defender_id,created_at desc);
alter table public.battle_reports enable row level security;
drop policy if exists "Players can read reports involving them" on public.battle_reports;
create policy "Players can read reports involving them" on public.battle_reports for select to authenticated
 using ((select auth.uid())=attacker_id or (select auth.uid())=defender_id);
revoke all on public.battle_reports from anon,authenticated;
grant select on public.battle_reports to authenticated;

create or replace function public.get_world_players()
returns table(user_id uuid,commander_name text,kingdom_name text,level integer,stage integer,army_power integer,created_at timestamptz)
language sql stable security definer set search_path=public,pg_temp as $$
 select c.user_id,c.commander_name,c.kingdom_name,c.level,c.stage,
 (coalesce((c.units->>'infantry')::integer,0)*12+coalesce((c.units->>'archers')::integer,0)*17+coalesce((c.units->>'cavalry')::integer,0)*32
 +floor(coalesce((c.buildings->>'wall')::integer,1)*35*0.25))::integer,c.created_at
 from public.commanders c where auth.uid() is not null and c.user_id<>auth.uid()
 order by c.level desc,c.xp desc,c.created_at asc limit 30;
$$;

create or replace function public.get_leaderboard()
returns table(rank bigint,commander_name text,kingdom_name text,level integer,stage integer,army_power integer)
language sql stable security definer set search_path=public,pg_temp as $$
 select row_number() over(order by c.level desc,c.xp desc,c.created_at asc),c.commander_name,c.kingdom_name,c.level,c.stage,
 (coalesce((c.units->>'infantry')::integer,0)*12+coalesce((c.units->>'archers')::integer,0)*17+coalesce((c.units->>'cavalry')::integer,0)*32)::integer
 from public.commanders c where auth.uid() is not null order by c.level desc,c.xp desc,c.created_at asc limit 20;
$$;

create or replace function public.get_my_battle_reports()
returns setof public.battle_reports language sql stable security definer set search_path=public,pg_temp as $$
 select * from public.battle_reports where auth.uid() is not null and (attacker_id=auth.uid() or defender_id=auth.uid())
 order by created_at desc limit 30;
$$;

create or replace function public.attack_player(p_target_user_id uuid)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare v_user uuid:=auth.uid(); a public.commanders%rowtype; d public.commanders%rowtype;
 ap integer; dp integer; won boolean; loot_gold bigint:=0; loot_wheat bigint:=0; loot_wood bigint:=0;
begin
 if v_user is null then raise exception 'جلسة اللاعب غير صالحة.'; end if;
 if p_target_user_id is null or p_target_user_id=v_user then raise exception 'اختر مملكة أخرى للهجوم.'; end if;
 perform 1 from public.commanders where user_id in(v_user,p_target_user_id) order by user_id for update;
 select * into a from public.commanders where user_id=v_user;
 if not found then raise exception 'أنشئ مملكتك أولاً.'; end if;
 select * into d from public.commanders where user_id=p_target_user_id;
 if not found then raise exception 'المملكة المستهدفة غير موجودة.'; end if;
 if a.last_pvp_at is not null and a.last_pvp_at>now()-interval '5 minutes' then raise exception 'انتظر خمس دقائق قبل الهجوم التالي.'; end if;
 ap:=coalesce((a.units->>'infantry')::integer,0)*12+coalesce((a.units->>'archers')::integer,0)*17+coalesce((a.units->>'cavalry')::integer,0)*32
 +floor(coalesce((a.buildings->>'wall')::integer,1)*35*0.25)::integer;
 dp:=coalesce((d.units->>'infantry')::integer,0)*12+coalesce((d.units->>'archers')::integer,0)*17+coalesce((d.units->>'cavalry')::integer,0)*32
 +floor(coalesce((d.buildings->>'wall')::integer,1)*35*0.25)::integer;
 won:=ap>dp;
 if won then
  loot_gold:=least(100,d.gold/10); loot_wheat:=least(80,d.wheat/10); loot_wood:=least(60,d.wood/10);
  update public.commanders set gold=gold+loot_gold,wheat=wheat+loot_wheat,wood=wood+loot_wood,last_pvp_at=now(),updated_at=now() where user_id=v_user;
  update public.commanders set gold=gold-loot_gold,wheat=wheat-loot_wheat,wood=wood-loot_wood,
   units=jsonb_set(units,'{infantry}',to_jsonb(greatest(0,coalesce((units->>'infantry')::integer,0)-1))),updated_at=now() where user_id=p_target_user_id;
 else
  update public.commanders set last_pvp_at=now(),units=jsonb_set(units,'{infantry}',to_jsonb(greatest(0,coalesce((units->>'infantry')::integer,0)-1))),updated_at=now() where user_id=v_user;
 end if;
 insert into public.battle_reports(attacker_id,defender_id,battle_type,attacker_name,defender_name,result,attacker_power,defender_power,loot)
 values(v_user,p_target_user_id,'pvp',a.commander_name,d.kingdom_name,case when won then 'victory' else 'defeat' end,ap,dp,
 jsonb_build_object('gold',loot_gold,'wheat',loot_wheat,'wood',loot_wood));
 return jsonb_build_object('won',won,'attacker_power',ap,'defender_power',dp,'loot',
 jsonb_build_object('gold',loot_gold,'wheat',loot_wheat,'wood',loot_wood));
end; $$;

revoke all on function public.get_world_players() from public,anon;
revoke all on function public.get_leaderboard() from public,anon;
revoke all on function public.get_my_battle_reports() from public,anon;
revoke all on function public.attack_player(uuid) from public,anon;
grant execute on function public.get_world_players() to authenticated;
grant execute on function public.get_leaderboard() to authenticated;
grant execute on function public.get_my_battle_reports() to authenticated;
grant execute on function public.attack_player(uuid) to authenticated;

-- Existing campaign RPCs are intentionally available only to authenticated sessions.
revoke all on function public.register_commander(text,text) from public,anon;
revoke all on function public.get_my_commander() from public,anon;
revoke all on function public.perform_game_action(text,text) from public,anon;
grant execute on function public.register_commander(text,text) to authenticated;
grant execute on function public.get_my_commander() to authenticated;
grant execute on function public.perform_game_action(text,text) to authenticated;
alter function public.register_commander(text,text) set search_path=public,pg_temp;
alter function public.get_my_commander() set search_path=public,pg_temp;
alter function public.perform_game_action(text,text) set search_path=public,pg_temp;
