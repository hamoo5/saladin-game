-- Living world regions and tribes. All mutations are authenticated server-side RPCs.
alter table public.commanders
  alter column gold set default 300,
  alter column wheat set default 200,
  alter column wood set default 200;
alter table public.commanders add column if not exists region text not null default 'مصر'
  check (region in ('مصر','الشام','الجزيرة'));

create table if not exists public.tribes (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(trim(name)) between 3 and 28),
  region text not null check (region in ('مصر','الشام','الجزيرة')),
  leader_id uuid not null references public.commanders(user_id) on delete cascade,
  treasury_gold bigint not null default 0 check (treasury_gold >= 0),
  treasury_wheat bigint not null default 0 check (treasury_wheat >= 0),
  treasury_wood bigint not null default 0 check (treasury_wood >= 0),
  created_at timestamptz not null default now()
);
create unique index if not exists tribes_name_region_unique on public.tribes(lower(name),region);
create table if not exists public.tribe_members (
  tribe_id uuid not null references public.tribes(id) on delete cascade,
  user_id uuid not null references public.commanders(user_id) on delete cascade,
  role text not null default 'member' check (role in ('leader','member')),
  joined_at timestamptz not null default now(),
  primary key(tribe_id,user_id),
  unique(user_id)
);
alter table public.tribes enable row level security;
alter table public.tribe_members enable row level security;
revoke all on public.tribes,public.tribe_members from anon,authenticated;

create or replace function private.register_commander(p_commander_name text,p_kingdom_name text)
returns public.commanders language plpgsql security definer set search_path=public,pg_temp as $$
declare v_user uuid:=auth.uid(); v_row public.commanders;
begin
 if v_user is null then raise exception 'يجب تسجيل الدخول أولاً'; end if;
 if char_length(trim(p_commander_name)) not between 2 and 24 then raise exception 'اسم القائد يجب أن يكون من 2 إلى 24 حرفاً'; end if;
 if char_length(trim(p_kingdom_name)) not between 2 and 32 then raise exception 'اسم المملكة يجب أن يكون من 2 إلى 32 حرفاً'; end if;
 insert into public.commanders(user_id,commander_name,kingdom_name,gold,wheat,wood,region)
 values(v_user,trim(p_commander_name),trim(p_kingdom_name),300,200,200,'مصر')
 returning * into v_row;
 return v_row;
end; $$;

create or replace function private.choose_region(p_region text)
returns public.commanders language plpgsql security definer set search_path=public,pg_temp as $$
declare v_row public.commanders;
begin
 if auth.uid() is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 if p_region not in ('مصر','الشام','الجزيرة') then raise exception 'إقليم غير معروف'; end if;
 update public.commanders set region=p_region,updated_at=now()
 where user_id=auth.uid() returning * into v_row;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 return v_row;
end; $$;

create or replace function private.create_tribe(p_name text)
returns uuid language plpgsql security definer set search_path=public,pg_temp as $$
declare v_user uuid:=auth.uid(); v_region text; v_id uuid;
begin
 if v_user is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select region into v_region from public.commanders where user_id=v_user;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 if char_length(trim(p_name)) not between 3 and 28 then raise exception 'اسم القبيلة من 3 إلى 28 حرفاً'; end if;
 if exists(select 1 from public.tribe_members where user_id=v_user) then raise exception 'أنت عضو في قبيلة بالفعل'; end if;
 insert into public.tribes(name,region,leader_id) values(trim(p_name),v_region,v_user) returning id into v_id;
 insert into public.tribe_members(tribe_id,user_id,role) values(v_id,v_user,'leader');
 return v_id;
end; $$;

create or replace function private.join_tribe(p_tribe_id uuid)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare v_region text; v_tribe_region text;
begin
 if auth.uid() is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select region into v_region from public.commanders where user_id=auth.uid();
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 if exists(select 1 from public.tribe_members where user_id=auth.uid()) then raise exception 'أنت عضو في قبيلة بالفعل'; end if;
 select region into v_tribe_region from public.tribes where id=p_tribe_id;
 if not found then raise exception 'القبيلة غير موجودة'; end if;
 if v_region<>v_tribe_region then raise exception 'اختر قبيلة من إقليمك الحالي'; end if;
 insert into public.tribe_members(tribe_id,user_id) values(p_tribe_id,auth.uid());
end; $$;

create or replace function private.get_tribes()
returns table(id uuid,name text,region text,members bigint,treasury_gold bigint,treasury_wheat bigint,treasury_wood bigint,my_tribe boolean)
language sql stable security definer set search_path=public,pg_temp as $$
 select t.id,t.name,t.region,count(tm.user_id),t.treasury_gold,t.treasury_wheat,t.treasury_wood,
 bool_or(tm.user_id=auth.uid())
 from public.tribes t left join public.tribe_members tm on tm.tribe_id=t.id
 where t.region=(select c.region from public.commanders c where c.user_id=auth.uid())
 group by t.id order by count(tm.user_id) desc,t.created_at asc limit 30;
$$;

create or replace function private.contribute_tribe(p_gold integer default 0,p_wheat integer default 0,p_wood integer default 0)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare v_member public.tribe_members; v_player public.commanders;
begin
 if auth.uid() is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 if p_gold<0 or p_wheat<0 or p_wood<0 or (p_gold+p_wheat+p_wood)=0 or p_gold>5000 or p_wheat>5000 or p_wood>5000 then
  raise exception 'حدد تبرعاً موجباً لا يتجاوز 5000 من كل مورد';
 end if;
 select * into v_member from public.tribe_members where user_id=auth.uid();
 if not found then raise exception 'انضم إلى قبيلة أولاً'; end if;
 select * into v_player from public.commanders where user_id=auth.uid() for update;
 if v_player.gold<p_gold or v_player.wheat<p_wheat or v_player.wood<p_wood then raise exception 'مواردك غير كافية'; end if;
 update public.commanders set gold=gold-p_gold,wheat=wheat-p_wheat,wood=wood-p_wood,updated_at=now() where user_id=auth.uid();
 update public.tribes set treasury_gold=treasury_gold+p_gold,treasury_wheat=treasury_wheat+p_wheat,treasury_wood=treasury_wood+p_wood where id=v_member.tribe_id;
 return jsonb_build_object('gold',p_gold,'wheat',p_wheat,'wood',p_wood);
end; $$;

create or replace function public.choose_region(p_region text)
returns public.commanders language sql security invoker set search_path=public,pg_temp as $$ select (private.choose_region(p_region)).* $$;
create or replace function public.create_tribe(p_name text)
returns uuid language sql security invoker set search_path=public,pg_temp as $$ select private.create_tribe(p_name) $$;
create or replace function public.join_tribe(p_tribe_id uuid)
returns void language sql security invoker set search_path=public,pg_temp as $$ select private.join_tribe(p_tribe_id) $$;
create or replace function public.get_tribes()
returns table(id uuid,name text,region text,members bigint,treasury_gold bigint,treasury_wheat bigint,treasury_wood bigint,my_tribe boolean)
language sql security invoker set search_path=public,pg_temp as $$ select * from private.get_tribes() $$;
create or replace function public.contribute_tribe(p_gold integer default 0,p_wheat integer default 0,p_wood integer default 0)
returns jsonb language sql security invoker set search_path=public,pg_temp as $$ select private.contribute_tribe(p_gold,p_wheat,p_wood) $$;

revoke all on function private.choose_region(text),private.create_tribe(text),private.join_tribe(uuid),private.get_tribes(),private.contribute_tribe(integer,integer,integer) from public,anon;
grant execute on function private.choose_region(text),private.create_tribe(text),private.join_tribe(uuid),private.get_tribes(),private.contribute_tribe(integer,integer,integer) to authenticated;
revoke all on function public.choose_region(text),public.create_tribe(text),public.join_tribe(uuid),public.get_tribes(),public.contribute_tribe(integer,integer,integer) from public,anon;
grant execute on function public.choose_region(text),public.create_tribe(text),public.join_tribe(uuid),public.get_tribes(),public.contribute_tribe(integer,integer,integer) to authenticated;
