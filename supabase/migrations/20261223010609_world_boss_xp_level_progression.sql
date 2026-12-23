-- Keep world boss XP consistent with the main campaign: promote levels and grant the usual level-up gold.
create or replace function private.attack_world_boss()
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare
 v_user uuid:=auth.uid();
 v_player public.commanders%rowtype;
 v_boss public.world_boss_state%rowtype;
 v_power integer;
 v_damage bigint;
 v_gold integer;
 v_wheat integer;
 v_wood integer;
 v_xp integer;
 v_new_hp bigint;
 v_cycle bigint;
 v_level integer;
 v_xp_left integer;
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
 v_damage:=greatest(1,least(2500,round(v_power*1.8)::bigint)); v_damage:=least(v_damage,v_boss.current_hp);
 v_new_hp:=greatest(0,v_boss.current_hp-v_damage); v_cycle:=v_boss.cycle;
 v_gold:=greatest(1,ceil(v_damage/10.0)::integer); v_wheat:=greatest(1,ceil(v_damage/14.0)::integer); v_wood:=greatest(1,ceil(v_damage/18.0)::integer); v_xp:=greatest(1,ceil(v_damage/12.0)::integer);
 update public.world_boss_state set current_hp=v_new_hp,updated_at=now() where id=1;
 insert into public.world_boss_hits(cycle,user_id,commander_name,total_damage,attacks,updated_at) values(v_cycle,v_user,v_player.commander_name,v_damage,1,now())
 on conflict(cycle,user_id) do update set commander_name=excluded.commander_name,total_damage=public.world_boss_hits.total_damage+excluded.total_damage,attacks=public.world_boss_hits.attacks+1,updated_at=now();
 update public.commanders set gold=gold+v_gold,wheat=wheat+v_wheat,wood=wood+v_wood,xp=xp+v_xp,last_world_boss_at=now(),updated_at=now()
 where user_id=v_user returning level,xp into v_level,v_xp_left;
 while v_xp_left>=v_level*100 loop
  update public.commanders set xp=xp-(level*100),level=level+1,gold=gold+40,updated_at=now() where user_id=v_user returning level,xp into v_level,v_xp_left;
 end loop;
 return jsonb_build_object('damage',v_damage,'gold',v_gold,'wheat',v_wheat,'wood',v_wood,'xp',v_xp,'current_hp',v_new_hp,'max_hp',v_boss.max_hp,'cycle',v_cycle,'boss_defeated',v_new_hp=0);
end;
$$;
