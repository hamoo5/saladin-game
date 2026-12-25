create or replace function private.get_my_commander()
returns public.commanders language plpgsql security definer set search_path='public','pg_temp'
as $function$
declare v_user uuid:=auth.uid();v_row public.commanders;v_seconds integer;v_bonus numeric;
begin
 if v_user is null then raise exception 'جلسة اللاعب غير صالحة';end if;
 perform private.complete_hospital_treatment(v_user);
 select * into v_row from public.commanders where user_id=v_user for update;
 if not found then return null;end if;
 v_seconds:=greatest(0,least(3600,floor(extract(epoch from (now()-v_row.last_tick)))::integer));
 if v_seconds>0 then
  v_bonus:=1+coalesce(v_row.campaign_capacity_bonus,0)::numeric/100;
  update public.commanders set gold=gold+round((buildings->>'mine')::integer*v_seconds*v_bonus),
   wheat=wheat+round((buildings->>'farm')::integer*2*v_seconds*v_bonus),
   wood=wood+round((buildings->>'sawmill')::integer*v_seconds*v_bonus),
   last_tick=now(),updated_at=now() where user_id=v_user returning * into v_row;
 end if;
 return v_row;
end;
$function$;