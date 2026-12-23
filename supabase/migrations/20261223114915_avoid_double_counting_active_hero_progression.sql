do $$
declare v_def text; v_before text;
begin
 v_def:=pg_get_functiondef('private.dispatch_world_march(text,uuid,uuid,text,jsonb)'::regprocedure);
 v_before:=v_def;
 v_def:=replace(v_def,
  'private.hero_progress_bonus(u,c.active_leaders,''attack'')+private.hero_progress_bonus(u,jsonb_build_array(p_leader_id),''attack'')+case',
  'private.hero_progress_bonus(u,c.active_leaders,''attack'')+case when coalesce(c.active_leaders,''[]''::jsonb) ? p_leader_id then 0 else private.hero_progress_bonus(u,jsonb_build_array(p_leader_id),''attack'') end+case');
 if v_def=v_before then raise exception 'Could not avoid double-counting active hero progression'; end if;
 execute v_def;
end $$;