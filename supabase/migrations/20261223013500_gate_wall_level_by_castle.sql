-- All ordinary structures, including defensive walls, stay at or below castle level.
do $$
declare v_def text; v_old text; v_new text;
begin
  v_def:=pg_get_functiondef('private.start_game_action_job(text,text)'::regprocedure);
  v_old:='if p_target not in (''wall'',''castle'') and next_level>clv then';
  v_new:='if p_target<>''castle'' and next_level>clv then';
  if position(v_old in v_def)=0 then raise exception 'Could not locate building-level gate'; end if;
  execute replace(v_def,v_old,v_new);
end $$;
