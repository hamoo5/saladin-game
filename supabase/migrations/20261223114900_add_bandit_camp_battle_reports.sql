alter table public.battle_reports drop constraint if exists battle_reports_battle_type_check;
alter table public.battle_reports add constraint battle_reports_battle_type_check
 check(battle_type=any(array['campaign','pvp','scout','gather','bandit']::text[]));

create or replace function private.record_monthly_game_activity()
returns trigger language plpgsql security definer
set search_path=public,private,pg_temp as $$
declare v_points integer:=case new.battle_type when 'pvp' then 20 when 'campaign' then 15 when 'bandit' then 12 when 'scout' then 5 when 'gather' then 3 else 0 end;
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

do $$
declare v_def text; v_before text;
begin
 v_def:=pg_get_functiondef('private.advance_my_world_marches()'::regprocedure);
 v_before:=v_def;
 v_def:=replace(v_def,
  'if won then loot:=jsonb_build_object(''gold'',60*loc.level,''wheat'',35*loc.level,''wood'',25*loc.level);loss_rate:=0.08;else loss_rate:=0.35;end if;',
  'if won then loot:=jsonb_build_object(''gold'',60*loc.level,''wheat'',35*loc.level,''wood'',25*loc.level);loss_rate:=0.08;else loss_rate:=0.35;end if; insert into public.battle_reports(attacker_id,defender_id,battle_type,attacker_name,defender_name,result,attacker_power,defender_power,loot,attacker_casualties,defender_casualties) values(u,null,''bandit'',c.commander_name,loc.name,case when won then ''victory'' else ''defeat'' end,m.troop_power,enemy,loot,jsonb_build_object(''killed'',ceil(inf*loss_rate)::int+ceil(arc*loss_rate)::int+ceil(cav*loss_rate)::int,''injured'',0,''survivors'',greatest(0,inf+arc+cav-ceil(inf*loss_rate)::int-ceil(arc*loss_rate)::int-ceil(cav*loss_rate)::int)),''{}''::jsonb);');
 if v_def=v_before or position('values(u,null,''bandit''' in v_def)=0 then raise exception 'Could not add bandit camp battle reports'; end if;
 execute v_def;
end $$;