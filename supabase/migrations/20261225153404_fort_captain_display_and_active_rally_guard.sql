create or replace function private.get_strategic_forts()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare u uuid:=auth.uid();out_json jsonb;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة';end if;
 perform private.settle_fort_rallies();
 select jsonb_build_object('server_now',now(),
 'forts',coalesce((select jsonb_agg(jsonb_build_object(
 'id',f.id,'name',f.name,'region',f.region,'x',f.x,'y',f.y,'garrison_power',f.garrison_power,
 'owner_tribe_id',f.owner_tribe_id,'owner_tribe_name',t.name,'owner_emblem',t.emblem,
 'protection_until',f.protection_until,'battle_until',f.battle_until,'captain_name',f.captain_name,'captain_leader_id',f.captain_leader_id,
 'active_rally',(select jsonb_build_object('id',r.id,'tribe_id',r.tribe_id,'tribe_name',rt.name,'captain_name',r.captain_name,
 'ends_at',r.ends_at,'status',r.status,'member_count',(select count(*) from public.fort_rally_members rm where rm.rally_id=r.id),
 'my_joined',exists(select 1 from public.fort_rally_members rm where rm.rally_id=r.id and rm.user_id=u))
 from public.fort_rallies r join public.tribes rt on rt.id=r.tribe_id where r.fort_id=f.id and r.status in ('gathering','marching') limit 1))
 order by f.id) from public.strategic_forts f left join public.tribes t on t.id=f.owner_tribe_id),'[]'::jsonb),
 'my_tribe_id',(select tribe_id from public.tribe_members where user_id=u limit 1)) into out_json;return out_json;
end $$;
create or replace function private.create_fort_rally(p_fort_id text,p_captain_id text,p_units jsonb)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare u uuid:=auth.uid();c public.commanders%rowtype;tm public.tribe_members%rowtype;f public.strategic_forts%rowtype;r public.fort_rallies%rowtype;inf integer;ar integer;cav integer;v_power integer;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة';end if;
 select * into tm from public.tribe_members where user_id=u;if not found then raise exception 'يجب أن تكون عضواً في قبيلة لإطلاق الحشد';end if;
 select * into c from public.commanders where user_id=u for update;if coalesce((c.leaders->>p_captain_id)::int,0)<=0 then raise exception 'القائد المختار غير مملوك لك';end if;
 select * into f from public.strategic_forts where id=p_fort_id for update;if not found then raise exception 'الحصن غير موجود';end if;
 if f.owner_tribe_id=tm.tribe_id then raise exception 'قبيلتك تسيطر على هذا الحصن بالفعل';end if;
 if f.protection_until>now() then raise exception 'الحصن تحت الحماية حتى انتهاء المؤقت';end if;
 if exists(select 1 from public.fort_rallies where fort_id=p_fort_id and status in ('gathering','marching')) then raise exception 'يوجد حشد نشط لهذا الحصن';end if;
 inf:=greatest(0,coalesce((p_units->>'infantry')::int,0));ar:=greatest(0,coalesce((p_units->>'archers')::int,0));cav:=greatest(0,coalesce((p_units->>'cavalry')::int,0));
 if inf+ar+cav=0 or inf>coalesce((c.units->>'infantry')::int,0) or ar>coalesce((c.units->>'archers')::int,0) or cav>coalesce((c.units->>'cavalry')::int,0) then raise exception 'أعداد الجنود غير صالحة أو تتجاوز المتاح';end if;
 v_power:=inf*12+ar*17+cav*32;update public.commanders set units=jsonb_build_object('infantry',coalesce((units->>'infantry')::int,0)-inf,'archers',coalesce((units->>'archers')::int,0)-ar,'cavalry',coalesce((units->>'cavalry')::int,0)-cav),updated_at=now() where user_id=u;
 insert into public.fort_rallies(fort_id,tribe_id,creator_id,captain_user_id,captain_name,ends_at) values(p_fort_id,tm.tribe_id,u,u,c.commander_name,now()+interval '5 minutes') returning * into r;
 insert into public.fort_rally_members(rally_id,user_id,commander_name,leader_id,units,troop_power) values(r.id,u,c.commander_name,p_captain_id,jsonb_build_object('infantry',inf,'archers',ar,'cavalry',cav),v_power);
 return jsonb_build_object('id',r.id,'ends_at',r.ends_at,'fort_name',f.name,'troop_power',v_power);
end $$;
