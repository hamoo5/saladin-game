
do $$
declare d text; old text;
begin
 d:=pg_get_functiondef('private.dispatch_world_march(text,uuid,uuid,text,jsonb)'::regprocedure);
 old:=d;
 d:=replace(d,'target_label text; target_type text; now_at timestamptz:=now();','target_label text; target_type text; now_at timestamptz:=now(); v_enemy_units jsonb; v_own_total numeric; v_enemy_total numeric; v_adv numeric; v_counter numeric;');
 d:=replace(d,' dist:=sqrt(power((tx-c.world_x)::numeric,2)+power((ty-c.world_y)::numeric,2));','
 if p_target_player_id is not null then v_enemy_units:=coalesce(d.units,''{}''::jsonb);
 elsif p_type=''attack'' then v_enemy_units:=jsonb_build_object(''infantry'',greatest(1,coalesce(loc.level,1)*2),''archers'',greatest(1,coalesce(loc.level,1)*2),''cavalry'',greatest(1,coalesce(loc.level,1)*2));
 else v_enemy_units:=''{}''::jsonb; end if;
 v_own_total:=inf+arc+cav;
 v_enemy_total:=coalesce((v_enemy_units->>''infantry'')::int,0)+coalesce((v_enemy_units->>''archers'')::int,0)+coalesce((v_enemy_units->>''cavalry'')::int,0);
 if v_own_total>0 and v_enemy_total>0 then
  v_adv:=(inf*coalesce((v_enemy_units->>''cavalry'')::int,0)+cav*coalesce((v_enemy_units->>''archers'')::int,0)+arc*coalesce((v_enemy_units->>''infantry'')::int,0))/(v_own_total*v_enemy_total);
  v_counter:=(coalesce((v_enemy_units->>''infantry'')::int,0)*cav+coalesce((v_enemy_units->>''cavalry'')::int,0)*arc+coalesce((v_enemy_units->>''archers'')::int,0)*inf)/(v_own_total*v_enemy_total);
  troop:=greatest(1,round(troop*(1+greatest(-0.18,least(0.18,(v_adv-v_counter)*0.36)))::numeric)::int);
 end if;
 dist:=sqrt(power((tx-c.world_x)::numeric,2)+power((ty-c.world_y)::numeric,2));');
 if d=old or position('v_enemy_units' in d)=0 or position('v_adv-v_counter' in d)=0 then raise exception 'Could not patch march counter advantage'; end if;
 execute d;
end $$;

do $$
declare d text; old text;
begin
 d:=pg_get_functiondef('private.advance_my_world_marches()'::regprocedure);
 old:=d;
 d:=replace(d,'g integer;w integer;v_wood integer;dp integer;','g integer;w integer;v_wood integer;dp integer; v_at numeric; v_dt numeric; v_adv numeric; v_counter numeric;');
 d:=replace(d,'     enemy:=dp;','     v_at:=coalesce((m.units->>''infantry'')::int,0)+coalesce((m.units->>''archers'')::int,0)+coalesce((m.units->>''cavalry'')::int,0);
     v_dt:=coalesce((d.units->>''infantry'')::int,0)+coalesce((d.units->>''archers'')::int,0)+coalesce((d.units->>''cavalry'')::int,0);
     if v_at>0 and v_dt>0 then
      v_adv:=(coalesce((d.units->>''infantry'')::int,0)*cav+coalesce((d.units->>''cavalry'')::int,0)*arc+coalesce((d.units->>''archers'')::int,0)*inf)/(v_at*v_dt);
      v_counter:=(inf*coalesce((d.units->>''cavalry'')::int,0)+cav*coalesce((d.units->>''archers'')::int,0)+arc*coalesce((d.units->>''infantry'')::int,0))/(v_at*v_dt);
      dp:=greatest(1,round(dp*(1+greatest(-0.18,least(0.18,(v_adv-v_counter)*0.36)))::numeric)::int);
     end if;
     enemy:=dp;');
 if d=old or position('v_at' in d)=0 or position('v_adv-v_counter' in d)=0 then raise exception 'Could not patch defender counter advantage'; end if;
 execute d;
end $$;
