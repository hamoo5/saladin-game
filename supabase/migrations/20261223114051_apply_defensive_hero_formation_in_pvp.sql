do $$
declare v_def text; v_before text;
begin
 v_def:=pg_get_functiondef('private.advance_my_world_marches()'::regprocedure);
 v_before:=v_def;
 v_def:=replace(v_def,
  'private.active_leader_bonus(d.active_leaders,''defense'')',
  'private.active_leader_bonus(case when jsonb_array_length(coalesce(d.defense_heroes,''[]''::jsonb))>0 then d.defense_heroes else d.active_leaders end,''defense'')');
 if v_def=v_before then raise exception 'Could not connect defensive hero formation to PvP defense'; end if;
 execute v_def;
end $$;