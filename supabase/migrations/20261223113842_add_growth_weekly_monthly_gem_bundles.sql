alter table public.topup_requests add column if not exists granted_gems integer not null default 0;
alter table public.topup_requests drop constraint if exists topup_requests_package_key_check;
alter table public.topup_requests add constraint topup_requests_package_key_check
 check(package_key=any(array['knight','commander','sultan','growth','weekly','monthly']::text[]));

create or replace function private.submit_topup_request(p_package_key text,p_payment_method text,p_payment_reference text,p_player_name text)
returns uuid language plpgsql security definer set search_path=public,pg_temp as $$
declare v_id uuid; v_actual_name text;
begin
 if auth.uid() is null then raise exception 'سجّل الدخول أولاً'; end if;
 if p_package_key not in ('knight','commander','sultan','growth','weekly','monthly') then raise exception 'الباقة غير صالحة'; end if;
 if p_payment_method not in ('instapay','email') then raise exception 'وسيلة الدفع غير صالحة'; end if;
 if char_length(trim(p_payment_reference)) not between 4 and 120 then raise exception 'رقم العملية أو مرجع التحويل غير صالح'; end if;
 if char_length(trim(p_player_name)) not between 2 and 40 then raise exception 'اكتب اسم حسابك كما يظهر في اللعبة'; end if;
 select commander_name into v_actual_name from public.commanders where user_id=auth.uid();
 if v_actual_name is null or lower(trim(v_actual_name))<>lower(trim(p_player_name)) then raise exception 'اسم الحساب لا يطابق اسم القائد المسجل في اللعبة'; end if;
 insert into public.topup_requests(user_id,package_key,payment_method,payment_reference,player_name_snapshot)
 values(auth.uid(),p_package_key,p_payment_method,trim(p_payment_reference),trim(p_player_name)) returning id into v_id;
 return v_id;
end $$;

create or replace function private.admin_review_topup(p_request_id uuid,p_approve boolean,p_note text default null)
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare r public.topup_requests; v_gold integer; v_gems integer:=0;
begin
 if not exists(select 1 from private.game_admins a where a.user_id=auth.uid()) then raise exception 'غير مصرح للأدمن'; end if;
 select * into r from public.topup_requests where id=p_request_id for update;
 if not found then raise exception 'طلب الشحن غير موجود'; end if;
 if r.status<>'pending' then raise exception 'تمت مراجعة هذا الطلب مسبقاً'; end if;
 if not p_approve then
  update public.topup_requests set status='rejected',admin_note=left(coalesce(p_note,''),300),reviewed_at=now() where id=p_request_id;
  return jsonb_build_object('status','rejected');
 end if;
 if r.package_key='knight' then v_gold:=1000;
 elsif r.package_key='commander' then v_gold:=3000;
 elsif r.package_key='sultan' then v_gold:=8000;
 elsif r.package_key='growth' then v_gold:=1800;v_gems:=30;
 elsif r.package_key='weekly' then v_gold:=4500;v_gems:=100;
 elsif r.package_key='monthly' then v_gold:=12000;v_gems:=300;
 else raise exception 'باقة غير معروفة'; end if;
 update public.commanders set gold=gold+v_gold,gems=gems+v_gems,updated_at=now() where user_id=r.user_id;
 if not found then raise exception 'مملكة اللاعب غير موجودة'; end if;
 update public.topup_requests set status='approved',granted_gold=v_gold,granted_wheat=0,granted_wood=0,granted_gems=v_gems,
  admin_note=left(coalesce(p_note,''),300),reviewed_at=now() where id=p_request_id;
 return jsonb_build_object('status','approved','gold',v_gold,'gems',v_gems);
end $$;