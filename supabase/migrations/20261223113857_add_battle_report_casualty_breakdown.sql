alter table public.battle_reports
 add column if not exists attacker_casualties jsonb not null default '{}'::jsonb,
 add column if not exists defender_casualties jsonb not null default '{}'::jsonb;

do $$
declare v_def text; v_original text;
begin
 v_def:=pg_get_functiondef('private.perform_game_action(text,text)'::regprocedure);
 v_original:=v_def;
 v_def:=replace(v_def,'defender_power,loot)','defender_power,loot,attacker_casualties,defender_casualties)');
 v_def:=replace(v_def,
   'end else ''{}''::jsonb end);',
   'end else ''{}''::jsonb end, case when v_win then jsonb_build_object(''killed'',0,''injured'',0,''survivors'',coalesce((v_row.units->>''infantry'')::int,0)+coalesce((v_row.units->>''archers'')::int,0)+coalesce((v_row.units->>''cavalry'')::int,0)) else jsonb_build_object(''killed'',1,''injured'',0,''survivors'',greatest(0,coalesce((v_row.units->>''infantry'')::int,0)+coalesce((v_row.units->>''archers'')::int,0)+coalesce((v_row.units->>''cavalry'')::int,0)-1) end, ''{}''::jsonb);');
 if v_def=v_original or position('attacker_casualties' in v_def)=0 then
   raise exception 'Could not safely patch campaign report function';
 end if;
 execute v_def;
end $$;