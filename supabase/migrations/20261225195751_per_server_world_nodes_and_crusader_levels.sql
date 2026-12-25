alter table public.world_locations add column if not exists server_id text not null default 'cairo';
alter table public.world_locations drop constraint if exists world_locations_server_id_check;
alter table public.world_locations add constraint world_locations_server_id_check check(server_id in ('jerusalem','damascus','cairo'));
alter table public.world_locations drop constraint if exists world_locations_level_check;
alter table public.world_locations add constraint world_locations_level_check check(
 (location_type='bandit' and level between 1 and 30) or (location_type<>'bandit' and level between 1 and 10)
);
create index if not exists world_locations_server_type_level_idx on public.world_locations(server_id,location_type,level);

insert into public.world_locations(code,name,location_type,x,y,level,resource_type,enemy_power,gather_seconds,available_at,server_id)
select s.server_id||'-'||w.code,w.name,w.location_type,w.x,w.y,w.level,w.resource_type,w.enemy_power,w.gather_seconds,now(),s.server_id
from public.world_locations w cross join (values('damascus'),('jerusalem')) s(server_id)
where w.server_id='cairo'
on conflict do nothing;

insert into public.world_locations(code,name,location_type,x,y,level,resource_type,enemy_power,gather_seconds,available_at,server_id)
select s.server_id||'-'||t.resource_type||'-level-'||g.level,
 case t.resource_type when 'gold' then 'منجم الذهب' when 'wheat' then 'حقول القمح' when 'wood' then 'غابة الأخشاب' when 'iron' then 'منجم الحديد' end||' · المستوى '||g.level,
 t.resource_type,
 (80+mod(abs(hashtextextended(s.server_id||'-'||t.resource_type||'-x-'||g.level,71)),1480))::int,
 (60+mod(abs(hashtextextended(s.server_id||'-'||t.resource_type||'-y-'||g.level,97)),880))::int,
 g.level,t.resource_type,0,greatest(30,least(900,75+g.level*12)),now(),s.server_id
from (values('cairo'),('damascus'),('jerusalem')) s(server_id)
cross join (values('gold'),('wheat'),('wood'),('iron')) t(resource_type)
cross join generate_series(1,10) g(level)
where not exists(select 1 from public.world_locations old where old.server_id=s.server_id and old.resource_type=t.resource_type and old.level=g.level);

insert into public.world_locations(code,name,location_type,x,y,level,resource_type,enemy_power,gather_seconds,available_at,server_id)
select s.server_id||'-crusader-level-'||g.level,
 'كتيبة صليبية · المستوى '||g.level,'bandit',
 (90+mod(abs(hashtextextended(s.server_id||'-crusader-x-'||g.level,111)),1460))::int,
 (60+mod(abs(hashtextextended(s.server_id||'-crusader-y-'||g.level,137)),880))::int,
 g.level,null,ceil(450*power(1.18::numeric,g.level-4))::int,75,now(),s.server_id
from (values('cairo'),('damascus'),('jerusalem')) s(server_id)
cross join generate_series(1,30) g(level)
where not exists(select 1 from public.world_locations old where old.server_id=s.server_id and old.location_type='bandit' and old.level=g.level);

create or replace function private.ensure_same_server_march()
returns trigger language plpgsql security definer set search_path=public,pg_temp as $$
declare owner_server text;target_server text;
begin
 select server_id into owner_server from public.commanders where user_id=new.owner_id;
 if new.target_player_id is not null then
  select server_id into target_server from public.commanders where user_id=new.target_player_id and castle_founded;
  if target_server is null or target_server<>owner_server then raise exception 'لا يمكن إرسال جيش إلى قلعة في سيرفر آخر';end if;
 end if;
 if new.target_location_id is not null then
  select server_id into target_server from public.world_locations where id=new.target_location_id;
  if target_server is null or target_server<>owner_server then raise exception 'هذا المورد أو المعسكر ليس في سيرفرك';end if;
 end if;
 return new;
end $$;

create or replace function public.attack_crusader_patrol(p_location_id uuid,p_leader_id text,p_units jsonb)
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid();v_server text;v_location_server text;result jsonb;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة';end if;
 select server_id into v_server from public.commanders where user_id=u;
 select server_id into v_location_server from public.world_locations where id=p_location_id;
 if v_server is null or v_location_server is distinct from v_server then raise exception 'الدورية ليست في سيرفرك';end if;
 result:=private.attack_crusader_patrol(p_location_id,p_leader_id,p_units);
 return result;
end $$;
revoke all on function public.attack_crusader_patrol(uuid,text,jsonb) from public,anon;
grant execute on function public.attack_crusader_patrol(uuid,text,jsonb) to authenticated;

create or replace function public.dispatch_world_march(p_type text,p_target_id uuid default null,p_target_player_id uuid default null,p_leader_id text default null,p_units jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid();v_server text;target_server text;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة';end if;
 select server_id into v_server from public.commanders where user_id=u;
 if p_target_id is not null then
  select server_id into target_server from public.world_locations where id=p_target_id;
  if target_server is null or target_server<>v_server then raise exception 'الهدف ليس في سيرفرك';end if;
 end if;
 if p_target_player_id is not null then
  select server_id into target_server from public.commanders where user_id=p_target_player_id and castle_founded;
  if target_server is null or target_server<>v_server then raise exception 'القلعة المستهدفة ليست في سيرفرك';end if;
 end if;
 return private.dispatch_world_march(p_type,p_target_id,p_target_player_id,p_leader_id,p_units);
end $$;
revoke all on function public.dispatch_world_march(text,uuid,uuid,text,jsonb) from public,anon;
grant execute on function public.dispatch_world_march(text,uuid,uuid,text,jsonb) to authenticated;

create or replace function private.get_world_map()
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid();v_server text;result jsonb;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة';end if;
 select server_id into v_server from public.commanders where user_id=u;
 if v_server is null then raise exception 'أنشئ مملكتك أولاً';end if;
 perform private.advance_my_world_marches();
 select jsonb_build_object('server_now',now(),'server_id',v_server,
  'players',coalesce((select jsonb_agg(jsonb_build_object(
   'user_id',c.user_id,'commander_name',c.commander_name,'kingdom_name',c.kingdom_name,'level',c.level,'castle_level',c.castle_level,'stage',c.stage,
   'army_power',round((coalesce((c.units->>'infantry')::int,0)*12+coalesce((c.units->>'archers')::int,0)*17+coalesce((c.units->>'cavalry')::int,0)*32+coalesce((c.units->>'siege')::int,0)*45+floor(coalesce((c.buildings->>'wall')::int,1)*35*0.25))
    *(1+coalesce(t.bonus_percent,0)/100.0)*(1+(private.active_leader_bonus(c.active_leaders,'power')+private.hero_progress_bonus(c.user_id,c.active_leaders,'power'))/100.0)
    *(1+coalesce((private.get_commander_modifiers(c.user_id,coalesce(c.frontline_heroes,'[]'::jsonb)||coalesce(c.backline_heroes,'[]'::jsonb),null)->>'army_power_pct')::numeric,0)/100.0))::int,
   'tribe_name',t.name,'tribe_emblem',t.emblem,'shield_until',c.peace_shield_until,'x',c.world_x,'y',c.world_y,'castle_founded',c.castle_founded,'server_id',c.server_id
  ) order by c.level desc,c.xp desc) from public.commanders c left join public.tribe_members tm on tm.user_id=c.user_id left join public.tribes t on t.id=tm.tribe_id
   where c.server_id=v_server and c.castle_founded),'[]'::jsonb),
  'locations',coalesce((select jsonb_agg(jsonb_build_object('id',l.id,'code',l.code,'name',l.name,'type',l.location_type,'resource_type',l.resource_type,
   'level',l.level,'enemy_power',l.enemy_power,'x',l.x,'y',l.y,'gather_seconds',l.gather_seconds,'available_at',l.available_at,'occupied_until',l.occupied_until,'occupied',l.occupied_until>now()) order by l.code)
   from public.world_locations l where l.server_id=v_server),'[]'::jsonb),
  'marches',coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'type',m.march_type,'target_name',m.target_name,'leader_id',m.leader_id,'units',m.units,
   'troop_power',m.troop_power,'origin_x',m.origin_x,'origin_y',m.origin_y,'target_x',m.target_x,'target_y',m.target_y,'status',m.status,
   'depart_at',m.depart_at,'arrives_at',m.arrives_at,'gather_until',m.gather_until,'returns_at',m.returns_at,'result',m.result)
   order by m.created_at desc) from public.world_marches m where m.owner_id=u and m.status<>'completed'),'[]'::jsonb)) into result;
 return result;
end $$;
