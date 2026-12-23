create or replace function private.hero_progress_bonus(p_user_id uuid,p_lineup jsonb,p_mode text)
returns integer language sql stable security definer
set search_path=public,private,pg_temp as $$
 select coalesce(sum(
   greatest(0,coalesce(h.hero_level,1)-1)/5
   +greatest(0,coalesce(h.star_level,1)-1)*2
   +greatest(0,coalesce((h.skill_levels->>'1')::int,1)-1)
   +greatest(0,coalesce((h.skill_levels->>'2')::int,1)-1)
   +greatest(0,coalesce((h.skill_levels->>'3')::int,1)-1)
 ),0)::int
 from public.player_hero_progress h
 where h.user_id=p_user_id and coalesce(p_lineup,'[]'::jsonb) ? h.hero_id;
$$;

do $$
declare v_def text; v_before text;
begin
 v_def:=pg_get_functiondef('private.dispatch_world_march(text,uuid,uuid,text,jsonb)'::regprocedure);
 v_before:=v_def;
 v_def:=replace(v_def,
  'bonus:=private.active_leader_bonus(c.active_leaders,''attack'')+case',
  'bonus:=private.active_leader_bonus(c.active_leaders,''attack'')+private.hero_progress_bonus(u,c.active_leaders,''attack'')+case');
 if v_def=v_before then raise exception 'Could not attach hero skill levels to march attack'; end if;
 execute v_def;
end $$;

do $$
declare v_def text; v_before text;
begin
 v_def:=pg_get_functiondef('private.advance_my_world_marches()'::regprocedure);
 v_before:=v_def;
 v_def:=replace(v_def,
  'private.active_leader_bonus(case when jsonb_array_length(coalesce(d.defense_heroes,''[]''::jsonb))>0 then d.defense_heroes else d.active_leaders end,''defense'')',
  '(private.active_leader_bonus(case when jsonb_array_length(coalesce(d.defense_heroes,''[]''::jsonb))>0 then d.defense_heroes else d.active_leaders end,''defense'')+private.hero_progress_bonus(d.user_id,case when jsonb_array_length(coalesce(d.defense_heroes,''[]''::jsonb))>0 then d.defense_heroes else d.active_leaders end,''defense''))');
 v_def:=replace(v_def,
  'case m.leader_id when ''lu_lu'' then 1.20 when ''qarq'' then 1.15 else 1 end',
  'case m.leader_id when ''lu_lu'' then 1.20 when ''qarq'' then 1.15 when ''muin_al_din'' then 1.15 else 1 end');
 if v_def=v_before then raise exception 'Could not attach hero skills to defense or gathering'; end if;
 execute v_def;
end $$;

do $$
declare v_def text; v_before text;
begin
 v_def:=pg_get_functiondef('private.get_world_map()'::regprocedure);
 v_before:=v_def;
 v_def:=replace(v_def,
  'private.active_leader_bonus(c.active_leaders,''power'')',
  '(private.active_leader_bonus(c.active_leaders,''power'')+private.hero_progress_bonus(c.user_id,c.active_leaders,''power''))');
 if v_def=v_before then raise exception 'Could not attach hero progression to world power'; end if;
 execute v_def;
end $$;

do $$
declare v_def text; v_before text;
begin
 v_def:=pg_get_functiondef('private.perform_game_action(text,text)'::regprocedure);
 v_before:=v_def;
 v_def:=replace(v_def,
  'private.active_leader_bonus(v_row.active_leaders,''attack'')',
  '(private.active_leader_bonus(v_row.active_leaders,''attack'')+private.hero_progress_bonus(v_user,v_row.active_leaders,''attack''))');
 if v_def=v_before then raise exception 'Could not attach hero progression to campaign battles'; end if;
 execute v_def;
end $$;

revoke all on function private.hero_progress_bonus(uuid,jsonb,text) from public,anon,authenticated;