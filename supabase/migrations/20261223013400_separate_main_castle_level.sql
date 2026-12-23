-- Give the main castle its own level instead of overloading the wall level.
alter table public.commanders
  add column if not exists castle_level integer not null default 1 check (castle_level >= 1);
update public.commanders
  set castle_level=greatest(1,coalesce((buildings->>'wall')::integer,1))
  where castle_level=1 and coalesce((buildings->>'wall')::integer,1)>1;

create or replace function private.complete_game_action_job(p_user uuid)
returns jsonb
language plpgsql security definer
set search_path=public,private,pg_temp
as $$
declare j public.game_action_jobs%rowtype; c public.commanders%rowtype;
begin
  select * into j from public.game_action_jobs where user_id=p_user for update;
  if not found then return null; end if;
  if j.completes_at > now() then raise exception 'لم ينتهِ وقت التنفيذ بعد'; end if;
  select * into c from public.commanders where user_id=p_user for update;
  if not found then raise exception 'المملكة غير موجودة'; end if;
  if j.job_type='build' then
    if j.target='castle' then
      update public.commanders set castle_level=j.target_level,xp=xp+12,updated_at=now()
        where user_id=p_user returning * into c;
    else
      update public.commanders
        set buildings=jsonb_set(coalesce(buildings,'{}'::jsonb),array[j.target],to_jsonb(j.target_level),true),
            xp=xp+12,updated_at=now()
        where user_id=p_user returning * into c;
    end if;
  else
    update public.commanders
      set units=jsonb_set(coalesce(units,'{}'::jsonb),array[j.target],
          to_jsonb(coalesce((units->>j.target)::integer,0)+1),true),
          xp=xp+3,updated_at=now()
      where user_id=p_user returning * into c;
  end if;
  while c.xp >= c.level*100 loop
    update public.commanders set xp=xp-(level*100),level=level+1,gold=gold+40,updated_at=now()
      where user_id=p_user returning * into c;
  end loop;
  delete from public.game_action_jobs where user_id=p_user;
  return jsonb_build_object('completed',true,'job_type',j.job_type,'target',j.target,
    'target_level',j.target_level,'commander',to_jsonb(c));
end;
$$;

do $$
declare v_def text; v_old text; v_new text;
begin
  v_def:=pg_get_functiondef('private.start_game_action_job(text,text)'::regprocedure);
  v_old:='clv:=coalesce((c.buildings->>''wall'')::integer,1);';
  v_new:='clv:=coalesce(c.castle_level,1);';
  if position(v_old in v_def)=0 then raise exception 'Could not locate castle level source'; end if;
  v_def:=replace(v_def,v_old,v_new);

  v_old:='if p_target not in (''farm'',''mine'',''sawmill'',''wall'') then';
  v_new:='if p_target not in (''farm'',''mine'',''sawmill'',''wall'',''castle'') then';
  if position(v_old in v_def)=0 then raise exception 'Could not locate allowed building targets'; end if;
  v_def:=replace(v_def,v_old,v_new);

  v_old:='lv:=coalesce((c.buildings->>p_target)::integer,1);';
  v_new:='lv:=case when p_target=''castle'' then coalesce(c.castle_level,1) else coalesce((c.buildings->>p_target)::integer,1) end;';
  if position(v_old in v_def)=0 then raise exception 'Could not locate building level source'; end if;
  v_def:=replace(v_def,v_old,v_new);

  v_old:='if p_target<>''wall'' and next_level>clv then';
  v_new:='if p_target not in (''wall'',''castle'') and next_level>clv then';
  if position(v_old in v_def)=0 then raise exception 'Could not locate castle prerequisite'; end if;
  v_def:=replace(v_def,v_old,v_new);

  v_old:='secs:=case when p_target=''wall'' then 60 else 35 end + (lv-1)*25;';
  v_new:='secs:=case when p_target in (''wall'',''castle'') then 60 else 35 end + (lv-1)*25;';
  if position(v_old in v_def)=0 then raise exception 'Could not locate building duration'; end if;
  v_def:=replace(v_def,v_old,v_new);
  execute v_def;
end $$;
