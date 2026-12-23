-- Shared world boss raid: server-authoritative damage, rewards, cooldown, and leaderboard.
create table if not exists public.world_boss_state (id smallint primary key check (id = 1),boss_name text not null default 'حارس الحصن المنيع',max_hp bigint not null default 500000 check (max_hp > 0),current_hp bigint not null default 500000 check (current_hp >= 0),cycle bigint not null default 1,updated_at timestamptz not null default now());
insert into public.world_boss_state(id,boss_name,max_hp,current_hp,cycle) values (1,'حارس الحصن المنيع',500000,500000,1) on conflict (id) do nothing;
alter table public.commanders add column if not exists last_world_boss_at timestamptz;
create table if not exists public.world_boss_hits (cycle bigint not null,user_id uuid not null references auth.users(id) on delete cascade,commander_name text not null,total_damage bigint not null default 0 check (total_damage >= 0),attacks integer not null default 0 check (attacks >= 0),updated_at timestamptz not null default now(),primary key (cycle,user_id));
create index if not exists world_boss_hits_cycle_damage_idx on public.world_boss_hits(cycle,total_damage desc);
alter table public.world_boss_state enable row level security; alter table public.world_boss_hits enable row level security;
revoke all on public.world_boss_state,public.world_boss_hits from anon,authenticated; grant all on public.world_boss_state,public.world_boss_hits to service_role;
create or replace function private.get_world_boss() returns jsonb language plpgsql stable security definer set search_path=public,private,pg_temp as $$
declare v_boss public.world_boss_state%rowtype; v_user uuid:=auth.uid(); v_my_damage bigint:=0; v_leaderboard jsonb;
begin
 if v_user is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into v_boss from public.world_boss_state where id=1;
 select coalesce(total_damage,0) into v_my_damage from public.world_boss_hits where cycle=v_boss.cycle and user_id=v_user;
 select coalesce(jsonb_agg(jsonb_build_object('rank',rank_no,'commander_name',commander_name,'total_damage',total_damage,'attacks',attacks) order by rank_no),'[]'::jsonb) into v_leaderboard from (select row_number() over(order by h.total_damage desc,h.updated_at asc) rank_no,h.commander_name,h.total_damage,h.attacks from public.world_boss_hits h where h.cycle=v_boss.cycle order by h.total_damage desc,h.updated_at asc limit 10) q;
 return jsonb_build_object('boss_name',v_boss.boss_name,'max_hp',v_boss.max_hp,'current_hp',v_boss.current_hp,'cycle',v_boss.cycle,'updated_at',v_boss.updated_at,'my_damage',coalesce(v_my_damage,0),'leaderboard',v_leaderboard);
end; $$;
create or replace function public.get_world_boss() returns jsonb language sql security invoker set search_path=public,private,pg_temp as $$ select private.get_world_boss() $$;
revoke all on function public.get_world_boss() from public,anon; grant execute on function public.get_world_boss() to authenticated;
create or replace function private.attack_world_boss() returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare v_user uuid:=auth.uid(); v_player public.commanders%rowtype; v_boss public.world_boss_state%rowtype; v_power integer; v_damage bigint; v_gold integer; v_wheat integer; v_wood integer; v_xp integer; v_new_hp bigint; v_cycle bigint;
begin
 if v_user is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into v_boss from public.world_boss_state where id=1 for update;
 if not found then raise exception 'زعيم العالم غير جاهز'; end if;
 if v_boss.current_hp<=0 then update public.world_boss_state set current_hp=max_hp,cycle=cycle+1,updated_at=now() where id=1 returning * into v_boss; end if;
 select * into v_player from public.commanders where user_id=v_user for update;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 if v_player.last_world_boss_at is not null and v_player.last_world_boss_at>now()-interval '20 seconds' then raise exception 'استرح 20 ثانية قبل إرسال الجيش مرة أخرى'; end if;
 v_power:=coalesce((v_player.units->>'infantry')::integer,0)*12+coalesce((v_player.units->>'archers')::integer,0)*17+coalesce((v_player.units->>'cavalry')::integer,0)*32+coalesce((v_player.buildings->>'wall')::integer,1)*9;
 if v_power<=0 then raise exception 'درّب بعض الجنود أولاً قبل مواجهة الزعيم'; end if;
 v_damage:=greatest(1,least(2500,round(v_power*1.8)::bigint)); v_damage:=least(v_damage,v_boss.current_hp); v_new_hp:=greatest(0,v_boss.current_hp-v_damage); v_cycle:=v_boss.cycle;
 v_gold:=greatest(1,ceil(v_damage/10.0)::integer); v_wheat:=greatest(1,ceil(v_damage/14.0)::integer); v_wood:=greatest(1,ceil(v_damage/18.0)::integer); v_xp:=greatest(1,ceil(v_damage/12.0)::integer);
 update public.world_boss_state set current_hp=v_new_hp,updated_at=now() where id=1;
 insert into public.world_boss_hits(cycle,user_id,commander_name,total_damage,attacks,updated_at) values(v_cycle,v_user,v_player.commander_name,v_damage,1,now()) on conflict(cycle,user_id) do update set commander_name=excluded.commander_name,total_damage=public.world_boss_hits.total_damage+excluded.total_damage,attacks=public.world_boss_hits.attacks+1,updated_at=now();
 update public.commanders set gold=gold+v_gold,wheat=wheat+v_wheat,wood=wood+v_wood,xp=xp+v_xp,last_world_boss_at=now(),updated_at=now() where user_id=v_user;
 return jsonb_build_object('damage',v_damage,'gold',v_gold,'wheat',v_wheat,'wood',v_wood,'xp',v_xp,'current_hp',v_new_hp,'max_hp',v_boss.max_hp,'cycle',v_cycle,'boss_defeated',v_new_hp=0);
end; $$;
create or replace function public.attack_world_boss() returns jsonb language sql security invoker set search_path=public,private,pg_temp as $$ select private.attack_world_boss() $$;
revoke all on function public.attack_world_boss() from public,anon; grant execute on function public.attack_world_boss() to authenticated;
