-- Final launch: tribe emblems/levels, member strength bonuses, and manual top-up requests.
alter table public.tribes
  add column if not exists emblem text not null default '🛡️',
  add column if not exists level integer not null default 1 check (level >= 1),
  add column if not exists xp bigint not null default 0 check (xp >= 0),
  add column if not exists bonus_power integer not null default 0 check (bonus_power >= 0);

create or replace function private.create_tribe(p_name text, p_emblem text default '🛡️')
returns uuid language plpgsql security definer set search_path=public,pg_temp as $$
declare v_user uuid:=auth.uid(); v_region text; v_id uuid; v_emblem text;
begin
 if v_user is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select region into v_region from public.commanders where user_id=v_user;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 if char_length(trim(p_name)) not between 3 and 28 then raise exception 'اسم القبيلة من 3 إلى 28 حرفاً'; end if;
 if exists(select 1 from public.tribe_members where user_id=v_user) then raise exception 'أنت عضو في قبيلة بالفعل'; end if;
 v_emblem:=case when p_emblem in ('🛡️','⚔️','🦅','🐺','🦁','☀️','🌙','🏹') then p_emblem else '🛡️' end;
 insert into public.tribes(name,region,leader_id,emblem) values(trim(p_name),v_region,v_user,v_emblem) returning id into v_id;
 insert into public.tribe_members(tribe_id,user_id,role) values(v_id,v_user,'leader');
 return v_id;
end; $$;
create or replace function public.create_tribe(p_name text, p_emblem text default '🛡️')
returns uuid language sql set search_path=public,pg_temp as $$ select private.create_tribe(p_name,p_emblem) $$;

create or replace function private.get_tribes_v2()
returns table(id uuid,name text,region text,members bigint,treasury_gold bigint,treasury_wheat bigint,treasury_wood bigint,my_tribe boolean,emblem text,level integer,xp bigint,bonus_power integer)
language sql stable security definer set search_path=public,pg_temp as $$
 select t.id,t.name,t.region,count(tm.user_id),t.treasury_gold,t.treasury_wheat,t.treasury_wood,
 bool_or(tm.user_id=auth.uid()),t.emblem,t.level,t.xp,t.bonus_power
 from public.tribes t left join public.tribe_members tm on tm.tribe_id=t.id
 where t.region=(select c.region from public.commanders c where c.user_id=auth.uid())
 group by t.id order by t.level desc,count(tm.user_id) desc,t.created_at asc limit 30;
$$;
create or replace function public.get_tribes_v2()
returns table(id uuid,name text,region text,members bigint,treasury_gold bigint,treasury_wheat bigint,treasury_wood bigint,my_tribe boolean,emblem text,level integer,xp bigint,bonus_power integer)
language sql set search_path=public,pg_temp as $$ select * from private.get_tribes_v2() $$;

create or replace function private.contribute_tribe(p_gold integer default 0,p_wheat integer default 0,p_wood integer default 0)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare v_member public.tribe_members; v_player public.commanders; v_level integer; v_xp bigint; v_bonus integer;
begin
 if auth.uid() is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 if p_gold<0 or p_wheat<0 or p_wood<0 or (p_gold+p_wheat+p_wood)=0 or p_gold>5000 or p_wheat>5000 or p_wood>5000 then raise exception 'حدد تبرعاً موجباً لا يتجاوز 5000 من كل مورد'; end if;
 select * into v_member from public.tribe_members where user_id=auth.uid();
 if not found then raise exception 'انضم إلى قبيلة أولاً'; end if;
 select * into v_player from public.commanders where user_id=auth.uid() for update;
 if v_player.gold<p_gold or v_player.wheat<p_wheat or v_player.wood<p_wood then raise exception 'مواردك غير كافية'; end if;
 update public.commanders set gold=gold-p_gold,wheat=wheat-p_wheat,wood=wood-p_wood,updated_at=now() where user_id=auth.uid();
 update public.tribes set treasury_gold=treasury_gold+p_gold,treasury_wheat=treasury_wheat+p_wheat,treasury_wood=treasury_wood+p_wood,
 xp=xp+p_gold+p_wheat+p_wood,level=1+floor((xp+p_gold+p_wheat+p_wood)/5000.0)::integer,
 bonus_power=greatest(0,floor((xp+p_gold+p_wheat+p_wood)/5000.0)::integer)*10
 where id=v_member.tribe_id returning level,xp,bonus_power into v_level,v_xp,v_bonus;
 return jsonb_build_object('gold',p_gold,'wheat',p_wheat,'wood',p_wood,'level',v_level,'xp',v_xp,'bonus_power',v_bonus);
end; $$;

create or replace function private.get_world_players()
returns table(user_id uuid,commander_name text,kingdom_name text,level integer,stage integer,army_power integer,created_at timestamptz)
language sql stable security definer set search_path=public,pg_temp as $$
 select c.user_id,c.commander_name,c.kingdom_name,c.level,c.stage,
 (coalesce((c.units->>'infantry')::integer,0)*12+coalesce((c.units->>'archers')::integer,0)*17+coalesce((c.units->>'cavalry')::integer,0)*32
 +floor(coalesce((c.buildings->>'wall')::integer,1)*35*0.25)+coalesce(t.bonus_power,0))::integer,c.created_at
 from public.commanders c left join public.tribe_members tm on tm.user_id=c.user_id left join public.tribes t on t.id=tm.tribe_id
 where auth.uid() is not null and c.user_id<>auth.uid() order by c.level desc,c.xp desc,c.created_at asc limit 30;
$$;
create or replace function private.get_leaderboard()
returns table(rank bigint,commander_name text,kingdom_name text,level integer,stage integer,army_power integer)
language sql stable security definer set search_path=public,pg_temp as $$
 select row_number() over(order by c.level desc,c.xp desc,c.created_at asc),c.commander_name,c.kingdom_name,c.level,c.stage,
 (coalesce((c.units->>'infantry')::integer,0)*12+coalesce((c.units->>'archers')::integer,0)*17+coalesce((c.units->>'cavalry')::integer,0)*32+coalesce(t.bonus_power,0))::integer
 from public.commanders c left join public.tribe_members tm on tm.user_id=c.user_id left join public.tribes t on t.id=tm.tribe_id
 where auth.uid() is not null order by c.level desc,c.xp desc,c.created_at asc limit 20;
$$;
create or replace function private.attack_player(p_target_user_id uuid)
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
 +floor(coalesce((a.buildings->>'wall')::integer,1)*35*0.25)::integer
 +coalesce((select t.bonus_power from public.tribe_members tm join public.tribes t on t.id=tm.tribe_id where tm.user_id=v_user),0);
 dp:=coalesce((d.units->>'infantry')::integer,0)*12+coalesce((d.units->>'archers')::integer,0)*17+coalesce((d.units->>'cavalry')::integer,0)*32
 +floor(coalesce((d.buildings->>'wall')::integer,1)*35*0.25)::integer
 +coalesce((select t.bonus_power from public.tribe_members tm join public.tribes t on t.id=tm.tribe_id where tm.user_id=p_target_user_id),0);
 won:=ap>dp;
 if won then
  loot_gold:=least(100,d.gold/10); loot_wheat:=least(80,d.wheat/10); loot_wood:=least(60,d.wood/10);
  update public.commanders set gold=gold+loot_gold,wheat=wheat+loot_wheat,wood=wood+loot_wood,last_pvp_at=now(),updated_at=now() where user_id=v_user;
  update public.commanders set gold=gold-loot_gold,wheat=wheat-loot_wheat,wood=wood-loot_wood,units=jsonb_set(units,'{infantry}',to_jsonb(greatest(0,coalesce((units->>'infantry')::integer,0)-1))),updated_at=now() where user_id=p_target_user_id;
 else
  update public.commanders set last_pvp_at=now(),units=jsonb_set(units,'{infantry}',to_jsonb(greatest(0,coalesce((units->>'infantry')::integer,0)-1))),updated_at=now() where user_id=v_user;
 end if;
 insert into public.battle_reports(attacker_id,defender_id,battle_type,attacker_name,defender_name,result,attacker_power,defender_power,loot)
 values(v_user,p_target_user_id,'pvp',a.commander_name,d.kingdom_name,case when won then 'victory' else 'defeat' end,ap,dp,jsonb_build_object('gold',loot_gold,'wheat',loot_wheat,'wood',loot_wood));
 return jsonb_build_object('won',won,'attacker_power',ap,'defender_power',dp,'loot',jsonb_build_object('gold',loot_gold,'wheat',loot_wheat,'wood',loot_wood));
end; $$;

create table if not exists private.game_admins(
 user_id uuid primary key references auth.users(id) on delete cascade,
 created_at timestamptz not null default now()
);
revoke all on private.game_admins from public,anon,authenticated;

create table if not exists public.topup_requests(
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null references auth.users(id) on delete cascade,
 package_key text not null check(package_key in ('bronze','silver','gold')),
 payment_method text not null check(payment_method in ('instapay','email')),
 payment_reference text not null check(char_length(trim(payment_reference)) between 4 and 120),
 status text not null default 'pending' check(status in ('pending','approved','rejected')),
 granted_gold integer not null default 0,granted_wheat integer not null default 0,granted_wood integer not null default 0,
 admin_note text,created_at timestamptz not null default now(),reviewed_at timestamptz
);
alter table public.topup_requests enable row level security;
revoke all on public.topup_requests from anon,authenticated;
grant select on public.topup_requests to authenticated;
drop policy if exists topup_read_own on public.topup_requests;
create policy topup_read_own on public.topup_requests for select to authenticated using(user_id=(select auth.uid()));

create index if not exists topup_requests_user_id_idx on public.topup_requests(user_id);
create or replace function private.submit_topup_request(p_package_key text,p_payment_method text,p_payment_reference text)
returns uuid language plpgsql security definer set search_path=public,pg_temp as $$
declare v_id uuid;
begin
 if auth.uid() is null then raise exception 'سجّل الدخول أولاً'; end if;
 if p_package_key not in ('bronze','silver','gold') then raise exception 'الباقة غير صالحة'; end if;
 if p_payment_method not in ('instapay','email') then raise exception 'وسيلة الدفع غير صالحة'; end if;
 if char_length(trim(p_payment_reference)) not between 4 and 120 then raise exception 'رقم العملية أو مرجع التحويل غير صالح'; end if;
 insert into public.topup_requests(user_id,package_key,payment_method,payment_reference)
 values(auth.uid(),p_package_key,p_payment_method,trim(p_payment_reference)) returning id into v_id;
 return v_id;
end; $$;
create or replace function public.submit_topup_request(p_package_key text,p_payment_method text,p_payment_reference text)
returns uuid language sql security invoker set search_path=public,pg_temp as $$
 select private.submit_topup_request(p_package_key,p_payment_method,p_payment_reference)
$$;

create or replace function private.admin_list_topups()
returns table(id uuid,user_id uuid,commander_name text,kingdom_name text,package_key text,payment_method text,payment_reference text,status text,created_at timestamptz)
language plpgsql stable security definer set search_path=public,private,pg_temp as $
begin
 if not exists(select 1 from private.game_admins a where a.user_id=auth.uid()) then raise exception 'غير مصرح للأدمن'; end if;
 return query select r.id,r.user_id,c.commander_name,c.kingdom_name,r.package_key,r.payment_method,r.payment_reference,r.status,r.created_at
 from public.topup_requests r left join public.commanders c on c.user_id=r.user_id order by r.created_at desc limit 100;
end; $$;
create or replace function public.admin_list_topups()
returns table(id uuid,user_id uuid,commander_name text,kingdom_name text,package_key text,payment_method text,payment_reference text,status text,created_at timestamptz)
language sql security invoker set search_path=public,pg_temp as $$ select * from private.admin_list_topups() $$;

create or replace function private.admin_review_topup(p_request_id uuid,p_approve boolean,p_note text default null)
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $
declare r public.topup_requests; v_gold integer; v_wheat integer; v_wood integer;
begin
 if not exists(select 1 from private.game_admins a where a.user_id=auth.uid()) then raise exception 'غير مصرح للأدمن'; end if;
 select * into r from public.topup_requests where id=p_request_id for update;
 if not found then raise exception 'طلب الشحن غير موجود'; end if;
 if r.status<>'pending' then raise exception 'تمت مراجعة هذا الطلب مسبقاً'; end if;
 if not p_approve then
  update public.topup_requests set status='rejected',admin_note=left(coalesce(p_note,''),300),reviewed_at=now() where id=p_request_id;
  return jsonb_build_object('status','rejected');
 end if;
 if r.package_key='bronze' then v_gold:=5000;v_wheat:=1000;v_wood:=1000;
 elsif r.package_key='silver' then v_gold:=15000;v_wheat:=4000;v_wood:=4000;
 else v_gold:=40000;v_wheat:=12000;v_wood:=12000; end if;
 update public.commanders set gold=gold+v_gold,wheat=wheat+v_wheat,wood=wood+v_wood,updated_at=now() where user_id=r.user_id;
 if not found then raise exception 'مملكة اللاعب غير موجودة'; end if;
 update public.topup_requests set status='approved',granted_gold=v_gold,granted_wheat=v_wheat,granted_wood=v_wood,admin_note=left(coalesce(p_note,''),300),reviewed_at=now() where id=p_request_id;
 return jsonb_build_object('status','approved','gold',v_gold,'wheat',v_wheat,'wood',v_wood);
end; $$;
create or replace function public.admin_review_topup(p_request_id uuid,p_approve boolean,p_note text default null)
returns jsonb language sql security invoker set search_path=public,pg_temp as $$ select private.admin_review_topup(p_request_id,p_approve,p_note) $$;

revoke all on public.topup_requests from anon,authenticated;
grant select on public.topup_requests to authenticated;
revoke all on function public.submit_topup_request(text,text,text) from public,anon;
grant execute on function public.submit_topup_request(text,text,text) to authenticated;
revoke all on function public.admin_list_topups() from public,anon;
grant execute on function public.admin_list_topups() to authenticated;
revoke all on function public.admin_review_topup(uuid,boolean,text) from public,anon;
grant execute on function public.admin_review_topup(uuid,boolean,text) to authenticated;
