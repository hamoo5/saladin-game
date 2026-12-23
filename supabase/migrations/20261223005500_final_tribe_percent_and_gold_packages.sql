-- Applied in Supabase: final alliance percentage, tribe leaderboard, and gold-only top-ups.
alter table public.tribes add column if not exists bonus_percent integer not null default 0 check (bonus_percent >= 0);
update public.tribes set bonus_percent=greatest(0,coalesce(bonus_power,0)), bonus_power=greatest(0,coalesce(bonus_power,0));

create or replace function private.contribute_tribe(p_gold integer default 0,p_wheat integer default 0,p_wood integer default 0)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare v_member public.tribe_members; v_player public.commanders; v_level integer; v_xp bigint; v_bonus integer;
begin
 if auth.uid() is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 if p_gold<0 or p_wheat<0 or p_wood<>0 or (p_gold+p_wheat)=0 or p_gold>5000 or p_wheat>5000 then raise exception 'التبرع متاح بالذهب أو القمح فقط، وبحد أقصى 5000 من كل مورد'; end if;
 select * into v_member from public.tribe_members where user_id=auth.uid();
 if not found then raise exception 'انضم إلى قبيلة أولاً'; end if;
 select * into v_player from public.commanders where user_id=auth.uid() for update;
 if v_player.gold<p_gold or v_player.wheat<p_wheat then raise exception 'مواردك غير كافية'; end if;
 update public.commanders set gold=gold-p_gold,wheat=wheat-p_wheat,updated_at=now() where user_id=auth.uid();
 update public.tribes set treasury_gold=treasury_gold+p_gold,treasury_wheat=treasury_wheat+p_wheat,
 xp=xp+p_gold+p_wheat,level=1+floor((xp+p_gold+p_wheat)/5000.0)::integer,
 bonus_percent=greatest(0,floor((xp+p_gold+p_wheat)/5000.0)::integer)*2,
 bonus_power=greatest(0,floor((xp+p_gold+p_wheat)/5000.0)::integer)*2
 where id=v_member.tribe_id returning level,xp,bonus_percent into v_level,v_xp,v_bonus;
 return jsonb_build_object('gold',p_gold,'wheat',p_wheat,'level',v_level,'xp',v_xp,'bonus_percent',v_bonus);
end; $$;
create or replace function public.contribute_tribe(p_gold integer default 0,p_wheat integer default 0,p_wood integer default 0)
returns jsonb language sql security invoker set search_path=public,pg_temp as $$ select private.contribute_tribe(p_gold,p_wheat,p_wood) $$;

drop function if exists public.get_tribes_v2();
drop function if exists private.get_tribes_v2();
create function private.get_tribes_v2()
returns table(id uuid,name text,region text,members bigint,treasury_gold bigint,treasury_wheat bigint,treasury_wood bigint,my_tribe boolean,emblem text,level integer,xp bigint,bonus_power integer,bonus_percent integer)
language sql stable security definer set search_path=public,pg_temp as $$
 select t.id,t.name,t.region,count(tm.user_id),t.treasury_gold,t.treasury_wheat,t.treasury_wood,
 coalesce(bool_or(tm.user_id=auth.uid()),false),t.emblem,t.level,t.xp,t.bonus_percent,t.bonus_percent
 from public.tribes t left join public.tribe_members tm on tm.tribe_id=t.id
 where t.region=(select c.region from public.commanders c where c.user_id=auth.uid())
 group by t.id order by t.level desc,t.xp desc,count(tm.user_id) desc,t.created_at asc limit 30;
$$;
create function public.get_tribes_v2()
returns table(id uuid,name text,region text,members bigint,treasury_gold bigint,treasury_wheat bigint,treasury_wood bigint,my_tribe boolean,emblem text,level integer,xp bigint,bonus_power integer,bonus_percent integer)
language sql security invoker set search_path=public,pg_temp as $$ select * from private.get_tribes_v2() $$;

create or replace function private.get_tribe_leaderboard()
returns table(rank bigint,id uuid,name text,region text,members bigint,level integer,xp bigint,bonus_percent integer)
language sql stable security definer set search_path=public,pg_temp as $$
 select row_number() over(order by t.level desc,t.xp desc,count(tm.user_id) desc,t.created_at asc),t.id,t.name,t.region,count(tm.user_id),t.level,t.xp,t.bonus_percent
 from public.tribes t left join public.tribe_members tm on tm.tribe_id=t.id
 group by t.id order by t.level desc,t.xp desc,count(tm.user_id) desc,t.created_at asc limit 20;
$$;
create or replace function public.get_tribe_leaderboard()
returns table(rank bigint,id uuid,name text,region text,members bigint,level integer,xp bigint,bonus_percent integer)
language sql security invoker set search_path=public,pg_temp as $$ select * from private.get_tribe_leaderboard() $$;
revoke all on function public.get_tribe_leaderboard() from public,anon;
grant execute on function public.get_tribe_leaderboard() to authenticated;

create or replace function private.get_world_players()
returns table(user_id uuid,commander_name text,kingdom_name text,level integer,stage integer,army_power integer,created_at timestamptz)
language sql stable security definer set search_path=public,pg_temp as $$
 select c.user_id,c.commander_name,c.kingdom_name,c.level,c.stage,
 round((coalesce((c.units->>'infantry')::integer,0)*12+coalesce((c.units->>'archers')::integer,0)*17+coalesce((c.units->>'cavalry')::integer,0)*32+floor(coalesce((c.buildings->>'wall')::integer,1)*35*0.25))*(1+coalesce(t.bonus_percent,0)/100.0))::integer,c.created_at
 from public.commanders c left join public.tribe_members tm on tm.user_id=c.user_id left join public.tribes t on t.id=tm.tribe_id
 where auth.uid() is not null and c.user_id<>auth.uid() order by c.level desc,c.xp desc,c.created_at asc limit 30;
$$;
create or replace function public.get_world_players()
returns table(user_id uuid,commander_name text,kingdom_name text,level integer,stage integer,army_power integer,created_at timestamptz)
language sql security invoker set search_path=public,pg_temp as $$ select * from private.get_world_players() $$;

create or replace function private.get_leaderboard()
returns table(rank bigint,commander_name text,kingdom_name text,level integer,stage integer,army_power integer)
language sql stable security definer set search_path=public,pg_temp as $$
 select row_number() over(order by c.level desc,c.xp desc,c.created_at asc),c.commander_name,c.kingdom_name,c.level,c.stage,
 round((coalesce((c.units->>'infantry')::integer,0)*12+coalesce((c.units->>'archers')::integer,0)*17+coalesce((c.units->>'cavalry')::integer,0)*32+floor(coalesce((c.buildings->>'wall')::integer,1)*35*0.25))*(1+coalesce(t.bonus_percent,0)/100.0))::integer
 from public.commanders c left join public.tribe_members tm on tm.user_id=c.user_id left join public.tribes t on t.id=tm.tribe_id
 where auth.uid() is not null order by c.level desc,c.xp desc,c.created_at asc limit 20;
$$;
create or replace function public.get_leaderboard()
returns table(rank bigint,commander_name text,kingdom_name text,level integer,stage integer,army_power integer)
language sql security invoker set search_path=public,pg_temp as $$ select * from private.get_leaderboard() $$;

create or replace function private.attack_player(p_target_user_id uuid)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare v_user uuid:=auth.uid(); a public.commanders%rowtype; d public.commanders%rowtype; ap integer; dp integer; abase numeric; dbase numeric; abonus integer:=0; dbonus integer:=0; won boolean; loot_gold bigint:=0; loot_wheat bigint:=0; loot_wood bigint:=0;
begin
 if v_user is null then raise exception 'جلسة اللاعب غير صالحة.'; end if;
 if p_target_user_id is null or p_target_user_id=v_user then raise exception 'اختر مملكة أخرى للهجوم.'; end if;
 perform 1 from public.commanders where user_id in(v_user,p_target_user_id) order by user_id for update;
 select * into a from public.commanders where user_id=v_user; if not found then raise exception 'أنشئ مملكتك أولاً.'; end if;
 select * into d from public.commanders where user_id=p_target_user_id; if not found then raise exception 'المملكة المستهدفة غير موجودة.'; end if;
 if a.last_pvp_at is not null and a.last_pvp_at>now()-interval '5 minutes' then raise exception 'انتظر خمس دقائق قبل الهجوم التالي.'; end if;
 select coalesce((select t.bonus_percent from public.tribe_members tm join public.tribes t on t.id=tm.tribe_id where tm.user_id=v_user),0) into abonus;
 select coalesce((select t.bonus_percent from public.tribe_members tm join public.tribes t on t.id=tm.tribe_id where tm.user_id=p_target_user_id),0) into dbonus;
 abase:=coalesce((a.units->>'infantry')::integer,0)*12+coalesce((a.units->>'archers')::integer,0)*17+coalesce((a.units->>'cavalry')::integer,0)*32+floor(coalesce((a.buildings->>'wall')::integer,1)*35*0.25);
 dbase:=coalesce((d.units->>'infantry')::integer,0)*12+coalesce((d.units->>'archers')::integer,0)*17+coalesce((d.units->>'cavalry')::integer,0)*32+floor(coalesce((d.buildings->>'wall')::integer,1)*35*0.25);
 ap:=round(abase*(1+abonus/100.0))::integer; dp:=round(dbase*(1+dbonus/100.0))::integer; won:=ap>dp;
 if won then
  loot_gold:=least(100,d.gold/10); loot_wheat:=least(80,d.wheat/10); loot_wood:=least(60,d.wood/10);
  update public.commanders set gold=gold+loot_gold,wheat=wheat+loot_wheat,wood=wood+loot_wood,last_pvp_at=now(),updated_at=now() where user_id=v_user;
  update public.commanders set gold=gold-loot_gold,wheat=wheat-loot_wheat,wood=wood-loot_wood,units=jsonb_set(units,'{infantry}',to_jsonb(greatest(0,coalesce((units->>'infantry')::integer,0)-1))),updated_at=now() where user_id=p_target_user_id;
 else update public.commanders set last_pvp_at=now(),units=jsonb_set(units,'{infantry}',to_jsonb(greatest(0,coalesce((units->>'infantry')::integer,0)-1))),updated_at=now() where user_id=v_user; end if;
 insert into public.battle_reports(attacker_id,defender_id,battle_type,attacker_name,defender_name,result,attacker_power,defender_power,loot)
 values(v_user,p_target_user_id,'pvp',a.commander_name,d.kingdom_name,case when won then 'victory' else 'defeat' end,ap,dp,jsonb_build_object('gold',loot_gold,'wheat',loot_wheat,'wood',loot_wood));
 return jsonb_build_object('won',won,'attacker_power',ap,'defender_power',dp,'attacker_bonus_percent',abonus,'defender_bonus_percent',dbonus,'loot',jsonb_build_object('gold',loot_gold,'wheat',loot_wheat,'wood',loot_wood));
end; $$;
create or replace function public.attack_player(p_target_user_id uuid)
returns jsonb language sql security invoker set search_path=public,pg_temp as $$ select private.attack_player(p_target_user_id) $$;

alter table public.topup_requests add column if not exists player_name_snapshot text;
alter table public.topup_requests drop constraint if exists topup_requests_package_key_check;
alter table public.topup_requests add constraint topup_requests_package_key_check check(package_key in ('knight','commander','sultan'));
drop function if exists public.submit_topup_request(text,text,text);
drop function if exists private.submit_topup_request(text,text,text);
drop function if exists public.submit_topup_request(text,text,text,text);
drop function if exists private.submit_topup_request(text,text,text,text);
create function private.submit_topup_request(p_package_key text,p_payment_method text,p_payment_reference text,p_player_name text)
returns uuid language plpgsql security definer set search_path=public,pg_temp as $$
declare v_id uuid; v_actual_name text;
begin
 if auth.uid() is null then raise exception 'سجّل الدخول أولاً'; end if;
 if p_package_key not in ('knight','commander','sultan') then raise exception 'الباقة غير صالحة'; end if;
 if p_payment_method not in ('instapay','email') then raise exception 'وسيلة الدفع غير صالحة'; end if;
 if char_length(trim(p_payment_reference)) not between 4 and 120 then raise exception 'رقم العملية أو مرجع التحويل غير صالح'; end if;
 if char_length(trim(p_player_name)) not between 2 and 40 then raise exception 'اكتب اسم حسابك كما يظهر في اللعبة'; end if;
 select commander_name into v_actual_name from public.commanders where user_id=auth.uid();
 if v_actual_name is null or lower(trim(v_actual_name))<>lower(trim(p_player_name)) then raise exception 'اسم الحساب لا يطابق اسم القائد المسجل في اللعبة'; end if;
 insert into public.topup_requests(user_id,package_key,payment_method,payment_reference,player_name_snapshot)
 values(auth.uid(),p_package_key,p_payment_method,trim(p_payment_reference),trim(p_player_name)) returning id into v_id;
 return v_id;
end; $$;
create function public.submit_topup_request(p_package_key text,p_payment_method text,p_payment_reference text,p_player_name text)
returns uuid language sql security invoker set search_path=public,pg_temp as $$ select private.submit_topup_request(p_package_key,p_payment_method,p_payment_reference,p_player_name) $$;
revoke all on function public.submit_topup_request(text,text,text,text) from public,anon;
grant execute on function public.submit_topup_request(text,text,text,text) to authenticated;

drop function if exists public.admin_list_topups();
drop function if exists private.admin_list_topups();
create function private.admin_list_topups()
returns table(id uuid,user_id uuid,commander_name text,kingdom_name text,player_name text,package_key text,payment_method text,payment_reference text,status text,created_at timestamptz)
language plpgsql stable security definer set search_path=public,private,pg_temp as $$
begin
 if not exists(select 1 from private.game_admins a where a.user_id=auth.uid()) then raise exception 'غير مصرح للأدمن'; end if;
 return query select r.id,r.user_id,c.commander_name,c.kingdom_name,r.player_name_snapshot,r.package_key,r.payment_method,r.payment_reference,r.status,r.created_at from public.topup_requests r left join public.commanders c on c.user_id=r.user_id order by r.created_at desc limit 100;
end; $$;
create function public.admin_list_topups()
returns table(id uuid,user_id uuid,commander_name text,kingdom_name text,player_name text,package_key text,payment_method text,payment_reference text,status text,created_at timestamptz)
language sql security invoker set search_path=public,pg_temp as $$ select * from private.admin_list_topups() $$;
revoke all on function public.admin_list_topups() from public,anon;
grant execute on function public.admin_list_topups() to authenticated;

create or replace function private.admin_review_topup(p_request_id uuid,p_approve boolean,p_note text default null)
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare r public.topup_requests; v_gold integer;
begin
 if not exists(select 1 from private.game_admins a where a.user_id=auth.uid()) then raise exception 'غير مصرح للأدمن'; end if;
 select * into r from public.topup_requests where id=p_request_id for update; if not found then raise exception 'طلب الشحن غير موجود'; end if;
 if r.status<>'pending' then raise exception 'تمت مراجعة هذا الطلب مسبقاً'; end if;
 if not p_approve then update public.topup_requests set status='rejected',admin_note=left(coalesce(p_note,''),300),reviewed_at=now() where id=p_request_id; return jsonb_build_object('status','rejected'); end if;
 if r.package_key='knight' then v_gold:=1000; elsif r.package_key='commander' then v_gold:=3000; elsif r.package_key='sultan' then v_gold:=8000; else raise exception 'باقة غير معروفة'; end if;
 update public.commanders set gold=gold+v_gold,updated_at=now() where user_id=r.user_id; if not found then raise exception 'مملكة اللاعب غير موجودة'; end if;
 update public.topup_requests set status='approved',granted_gold=v_gold,granted_wheat=0,granted_wood=0,admin_note=left(coalesce(p_note,''),300),reviewed_at=now() where id=p_request_id;
 return jsonb_build_object('status','approved','gold',v_gold);
end; $$;
create or replace function public.admin_review_topup(p_request_id uuid,p_approve boolean,p_note text default null)
returns jsonb language sql security invoker set search_path=public,pg_temp as $$ select private.admin_review_topup(p_request_id,p_approve,p_note) $$;
revoke all on function public.admin_review_topup(uuid,boolean,text) from public,anon;
grant execute on function public.admin_review_topup(uuid,boolean,text) to authenticated;
revoke all on public.topup_requests from anon,authenticated;
grant select on public.topup_requests to authenticated;
