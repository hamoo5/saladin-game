alter table public.commanders
 add column if not exists active_leaders jsonb not null default '[]'::jsonb,
 add column if not exists peace_shield_until timestamptz,
 add column if not exists last_shield_reward_at timestamptz,
 add column if not exists claimed_achievements jsonb not null default '[]'::jsonb;

create or replace function private.active_leader_bonus(p_lineup jsonb,p_mode text)
returns integer language sql immutable set search_path=public,pg_temp as $$
 select (case when coalesce(p_lineup,'[]'::jsonb) ? 'taqi' and p_mode<>'defense' then 8 else 0 end)
       +(case when coalesce(p_lineup,'[]'::jsonb) ? 'qarq' and p_mode<>'attack' then 10 else 0 end)
       +(case when coalesce(p_lineup,'[]'::jsonb) ? 'lu_lu' and p_mode<>'defense' then 6 else 0 end);
$$;

create or replace function private.set_commander_lineup(p_leaders jsonb)
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid(); c public.commanders%rowtype; n integer;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 if p_leaders is null or jsonb_typeof(p_leaders)<>'array' then raise exception 'اختر تشكيل القادة'; end if;
 n:=jsonb_array_length(p_leaders);
 if n>4 then raise exception 'التشكيل يسمح بأربعة قادة فقط'; end if;
 if exists(select 1 from jsonb_array_elements_text(p_leaders) x where x not in ('taqi','qarq','lu_lu')) then raise exception 'يوجد قائد غير معروف'; end if;
 if (select count(distinct x) from jsonb_array_elements_text(p_leaders) x)<>n then raise exception 'لا يمكن تكرار القائد'; end if;
 select * into c from public.commanders where user_id=u for update;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 if exists(select 1 from jsonb_array_elements_text(p_leaders) x where coalesce((c.leaders->>x)::integer,0)<>1) then raise exception 'لا يمكنك اختيار قائد لم تجنده'; end if;
 update public.commanders set active_leaders=p_leaders,updated_at=now() where user_id=u;
 return jsonb_build_object('active_leaders',p_leaders,'attack_bonus',private.active_leader_bonus(p_leaders,'attack'),'defense_bonus',private.active_leader_bonus(p_leaders,'defense'));
end; $$;
create or replace function public.set_commander_lineup(p_leaders jsonb)
returns jsonb language sql security invoker set search_path=public,private,pg_temp as $$ select private.set_commander_lineup(p_leaders) $$;
revoke all on function public.set_commander_lineup(jsonb) from public,anon;
grant execute on function public.set_commander_lineup(jsonb) to authenticated;

create or replace function private.claim_daily_shield()
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid(); c public.commanders%rowtype; until_at timestamptz;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into c from public.commanders where user_id=u for update;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 if c.peace_shield_until>now() then raise exception 'درع الحماية مفعل بالفعل'; end if;
 if c.last_shield_reward_at>now()-interval '24 hours' then raise exception 'يمكنك استلام درع المكافأة مرة كل 24 ساعة'; end if;
 until_at:=now()+interval '2 hours';
 update public.commanders set peace_shield_until=until_at,last_shield_reward_at=now(),updated_at=now() where user_id=u;
 return jsonb_build_object('shield_until',until_at,'duration_hours',2,'source','daily');
end; $$;
create or replace function public.claim_daily_shield()
returns jsonb language sql security invoker set search_path=public,private,pg_temp as $$ select private.claim_daily_shield() $$;
revoke all on function public.claim_daily_shield() from public,anon;
grant execute on function public.claim_daily_shield() to authenticated;

create or replace function private.purchase_peace_shield()
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid(); c public.commanders%rowtype; until_at timestamptz;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into c from public.commanders where user_id=u for update;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 if c.peace_shield_until>now() then raise exception 'درع الحماية مفعل بالفعل'; end if;
 if c.gold<500 then raise exception 'تحتاج إلى 500 ذهب لشراء درع الحماية'; end if;
 until_at:=now()+interval '2 hours';
 update public.commanders set gold=gold-500,peace_shield_until=until_at,updated_at=now() where user_id=u;
 return jsonb_build_object('shield_until',until_at,'duration_hours',2,'gold_spent',500,'source','support_store');
end; $$;
create or replace function public.purchase_peace_shield()
returns jsonb language sql security invoker set search_path=public,private,pg_temp as $$ select private.purchase_peace_shield() $$;
revoke all on function public.purchase_peace_shield() from public,anon;
grant execute on function public.purchase_peace_shield() to authenticated;

create or replace function private.get_commander_achievements()
returns jsonb language plpgsql stable security definer set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid(); c public.commanders%rowtype; wins integer; total_build integer; claimed jsonb;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into c from public.commanders where user_id=u;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 select count(*) into wins from public.battle_reports where attacker_id=u and battle_type='pvp' and result='victory';
 total_build:=coalesce((c.buildings->>'farm')::integer,1)+coalesce((c.buildings->>'mine')::integer,1)+coalesce((c.buildings->>'sawmill')::integer,1)+coalesce((c.buildings->>'wall')::integer,1);
 claimed:=coalesce(c.claimed_achievements,'[]'::jsonb);
 return jsonb_build_array(
 jsonb_build_object('key','wall_5','title','حصن لا يُقهر','description','ارفع مستوى الأسوار إلى 5','progress',coalesce((c.buildings->>'wall')::integer,1),'target',5,'reward',250,'claimed',claimed ? 'wall_5'),
 jsonb_build_object('key','builder_12','title','معماري المملكة','description','اجعل مجموع مستويات مبانيك 12','progress',total_build,'target',12,'reward',500,'claimed',claimed ? 'builder_12'),
 jsonb_build_object('key','pvp_3','title','بطل الساحات','description','حقق 3 انتصارات ضد لاعبين','progress',wins,'target',3,'reward',750,'claimed',claimed ? 'pvp_3'),
 jsonb_build_object('key','campaign_4','title','محرر المدن','description','أكمل مراحل الحملة الأربع','progress',coalesce(c.stage,0),'target',4,'reward',1000,'claimed',claimed ? 'campaign_4'));
end; $$;
create or replace function public.get_commander_achievements()
returns jsonb language sql security invoker set search_path=public,private,pg_temp as $$ select private.get_commander_achievements() $$;
revoke all on function public.get_commander_achievements() from public,anon;
grant execute on function public.get_commander_achievements() to authenticated;

create or replace function private.claim_commander_achievement(p_key text)
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid(); c public.commanders%rowtype; a jsonb; reward_gold integer;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into c from public.commanders where user_id=u for update;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 select x into a from jsonb_array_elements(private.get_commander_achievements()) x where x->>'key'=p_key;
 if a is null then raise exception 'الإنجاز غير معروف'; end if;
 if coalesce((a->>'claimed')::boolean,false) then raise exception 'استلمت مكافأة هذا الإنجاز بالفعل'; end if;
 if (a->>'progress')::integer<(a->>'target')::integer then raise exception 'لم تحقق شروط الإنجاز بعد'; end if;
 reward_gold:=(a->>'reward')::integer;
 update public.commanders set gold=gold+reward_gold,claimed_achievements=coalesce(claimed_achievements,'[]'::jsonb)||jsonb_build_array(p_key),updated_at=now() where user_id=u;
 return jsonb_build_object('key',p_key,'title',a->>'title','gold',reward_gold);
end; $$;
create or replace function public.claim_commander_achievement(p_key text)
returns jsonb language sql security invoker set search_path=public,private,pg_temp as $$ select private.claim_commander_achievement(p_key) $$;
revoke all on function public.claim_commander_achievement(text) from public,anon;
grant execute on function public.claim_commander_achievement(text) to authenticated;

drop function if exists public.get_world_players();
drop function if exists private.get_world_players();
create function private.get_world_players()
returns table(user_id uuid,commander_name text,kingdom_name text,level integer,stage integer,army_power integer,created_at timestamptz,tribe_name text,tribe_emblem text,shield_until timestamptz)
language sql stable security definer set search_path=public,private,pg_temp as $$
 select c.user_id,c.commander_name,c.kingdom_name,c.level,c.stage,
 round((coalesce((c.units->>'infantry')::integer,0)*12+coalesce((c.units->>'archers')::integer,0)*17+coalesce((c.units->>'cavalry')::integer,0)*32+floor(coalesce((c.buildings->>'wall')::integer,1)*35*0.25))*(1+coalesce(t.bonus_percent,0)/100.0)*(1+private.active_leader_bonus(c.active_leaders,'power')/100.0))::integer,
 c.created_at,t.name,t.emblem,c.peace_shield_until
 from public.commanders c left join public.tribe_members tm on tm.user_id=c.user_id left join public.tribes t on t.id=tm.tribe_id
 where auth.uid() is not null and c.user_id<>auth.uid() order by c.level desc,c.xp desc,c.created_at asc limit 30;
$$;
create function public.get_world_players()
returns table(user_id uuid,commander_name text,kingdom_name text,level integer,stage integer,army_power integer,created_at timestamptz,tribe_name text,tribe_emblem text,shield_until timestamptz)
language sql security invoker set search_path=public,private,pg_temp as $$ select * from private.get_world_players() $$;
revoke all on function public.get_world_players() from public,anon;
grant execute on function public.get_world_players() to authenticated;

drop function if exists public.get_leaderboard();
drop function if exists private.get_leaderboard();
create function private.get_leaderboard()
returns table(rank bigint,commander_name text,kingdom_name text,level integer,stage integer,army_power integer,tribe_name text,tribe_emblem text)
language sql stable security definer set search_path=public,private,pg_temp as $$
 select row_number() over(order by c.level desc,c.xp desc,c.created_at asc),c.commander_name,c.kingdom_name,c.level,c.stage,
 round((coalesce((c.units->>'infantry')::integer,0)*12+coalesce((c.units->>'archers')::integer,0)*17+coalesce((c.units->>'cavalry')::integer,0)*32+floor(coalesce((c.buildings->>'wall')::integer,1)*35*0.25))*(1+coalesce(t.bonus_percent,0)/100.0)*(1+private.active_leader_bonus(c.active_leaders,'power')/100.0))::integer,
 t.name,t.emblem
 from public.commanders c left join public.tribe_members tm on tm.user_id=c.user_id left join public.tribes t on t.id=tm.tribe_id
 where auth.uid() is not null order by c.level desc,c.xp desc,c.created_at asc limit 20;
$$;
create function public.get_leaderboard()
returns table(rank bigint,commander_name text,kingdom_name text,level integer,stage integer,army_power integer,tribe_name text,tribe_emblem text)
language sql security invoker set search_path=public,private,pg_temp as $$ select * from private.get_leaderboard() $$;
revoke all on function public.get_leaderboard() from public,anon;
grant execute on function public.get_leaderboard() to authenticated;

create or replace function private.attack_player(p_target_user_id uuid)
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid(); a public.commanders%rowtype; d public.commanders%rowtype; ap integer; dp integer; abase numeric; dbase numeric; abonus integer:=0; dbonus integer:=0; al integer:=0; dl integer:=0; won boolean; lg bigint:=0; lw bigint:=0; lwood bigint:=0;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة.'; end if;
 if p_target_user_id is null or p_target_user_id=u then raise exception 'اختر مملكة أخرى للهجوم.'; end if;
 perform 1 from public.commanders where user_id in(u,p_target_user_id) order by user_id for update;
 select * into a from public.commanders where user_id=u; if not found then raise exception 'أنشئ مملكتك أولاً.'; end if;
 select * into d from public.commanders where user_id=p_target_user_id; if not found then raise exception 'المملكة المستهدفة غير موجودة.'; end if;
 if d.peace_shield_until>now() then raise exception 'هذه المملكة محمية بدرع سلام لمدة محدودة.'; end if;
 if a.last_pvp_at is not null and a.last_pvp_at>now()-interval '5 minutes' then raise exception 'انتظر خمس دقائق قبل الهجوم التالي.'; end if;
 select coalesce((select t.bonus_percent from public.tribe_members tm join public.tribes t on t.id=tm.tribe_id where tm.user_id=u),0) into abonus;
 select coalesce((select t.bonus_percent from public.tribe_members tm join public.tribes t on t.id=tm.tribe_id where tm.user_id=p_target_user_id),0) into dbonus;
 al:=private.active_leader_bonus(a.active_leaders,'attack'); dl:=private.active_leader_bonus(d.active_leaders,'defense');
 abase:=coalesce((a.units->>'infantry')::integer,0)*12+coalesce((a.units->>'archers')::integer,0)*17+coalesce((a.units->>'cavalry')::integer,0)*32+floor(coalesce((a.buildings->>'wall')::integer,1)*35*0.25);
 dbase:=coalesce((d.units->>'infantry')::integer,0)*12+coalesce((d.units->>'archers')::integer,0)*17+coalesce((d.units->>'cavalry')::integer,0)*32+floor(coalesce((d.buildings->>'wall')::integer,1)*35*0.25);
 ap:=round(abase*(1+abonus/100.0)*(1+al/100.0))::integer; dp:=round(dbase*(1+dbonus/100.0)*(1+dl/100.0))::integer; won:=ap>dp;
 if won then
  lg:=least(100,d.gold/10); lw:=least(80,d.wheat/10); lwood:=least(60,d.wood/10);
  update public.commanders set gold=gold+lg,wheat=wheat+lw,wood=wood+lwood,last_pvp_at=now(),peace_shield_until=null,updated_at=now() where user_id=u;
  update public.commanders set gold=gold-lg,wheat=wheat-lw,wood=wood-lwood,units=jsonb_set(units,'{infantry}',to_jsonb(greatest(0,coalesce((units->>'infantry')::integer,0)-1))),updated_at=now() where user_id=p_target_user_id;
 else
  update public.commanders set last_pvp_at=now(),peace_shield_until=null,units=jsonb_set(units,'{infantry}',to_jsonb(greatest(0,coalesce((units->>'infantry')::integer,0)-1))),updated_at=now() where user_id=u;
 end if;
 insert into public.battle_reports(attacker_id,defender_id,battle_type,attacker_name,defender_name,result,attacker_power,defender_power,loot)
 values(u,p_target_user_id,'pvp',a.commander_name,d.kingdom_name,case when won then 'victory' else 'defeat' end,ap,dp,jsonb_build_object('gold',lg,'wheat',lw,'wood',lwood));
 return jsonb_build_object('won',won,'attacker_power',ap,'defender_power',dp,'attacker_leader_bonus',al,'defender_leader_bonus',dl,'loot',jsonb_build_object('gold',lg,'wheat',lw,'wood',lwood));
end; $$;

do $$
declare v_def text; v_old text; v_new text;
begin
 v_def:=pg_get_functiondef('private.perform_game_action(text,text)'::regprocedure);
 v_old:='coalesce((v_row.buildings->>''wall'')::integer,1)*9;';
 v_new:='round((coalesce((v_row.buildings->>''wall'')::integer,1)*9)*(1+private.active_leader_bonus(v_row.active_leaders,''attack'')/100.0))::integer;';
 if position(v_old in v_def)=0 then raise exception 'Could not patch campaign battle strength expression'; end if;
 execute replace(v_def,v_old,v_new);
end $$;

create or replace function private.attack_world_boss()
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid(); c public.commanders%rowtype; b public.world_boss_state%rowtype; p integer; dmg bigint; g integer; w integer; v_wood_reward integer; xp_add integer; hp bigint; cyc bigint; lv integer; xpleft integer; lb integer;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into b from public.world_boss_state where id=1 for update;
 if not found then raise exception 'زعيم العالم غير جاهز'; end if;
 if b.current_hp<=0 then update public.world_boss_state set current_hp=max_hp,cycle=cycle+1,updated_at=now() where id=1 returning * into b; end if;
 select * into c from public.commanders where user_id=u for update;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 if c.last_world_boss_at is not null and c.last_world_boss_at>now()-interval '20 seconds' then raise exception 'استرح 20 ثانية قبل إرسال الجيش مرة أخرى'; end if;
 lb:=private.active_leader_bonus(c.active_leaders,'attack');
 p:=round((coalesce((c.units->>'infantry')::integer,0)*12+coalesce((c.units->>'archers')::integer,0)*17+coalesce((c.units->>'cavalry')::integer,0)*32+coalesce((c.buildings->>'wall')::integer,1)*9)*(1+lb/100.0))::integer;
 if p<=0 then raise exception 'درّب بعض الجنود أولاً قبل مواجهة الزعيم'; end if;
 dmg:=least(greatest(1,least(2500,round(p*1.8)::bigint)),b.current_hp); hp:=greatest(0,b.current_hp-dmg); cyc:=b.cycle;
 g:=greatest(1,ceil(dmg/10.0)::integer); w:=greatest(1,ceil(dmg/14.0)::integer); v_wood_reward:=greatest(1,ceil(dmg/18.0)::integer); xp_add:=greatest(1,ceil(dmg/12.0)::integer);
 update public.world_boss_state set current_hp=hp,updated_at=now() where id=1;
 insert into public.world_boss_hits(cycle,user_id,commander_name,total_damage,attacks,updated_at) values(cyc,u,c.commander_name,dmg,1,now())
 on conflict(cycle,user_id) do update set commander_name=excluded.commander_name,total_damage=public.world_boss_hits.total_damage+excluded.total_damage,attacks=public.world_boss_hits.attacks+1,updated_at=now();
 update public.commanders set gold=gold+g,wheat=wheat+w,wood=wood+v_wood_reward,xp=xp+xp_add,last_world_boss_at=now(),updated_at=now() where user_id=u returning level,xp into lv,xpleft;
 while xpleft>=lv*100 loop update public.commanders set xp=xp-(level*100),level=level+1,gold=gold+40,updated_at=now() where user_id=u returning level,xp into lv,xpleft; end loop;
 return jsonb_build_object('damage',dmg,'gold',g,'wheat',w,'wood',v_wood_reward,'xp',xp_add,'current_hp',hp,'max_hp',b.max_hp,'cycle',cyc,'boss_defeated',hp=0,'leader_bonus',lb);
end; $$;
