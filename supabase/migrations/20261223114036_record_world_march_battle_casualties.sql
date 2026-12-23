do $$
declare v_def text; v_before text;
begin
 v_def:=pg_get_functiondef('private.advance_my_world_marches()'::regprocedure);
 v_before:=v_def;
 v_def:=replace(v_def,'attacker_power,defender_power,loot)','attacker_power,defender_power,loot,attacker_casualties,defender_casualties)');
 v_def:=replace(v_def,
  'enemy,jsonb_build_object(''xp'',5,''leader_id'',m.leader_id));',
  'enemy,jsonb_build_object(''xp'',5,''leader_id'',m.leader_id),jsonb_build_object(''killed'',0,''injured'',0,''survivors'',coalesce((m.units->>''infantry'')::int,0)+coalesce((m.units->>''archers'')::int,0)+coalesce((m.units->>''cavalry'')::int,0)),''{}''::jsonb);');
 v_def:=replace(v_def,
  'dp,loot);',
  'dp,loot,jsonb_build_object(''killed'',ceil((inf+arc+cav)*loss_rate)::int,''injured'',0,''survivors'',greatest(0,inf+arc+cav-ceil((inf+arc+cav)*loss_rate)::int)),jsonb_build_object(''killed'',case when won then least(1,coalesce((d.units->>''infantry'')::int,0)) else 0 end,''injured'',0,''survivors'',greatest(0,coalesce((d.units->>''infantry'')::int,0)+coalesce((d.units->>''archers'')::int,0)+coalesce((d.units->>''cavalry'')::int,0)-case when won then least(1,coalesce((d.units->>''infantry'')::int,0)) else 0 end)));');
 v_def:=replace(v_def,
  '0,loot||jsonb_build_object(''xp'',xp_gain,''leader_id'',m.leader_id));',
  '0,loot||jsonb_build_object(''xp'',xp_gain,''leader_id'',m.leader_id),jsonb_build_object(''killed'',0,''injured'',0,''survivors'',coalesce((m.units->>''infantry'')::int,0)+coalesce((m.units->>''archers'')::int,0)+coalesce((m.units->>''cavalry'')::int,0)),''{}''::jsonb);');
 if v_def=v_before or position('attacker_casualties' in v_def)=0 or position('ceil((inf+arc+cav)*loss_rate)' in v_def)=0 then
   raise exception 'Could not safely patch world march casualty reports';
 end if;
 execute v_def;
end $$;