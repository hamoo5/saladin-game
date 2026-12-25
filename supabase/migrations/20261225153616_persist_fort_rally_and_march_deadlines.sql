alter table public.fort_rallies add column if not exists gather_ends_at timestamptz;
update public.fort_rallies set gather_ends_at=ends_at where gather_ends_at is null;
update public.fort_rallies set ends_at=ends_at+interval '30 seconds' where status='gathering' and gather_ends_at=ends_at;
create or replace function private.settle_fort_rallies()
returns integer language plpgsql security definer set search_path=''
as $$
declare r public.fort_rallies%rowtype;f public.strategic_forts%rowtype;v_power integer;v_members integer:=0;v_won boolean;m record;v_loss numeric;v_survivors jsonb;v_units jsonb;
begin
 for r in select * from public.fort_rallies where (status='gathering' and coalesce(gather_ends_at,ends_at)<=now()) or (status='marching' and ends_at<=now()) order by ends_at for update skip locked loop
  if r.status='gathering' then update public.fort_rallies set status='marching' where id=r.id;if r.ends_at>now() then continue;end if;r.status:='marching';end if;
  select * into f from public.strategic_forts where id=r.fort_id for update;
  select coalesce(sum(troop_power),0),count(*) into v_power,v_members from public.fort_rally_members where rally_id=r.id;
  v_won:=v_power>f.garrison_power;v_loss:=case when v_won then 0.12 else 0.38 end;
  for m in select * from public.fort_rally_members where rally_id=r.id loop
   v_units:=m.units;v_survivors:=jsonb_build_object('infantry',greatest(0,coalesce((v_units->>'infantry')::int,0)-ceil(coalesce((v_units->>'infantry')::int,0)*v_loss)::int),'archers',greatest(0,coalesce((v_units->>'archers')::int,0)-ceil(coalesce((v_units->>'archers')::int,0)*v_loss)::int),'cavalry',greatest(0,coalesce((v_units->>'cavalry')::int,0)-ceil(coalesce((v_units->>'cavalry')::int,0)*v_loss)::int));
   update public.commanders set units=jsonb_build_object('infantry',coalesce((units->>'infantry')::int,0)+coalesce((v_survivors->>'infantry')::int,0),'archers',coalesce((units->>'archers')::int,0)+coalesce((v_survivors->>'archers')::int,0),'cavalry',coalesce((units->>'cavalry')::int,0)+coalesce((v_survivors->>'cavalry')::int,0)),updated_at=now() where user_id=m.user_id;
  end loop;
  if v_won then update public.strategic_forts set owner_tribe_id=r.tribe_id,garrison_power=greatest(900,round(v_power*0.55)::int),protection_until=now()+interval '30 minutes',battle_until=null,captain_user_id=r.captain_user_id,captain_name=r.captain_name,updated_at=now() where id=f.id;
  else update public.strategic_forts set garrison_power=greatest(500,round(f.garrison_power*0.88)::int),battle_until=null,updated_at=now() where id=f.id;end if;
  update public.fort_rallies set status='resolved',total_power=v_power,result=jsonb_build_object('won',v_won,'fort_id',f.id,'fort_name',f.name,'rally_power',v_power,'defense_power',f.garrison_power,'members',v_members,'loss_rate',v_loss,'resolved_at',now()) where id=r.id;
 end loop;return 1;
end $$;
create or replace function private.get_strategic_forts()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare u uuid:=auth.uid();out_json jsonb;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة';end if;perform private.settle_fort_rallies();
 select jsonb_build_object('server_now',now(),'forts',coalesce((select jsonb_agg(jsonb_build_object('id',f.id,'name',f.name,'region',f.region,'x',f.x,'y',f.y,'garrison_power',f.garrison_power,'owner_tribe_id',f.owner_tribe_id,'owner_tribe_name',t.name,'owner_emblem',t.emblem,'protection_until',f.protection_until,'battle_until',f.battle_until,'captain_name',f.captain_name,'captain_leader_id',f.captain_leader_id,'active_rally',(select jsonb_build_object('id',r.id,'tribe_id',r.tribe_id,'tribe_name',rt.name,'captain_name',r.captain_name,'ends_at',r.ends_at,'gather_ends_at',r.gather_ends_at,'status',r.status,'member_count',(select count(*) from public.fort_rally_members rm where rm.rally_id=r.id),'my_joined',exists(select 1 from public.fort_rally_members rm where rm.rally_id=r.id and rm.user_id=u)) from public.fort_rallies r join public.tribes rt on rt.id=r.tribe_id where r.fort_id=f.id and r.status in ('gathering','marching') limit 1)) order by f.id) from public.strategic_forts f left join public.tribes t on t.id=f.owner_tribe_id),'[]'::jsonb),'my_tribe_id',(select tribe_id from public.tribe_members where user_id=u limit 1)) into out_json;return out_json;
end $$;
create or replace function private.create_fort_rally(p_fort_id text,p_captain_id text,p_units jsonb)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare u uuid:=auth.uid();c public.commanders%rowtype;tm public.tribe_members%rowtype;f public.strategic_forts%rowtype;r public.fort_rallies%rowtype;inf integer;ar integer;cav integer;v_power integer;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة';end if;select * into tm from public.tribe_members where user_id=u;if not found then raise exception 'يجب أن تكون عضواً في قبيلة لإطلاق الحشد';end if;
 select * into c from public.commanders where user_id=u for update;if coalesce((c.leaders->>p_captain_id)::int,0)<=0 then raise exception 'القائد المختار غير مملوك لك';end if;
 select * into f from public.strategic_forts where id=p_fort_id for update;if not found then raise exception 'الحصن غير موجود';end if;
 if f.owner_tribe_id=tm.tribe_id then raise exception 'قبيلتك تسيطر على هذا الحصن بالفعل';end if;if f.protection_until>now() then raise exception 'الحصن تحت الحماية حتى انتهاء المؤقت';end if;
 if exists(select 1 from public.fort_rallies where fort_id=p_fort_id and status in ('gathering','marching')) then raise exception 'يوجد حشد نشط لهذا الحصن';end if;
 inf:=greatest(0,coalesce((p_units->>'infantry')::int,0));ar:=greatest(0,coalesce((p_units->>'archers')::int,0));cav:=greatest(0,coalesce((p_units->>'cavalry')::int,0));
 if inf+ar+cav=0 or inf>coalesce((c.units->>'infantry')::int,0) or ar>coalesce((c.units->>'archers')::int,0) or cav>coalesce((c.units->>'cavalry')::int,0) then raise exception 'أعداد الجنود غير صالحة أو تتجاوز المتاح';end if;
 v_power:=inf*12+ar*17+cav*32;update public.commanders set units=jsonb_build_object('infantry',coalesce((units->>'infantry')::int,0)-inf,'archers',coalesce((units->>'archers')::int,0)-ar,'cavalry',coalesce((units->>'cavalry')::int,0)-cav),updated_at=now() where user_id=u;
 insert into public.fort_rallies(fort_id,tribe_id,creator_id,captain_user_id,captain_name,gather_ends_at,ends_at) values(p_fort_id,tm.tribe_id,u,u,c.commander_name,now()+interval '5 minutes',now()+interval '5 minutes 30 seconds') returning * into r;
 insert into public.fort_rally_members(rally_id,user_id,commander_name,leader_id,units,troop_power) values(r.id,u,c.commander_name,p_captain_id,jsonb_build_object('infantry',inf,'archers',ar,'cavalry',cav),v_power);
 return jsonb_build_object('id',r.id,'ends_at',r.ends_at,'gather_ends_at',r.gather_ends_at,'fort_name',f.name,'troop_power',v_power);
end $$;
