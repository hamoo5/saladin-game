create or replace function private.active_leader_bonus(p_lineup jsonb,p_mode text)
returns integer language sql immutable set search_path=public,pg_temp as $$
 select (case when coalesce(p_lineup,'[]'::jsonb) ? 'saladin' then 10 else 0 end)
       +(case when coalesce(p_lineup,'[]'::jsonb) ? 'taqi' and p_mode<>'defense' then 8 else 0 end)
       +(case when coalesce(p_lineup,'[]'::jsonb) ? 'qarq' and p_mode<>'attack' then 10 else 0 end)
       +(case when coalesce(p_lineup,'[]'::jsonb) ? 'lu_lu' and p_mode<>'defense' then 6 else 0 end);
$$;
create or replace function private.set_commander_lineup(p_leaders jsonb)
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid(); c public.commanders%rowtype; n integer;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 if p_leaders is null or jsonb_typeof(p_leaders)<>'array' then raise exception 'اختر تشكيل القادة'; end if;
 n:=jsonb_array_length(p_leaders);
 if n>4 then raise exception 'التشكيل يسمح بأربعة قادة فقط'; end if;
 if exists(select 1 from jsonb_array_elements_text(p_leaders) x where x not in ('saladin','taqi','qarq','lu_lu')) then raise exception 'يوجد قائد غير معروف'; end if;
 if (select count(distinct x) from jsonb_array_elements_text(p_leaders) x)<>n then raise exception 'لا يمكن تكرار القائد'; end if;
 select * into c from public.commanders where user_id=u for update;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 if exists(select 1 from jsonb_array_elements_text(p_leaders) x where coalesce((c.leaders->>x)::integer,0)<>1) then raise exception 'لا يمكنك اختيار قائد لم تجنده'; end if;
 update public.commanders set active_leaders=p_leaders,updated_at=now() where user_id=u;
 return jsonb_build_object('active_leaders',p_leaders,'attack_bonus',private.active_leader_bonus(p_leaders,'attack'),'defense_bonus',private.active_leader_bonus(p_leaders,'defense'));
end; $$;