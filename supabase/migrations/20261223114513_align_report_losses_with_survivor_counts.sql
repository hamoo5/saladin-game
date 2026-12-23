do $$
declare v_def text; v_before text;
begin
 v_def:=pg_get_functiondef('private.advance_my_world_marches()'::regprocedure);
 v_before:=v_def;
 v_def:=replace(v_def,'ceil((inf+arc+cav)*loss_rate)::int','(ceil(inf*loss_rate)::int+ceil(arc*loss_rate)::int+ceil(cav*loss_rate)::int)');
 v_def:=replace(v_def,'inf+arc+cav-ceil((inf+arc+cav)*loss_rate)::int','inf+arc+cav-(ceil(inf*loss_rate)::int+ceil(arc*loss_rate)::int+ceil(cav*loss_rate)::int)');
 if v_def=v_before then raise exception 'Could not align report casualties with survivor calculation'; end if;
 execute v_def;
end $$;