do $$
declare v_def text; v_before text;
begin
 v_def:=pg_get_functiondef('private.perform_game_action(text,text)'::regprocedure);
 v_before:=v_def;
 v_def:=replace(v_def,
  'else ''{}''::jsonb end);',
  'else ''{}''::jsonb end, case when v_win then jsonb_build_object(''killed'',0,''injured'',0,''survivors'',coalesce((v_row.units->>''infantry'')::int,0)+coalesce((v_row.units->>''archers'')::int,0)+coalesce((v_row.units->>''cavalry'')::int,0)) else jsonb_build_object(''killed'',1,''injured'',0,''survivors'',greatest(0,coalesce((v_row.units->>''infantry'')::int,0)+coalesce((v_row.units->>''archers'')::int,0)+coalesce((v_row.units->>''cavalry'')::int,0)-1)) end, ''{}''::jsonb);');
 if v_def=v_before then raise exception 'Could not add campaign casualty values'; end if;
 execute v_def;
end $$;