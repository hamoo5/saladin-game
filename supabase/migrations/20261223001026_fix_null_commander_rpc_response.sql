create or replace function public.get_my_commander()
returns public.commanders
language plpgsql
security invoker
set search_path=public,pg_temp
as $$
declare
  v_row public.commanders;
begin
  v_row := private.get_my_commander();
  if v_row.user_id is null then
    return null;
  end if;
  return v_row;
end;
$$;
