create or replace function private.begin_campaign_battle(p_stage_no integer,p_units jsonb,p_front jsonb default '[]'::jsonb,p_back jsonb default '[]'::jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); c public.commanders%rowtype; d private.campaign_stage_definitions%rowtype; p private.campaign_player_progress%rowtype; ids jsonb; hp integer:=0; up integer; ap integer;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 if jsonb_typeof(coalesce(p_units,'{}'::jsonb))<>'object' or jsonb_typeof(coalesce(p_front,'[]'::jsonb))<>'array' or jsonb_typeof(coalesce(p_back,'[]'::jsonb))<>'array' then raise exception 'التشكيلة غير صالحة'; end if;
 if jsonb_array_length(coalesce(p_front,'[]'::jsonb))>2 or jsonb_array_length(coalesce(p_back,'[]'::jsonb))>2 then raise exception 'كل صف يستوعب بطلين فقط'; end if;
 ids:=coalesce(p_front,'[]'::jsonb)||coalesce(p_back,'[]'::jsonb);
 if (select count(*) from jsonb_array_elements_text(ids))<>(select count(distinct value) from jsonb_array_elements_text(ids)) then raise exception 'لا يمكن تكرار البطل'; end if;
 select * into c from public.commanders where user_id=u for update; if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 if exists(select 1 from private.campaign_battle_sessions where user_id=u) then raise exception 'هناك معركة حملة قيد التنفيذ بالفعل'; end if;
 insert into private.campaign_player_progress(user_id) values(u) on conflict do nothing;
 select * into p from private.campaign_player_progress where user_id=u for update;
 select * into d from private.campaign_stage_definitions where stage_no=p_stage_no;
 if not found then raise exception 'المرحلة غير موجودة'; end if;
 if p_stage_no>p.unlocked_stage then raise exception 'أكمل المرحلة السابقة أولاً'; end if;
 if exists(select 1 from jsonb_array_elements_text(ids) x where coalesce((c.leaders->>x.value)::int,0)<=0) then raise exception 'اختر أبطالاً تم تجنيدهم فقط'; end if;
 if coalesce((p_units->>'infantry')::int,0)<0 or coalesce((p_units->>'archers')::int,0)<0 or coalesce((p_units->>'cavalry')::int,0)<0 then raise exception 'أعداد الجنود غير صالحة'; end if;
 if coalesce((p_units->>'infantry')::int,0)>coalesce((c.units->>'infantry')::int,0) or coalesce((p_units->>'archers')::int,0)>coalesce((c.units->>'archers')::int,0) or coalesce((p_units->>'cavalry')::int,0)>coalesce((c.units->>'cavalry')::int,0) then raise exception 'عدد الجنود أكبر من جيشك المتاح'; end if;
 if coalesce((p_units->>'infantry')::int,0)+coalesce((p_units->>'archers')::int,0)+coalesce((p_units->>'cavalry')::int,0)=0 then raise exception 'اختر جنوداً أولاً'; end if;
 select coalesce(sum(round((100+h.hero_level*18+h.star_level*75+(select coalesce(sum(value::int),0)*22 from jsonb_each_text(h.skill_levels)))*(1+h.star_level*0.08))::int),0) into hp from public.player_hero_progress h where h.user_id=u and h.hero_id in (select value from jsonb_array_elements_text(ids));
 up:=coalesce((p_units->>'infantry')::int,0)*12+coalesce((p_units->>'archers')::int,0)*17+coalesce((p_units->>'cavalry')::int,0)*32;
 ap:=up+round(hp*0.55)::int+jsonb_array_length(coalesce(p_front,'[]'::jsonb))*90+jsonb_array_length(coalesce(p_back,'[]'::jsonb))*65;
 insert into private.campaign_battle_sessions(user_id,stage_no,selected_units,frontline_heroes,backline_heroes,army_power) values(u,p_stage_no,p_units,coalesce(p_front,'[]'::jsonb),coalesce(p_back,'[]'::jsonb),ap);
 return jsonb_build_object('stage_no',p_stage_no,'army_power',ap,'required_power',d.required_power,'enemy_name',d.enemy_name,'enemy_units',d.enemy_units);
end $$;