alter table public.commanders add column if not exists wounded jsonb not null default '{"infantry":0,"archers":0,"cavalry":0}'::jsonb;
update public.commanders set buildings=jsonb_set(coalesce(buildings,'{}'::jsonb),'{hospital}',to_jsonb(greatest(1,coalesce((buildings->>'hospital')::int,1))),true),wounded=coalesce(wounded,'{"infantry":0,"archers":0,"cavalry":0}'::jsonb);
alter table public.commanders alter column buildings set default '{"farm":1,"mine":1,"wall":1,"sawmill":1,"hospital":1}'::jsonb;

create table if not exists private.hospital_treatments(owner_id uuid primary key references public.commanders(user_id) on delete cascade,units jsonb not null,completes_at timestamptz not null,duration_seconds integer not null,help_used boolean not null default false,created_at timestamptz not null default now());
alter table private.hospital_treatments enable row level security;
revoke all on private.hospital_treatments from public,anon,authenticated;

create or replace function private.classify_report_losses(p_user uuid,p_units jsonb,p_report jsonb)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare
 v_total integer:=greatest(0,coalesce((p_report->>'killed')::int,0)); v_survivors integer:=greatest(0,coalesce((p_report->>'survivors')::int,0));
 v_capacity integer:=0; v_used integer:=0; v_room integer:=0; v_injured integer:=0;
 v_counts integer[]; v_losses integer[]; v_injuries integer[]; v_dead integer[];
 v_names text[]:=array['infantry','archers','cavalry']; v_sum integer; v_left integer; v_i integer; v_n integer; v_loss integer;
 v_wounded jsonb; v_units jsonb:='{}'::jsonb;
begin
 if p_user is null or v_total=0 then return jsonb_build_object('killed',v_total,'injured',0,'survivors',v_survivors,'units','{}'::jsonb); end if;
 v_counts:=array[greatest(0,coalesce((p_units->>'infantry')::int,0)),greatest(0,coalesce((p_units->>'archers')::int,0)),greatest(0,coalesce((p_units->>'cavalry')::int,0))];
 v_sum:=v_counts[1]+v_counts[2]+v_counts[3];
 if v_sum=0 then return jsonb_build_object('killed',v_total,'injured',0,'survivors',v_survivors,'units','{}'::jsonb); end if;
 v_total:=least(v_total,v_sum); v_losses:=array[0,0,0]; v_left:=v_total;
 for v_i in 1..3 loop
  if v_i=3 then v_loss:=least(v_counts[v_i],v_left); else v_loss:=least(v_counts[v_i],round(v_total*v_counts[v_i]::numeric/v_sum)::int,v_left); end if;
  v_losses[v_i]:=v_loss; v_left:=v_left-v_loss;
 end loop;
 if v_left>0 then for v_i in 1..3 loop v_n:=least(v_counts[v_i]-v_losses[v_i],v_left); v_losses[v_i]:=v_losses[v_i]+v_n; v_left:=v_left-v_n; exit when v_left=0; end loop; end if;
 select coalesce((buildings->>'hospital')::int,0)*100,coalesce((wounded->>'infantry')::int,0)+coalesce((wounded->>'archers')::int,0)+coalesce((wounded->>'cavalry')::int,0),coalesce(wounded,'{"infantry":0,"archers":0,"cavalry":0}'::jsonb)
 into v_capacity,v_used,v_wounded from public.commanders where user_id=p_user for update;
 v_room:=greatest(0,v_capacity-v_used); v_injured:=least(v_total,v_room); v_injuries:=array[0,0,0]; v_dead:=array[0,0,0]; v_left:=v_injured;
 for v_i in 1..3 loop v_n:=least(v_losses[v_i],v_left); v_injuries[v_i]:=v_n; v_dead[v_i]:=v_losses[v_i]-v_n; v_left:=v_left-v_n; end loop;
 for v_i in 1..3 loop
  v_wounded:=jsonb_set(v_wounded,array[v_names[v_i]],to_jsonb(coalesce((v_wounded->>v_names[v_i])::int,0)+v_injuries[v_i]),true);
  v_units:=jsonb_set(v_units,array[v_names[v_i]],jsonb_build_object('killed',v_dead[v_i],'injured',v_injuries[v_i],'survivors',greatest(0,v_counts[v_i]-v_losses[v_i])),true);
 end loop;
 update public.commanders set wounded=v_wounded,updated_at=now() where user_id=p_user;
 return jsonb_build_object('killed',v_total-v_injured,'injured',v_injured,'survivors',greatest(0,v_survivors),'units',v_units);
end $$;

create or replace function private.enrich_battle_report_losses()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_attack_units jsonb; v_defense_units jsonb; v_att jsonb; v_def jsonb;
begin
 if new.battle_type not in ('pvp','bandit','campaign') then return new; end if;
 select units into v_attack_units from public.world_marches where owner_id=new.attacker_id and march_type='attack' and target_name=new.defender_name and status='marching' order by created_at desc limit 1;
 if v_attack_units is null then select units into v_attack_units from public.commanders where user_id=new.attacker_id; end if;
 v_att:=private.classify_report_losses(new.attacker_id,coalesce(v_attack_units,'{}'::jsonb),coalesce(new.attacker_casualties,'{}'::jsonb));
 new.attacker_casualties:=v_att;
 if new.defender_id is not null and new.defender_id<>new.attacker_id then
  select units into v_defense_units from public.commanders where user_id=new.defender_id;
  v_def:=private.classify_report_losses(new.defender_id,coalesce(v_defense_units,'{}'::jsonb),coalesce(new.defender_casualties,'{}'::jsonb));
  new.defender_casualties:=v_def;
 end if;
 return new;
end $$;
drop trigger if exists battle_report_hospital_losses on public.battle_reports;
create trigger battle_report_hospital_losses before insert on public.battle_reports for each row execute function private.enrich_battle_report_losses();

create or replace function private.complete_hospital_treatment(p_user uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare t private.hospital_treatments%rowtype;
begin
 select * into t from private.hospital_treatments where owner_id=p_user for update;
 if not found or t.completes_at>now() then return null; end if;
 update public.commanders set
  units=jsonb_build_object('infantry',coalesce((units->>'infantry')::int,0)+coalesce((t.units->>'infantry')::int,0),'archers',coalesce((units->>'archers')::int,0)+coalesce((t.units->>'archers')::int,0),'cavalry',coalesce((units->>'cavalry')::int,0)+coalesce((t.units->>'cavalry')::int,0)),
  wounded=jsonb_build_object('infantry',greatest(0,coalesce((wounded->>'infantry')::int,0)-coalesce((t.units->>'infantry')::int,0)),'archers',greatest(0,coalesce((wounded->>'archers')::int,0)-coalesce((t.units->>'archers')::int,0)),'cavalry',greatest(0,coalesce((wounded->>'cavalry')::int,0)-coalesce((t.units->>'cavalry')::int,0))),updated_at=now()
 where user_id=p_user;
 delete from private.hospital_treatments where owner_id=p_user;
 return jsonb_build_object('healed',t.units);
end $$;

create or replace function private.get_hospital_state()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare u uuid:=auth.uid(); c public.commanders%rowtype; t private.hospital_treatments%rowtype;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 perform private.complete_hospital_treatment(u);
 select * into c from public.commanders where user_id=u;
 select * into t from private.hospital_treatments where owner_id=u;
 return jsonb_build_object('level',coalesce((c.buildings->>'hospital')::int,1),'capacity',coalesce((c.buildings->>'hospital')::int,1)*100,'wounded',coalesce(c.wounded,'{"infantry":0,"archers":0,"cavalry":0}'::jsonb),
 'treatment',case when t.owner_id is null then null else jsonb_build_object('units',t.units,'completes_at',t.completes_at,'duration_seconds',t.duration_seconds,'help_used',t.help_used) end);
end $$;

create or replace function private.start_hospital_treatment()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare u uuid:=auth.uid(); c public.commanders%rowtype; w jsonb; n integer; dur integer;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 perform private.complete_hospital_treatment(u);
 select * into c from public.commanders where user_id=u for update;
 if exists(select 1 from private.hospital_treatments where owner_id=u) then raise exception 'هناك دفعة علاج قيد التنفيذ بالفعل'; end if;
 w:=coalesce(c.wounded,'{"infantry":0,"archers":0,"cavalry":0}'::jsonb);
 n:=coalesce((w->>'infantry')::int,0)+coalesce((w->>'archers')::int,0)+coalesce((w->>'cavalry')::int,0);
 if n=0 then raise exception 'لا يوجد مصابون يحتاجون إلى العلاج'; end if;
 if c.gold<n*2 or c.wheat<n then raise exception 'الموارد غير كافية للعلاج: تحتاج إلى ذهب وقمح'; end if;
 dur:=greatest(30,n*15);
 update public.commanders set gold=gold-n*2,wheat=wheat-n,updated_at=now() where user_id=u;
 insert into private.hospital_treatments(owner_id,units,completes_at,duration_seconds) values(u,w,now()+make_interval(secs=>dur),dur);
 return jsonb_build_object('units',w,'duration_seconds',dur,'completes_at',now()+make_interval(secs=>dur));
end $$;

create or replace function private.accelerate_hospital_treatment(p_seconds integer)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare u uuid:=auth.uid(); t private.hospital_treatments%rowtype; c public.commanders%rowtype; v_seconds integer; v_cost integer;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into t from private.hospital_treatments where owner_id=u for update;
 if not found then raise exception 'لا توجد دفعة علاج نشطة'; end if;
 v_seconds:=least(greatest(coalesce(p_seconds,0),0),greatest(0,ceil(extract(epoch from (t.completes_at-now())))::int));
 if v_seconds=0 then perform private.complete_hospital_treatment(u); return private.get_hospital_state(); end if;
 v_cost:=greatest(1,ceil(v_seconds/60.0)::int);
 select * into c from public.commanders where user_id=u for update;
 if c.gems<v_cost then raise exception 'الجواهر غير كافية لتسريع العلاج'; end if;
 update public.commanders set gems=gems-v_cost where user_id=u;
 update private.hospital_treatments set completes_at=greatest(now(),completes_at-make_interval(secs=>v_seconds)) where owner_id=u;
 perform private.complete_hospital_treatment(u);
 return private.get_hospital_state();
end $$;

create or replace function private.request_hospital_help()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare u uuid:=auth.uid(); t private.hospital_treatments%rowtype; v_new timestamptz; v_now timestamptz:=now();
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 if not exists(select 1 from public.tribe_members where user_id=u) then raise exception 'انضم إلى قبيلة أولاً لطلب المساعدة'; end if;
 select * into t from private.hospital_treatments where owner_id=u for update;
 if not found then raise exception 'لا توجد دفعة علاج نشطة'; end if;
 if t.help_used then raise exception 'تم استخدام مساعدة القبيلة لهذه الدفعة بالفعل'; end if;
 v_new:=greatest(v_now,t.completes_at-greatest(interval '60 seconds',(t.completes_at-v_now)*0.20));
 update private.hospital_treatments set completes_at=v_new,help_used=true where owner_id=u;
 perform private.complete_hospital_treatment(u);
 return private.get_hospital_state();
end $$;

create or replace function public.get_hospital_state() returns jsonb language sql security invoker set search_path='' as $$ select private.get_hospital_state(); $$;
create or replace function public.start_hospital_treatment() returns jsonb language sql security invoker set search_path='' as $$ select private.start_hospital_treatment(); $$;
create or replace function public.accelerate_hospital_treatment(p_seconds integer) returns jsonb language sql security invoker set search_path='' as $$ select private.accelerate_hospital_treatment(p_seconds); $$;
create or replace function public.request_hospital_help() returns jsonb language sql security invoker set search_path='' as $$ select private.request_hospital_help(); $$;

revoke all on function private.classify_report_losses(uuid,jsonb,jsonb),private.enrich_battle_report_losses(),private.complete_hospital_treatment(uuid),private.get_hospital_state(),private.start_hospital_treatment(),private.accelerate_hospital_treatment(integer),private.request_hospital_help() from public,anon,authenticated;
grant execute on function private.get_hospital_state(),private.start_hospital_treatment(),private.accelerate_hospital_treatment(integer),private.request_hospital_help() to authenticated;
grant execute on function public.get_hospital_state(),public.start_hospital_treatment(),public.accelerate_hospital_treatment(integer),public.request_hospital_help() to authenticated;

do $$
declare d text;
begin
 d:=pg_get_functiondef('private.perform_game_action(text,text)'::regprocedure);
 d:=replace(d,'v_key not in (''farm'',''mine'',''sawmill'',''wall'')','v_key not in (''farm'',''mine'',''sawmill'',''wall'',''hospital'')');
 d:=replace(d,'v_cost_gold:=case v_key when ''farm'' then 35 when ''mine'' then 55 when ''sawmill'' then 30 else 65 end;','v_cost_gold:=case v_key when ''farm'' then 35 when ''mine'' then 55 when ''sawmill'' then 30 when ''hospital'' then 90 else 65 end;');
 d:=replace(d,'v_cost_wood:=case v_key when ''farm'' then 12 when ''mine'' then 18 when ''sawmill'' then 0 else 45 end;','v_cost_wood:=case v_key when ''farm'' then 12 when ''mine'' then 18 when ''sawmill'' then 0 when ''hospital'' then 35 else 45 end;');
 d:=replace(d,'v_cost_wheat:=case v_key when ''sawmill'' then 15 else 0 end;','v_cost_wheat:=case v_key when ''sawmill'' then 15 when ''hospital'' then 25 else 0 end;');
 if position('''hospital''' in d)=0 then raise exception 'Could not add hospital building to game action'; end if;
 execute d;
end $$;
