create or replace function private.register_commander(p_commander_name text, p_kingdom_name text)
returns public.commanders
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_user uuid := auth.uid();
  v_row public.commanders;
begin
  if v_user is null then
    raise exception 'يجب تسجيل الدخول أولاً';
  end if;

  if char_length(trim(p_commander_name)) not between 2 and 24 then
    raise exception 'اسم القائد يجب أن يكون من 2 إلى 24 حرفاً';
  end if;

  if char_length(trim(p_kingdom_name)) not between 2 and 32 then
    raise exception 'اسم المملكة يجب أن يكون من 2 إلى 32 حرفاً';
  end if;

  insert into public.commanders(user_id, commander_name, kingdom_name, gold, wheat, wood, region)
  values (v_user, trim(p_commander_name), trim(p_kingdom_name), 300, 200, 200, 'مصر')
  on conflict (user_id) do update
    set commander_name = excluded.commander_name,
        kingdom_name = excluded.kingdom_name
  returning * into v_row;

  return v_row;
end;
$function$;
