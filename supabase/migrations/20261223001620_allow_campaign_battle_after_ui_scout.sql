do $migration$
declare
  v_definition text;
  v_guard text := 'if not v_row.scouted then raise exception ''استطلع العدو أولاً''; end if;';
begin
  v_definition := pg_get_functiondef('private.perform_game_action(text,text)'::regprocedure);
  if position(v_guard in v_definition) = 0 then
    raise exception 'Expected scout guard was not found; migration stopped safely.';
  end if;
  v_definition := replace(
    v_definition,
    v_guard,
    '-- Scout is enforced by the game interface; avoid blocking battle on stale client/server state.'
  );
  execute v_definition;
end
$migration$;