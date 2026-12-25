alter table public.battle_reports drop constraint if exists battle_reports_battle_type_check;
alter table public.battle_reports add constraint battle_reports_battle_type_check check (battle_type = any (array['campaign'::text,'pvp'::text,'scout'::text,'gather'::text,'bandit'::text,'crusader_patrol'::text]));

-- Academy research, companion-beast battle modifiers, and quick Crusader patrol battles.
-- All authoritative modifiers and patrol outcomes are computed inside PostgreSQL.

create table if not exists private.player_academy_research(
 user_id uuid not null references auth.users(id) on delete cascade,
 research_id text not null check(research_id in ('construction','training','tactics','beast_lore','logistics')),
 level smallint not null default 0 check(level between 0 and 10),
 updated_at timestamptz not null default now(),
 primary key(user_id,research_id)
);
create index if not exists player_academy_research_user_idx on private.player_academy_research(user_id);
alter table private.player_academy_research enable row level security;
revoke all on private.player_academy_research from anon,authenticated;
drop policy if exists player_academy_research_rpc_only on private.player_academy_research;
create policy player_academy_research_rpc_only on private.player_academy_research for all to anon,authenticated using(false) with check(false);

create or replace function private.get_commander_modifiers(p_user uuid,p_heroes jsonb default '[]'::jsonb,p_leader text default null)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare a int:=0;t int:=0;ta int:=0;bl int:=0;l int:=0;ba numeric:=0;br numeric:=0;bh numeric:=0;ap numeric:=0;
begin
 select coalesce(max(level) filter(where research_id='construction'),0),coalesce(max(level) filter(where research_id='training'),0),coalesce(max(level) filter(where research_id='tactics'),0),coalesce(max(level) filter(where research_id='beast_lore'),0),coalesce(max(level) filter(where research_id='logistics'),0)
 into a,t,ta,bl,l from private.player_academy_research where user_id=p_user;
 select least(25,coalesce(sum(least(12,greatest(0,b.beast_level-1)*0.12+b.quality_level*0.55+b.skill_level*0.4+bc.base_attack*0.008)),0)),
 least(20,coalesce(sum(least(10,bc.base_reduction+b.quality_level*0.35+b.skill_level*0.25)),0)),
 least(20,coalesce(sum(least(10,b.beast_level*0.05+b.quality_level*0.5+b.skill_level*0.25)),0))
 into ba,br,bh from private.player_beast_progress b join private.beast_catalog bc on bc.beast_id=b.beast_id
 where b.user_id=p_user and ((p_leader is not null and b.assigned_hero=p_leader) or (p_leader is null and coalesce(p_heroes,'[]'::jsonb) ? b.assigned_hero));
 ap:=least(35,ta*1.5+bl*1.25+ba+bh*0.25);
 return jsonb_build_object('build_speed_pct',least(30,a*2+l*0.75),'training_speed_pct',least(30,t*2+l*0.75),'academy_army_pct',least(25,ta*1.5+bl*1.25),'beast_attack_pct',ba,'beast_reduction_pct',br,'beast_health_pct',bh,'army_power_pct',ap,
 'research_levels',jsonb_build_object('construction',a,'training',t,'tactics',ta,'beast_lore',bl,'logistics',l));
end $$;

create or replace function private.get_academy_research()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare u uuid:=auth.uid();c public.commanders%rowtype;v jsonb;m jsonb;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة';end if;
 select * into c from public.commanders where user_id=u;
 if not found then raise exception 'أنشئ مملكتك أولاً';end if;
 m:=private.get_commander_modifiers(u,'[]'::jsonb,null);
 select jsonb_agg(jsonb_build_object('id',x.id,'name',x.name,'description',x.description,'level',coalesce(r.level,0),'max_level',10,
 'next_gold',ceil(100*power(1.42,coalesce(r.level,0)))::int,'next_wood',ceil(65*power(1.38,coalesce(r.level,0)))::int,'next_iron',ceil(12*power(1.35,coalesce(r.level,0)))::int,
 'locked',coalesce((c.buildings->>'academy')::int,1)<greatest(1,ceil((coalesce(r.level,0)+1)/2.0))) order by x.sort_order)
 into v from (values
 ('construction','هندسة البناء','تقلل مدة تطوير المباني بنسبة 2% لكل مستوى.',1),
 ('training','فن التدريب','تقلل مدة تدريب الجنود بنسبة 2% لكل مستوى.',2),
 ('tactics','التكتيكات العسكرية','ترفع قوة الجيش في الحملة والعالم بنسبة 1.5% لكل مستوى.',3),
 ('beast_lore','علم الحيوانات','يعزز أثر الحيوانات الخارقة في المعارك بنسبة 1.25% لكل مستوى.',4),
 ('logistics','الإمداد والتموين','يعزز سرعة البناء والتدريب بنسبة 0.75% لكل مستوى.',5)
 ) x(id,name,description,sort_order) left join private.player_academy_research r on r.user_id=u and r.research_id=x.id;
 return jsonb_build_object('academy_level',coalesce((c.buildings->>'academy')::int,1),'research',coalesce(v,'[]'::jsonb),'modifiers',m);
end $$;

create or replace function private.upgrade_academy_research(p_research_id text)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare u uuid:=auth.uid();c public.commanders%rowtype;lv int;g int;w int;i int;academy int;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة';end if;
 if p_research_id not in ('construction','training','tactics','beast_lore','logistics') then raise exception 'بحث غير معروف';end if;
 select * into c from public.commanders where user_id=u for update;if not found then raise exception 'أنشئ مملكتك أولاً';end if;
 insert into private.player_academy_research(user_id,research_id) values(u,p_research_id) on conflict do nothing;
 select level into lv from private.player_academy_research where user_id=u and research_id=p_research_id for update;
 academy:=coalesce((c.buildings->>'academy')::int,1);
 if lv>=10 then raise exception 'وصل البحث إلى المستوى الأقصى';end if;
 if academy<greatest(1,ceil((lv+1)/2.0)) then raise exception 'طوّر الأكاديمية إلى المستوى % أولاً',greatest(1,ceil((lv+1)/2.0));end if;
 g:=ceil(100*power(1.42,lv));w:=ceil(65*power(1.38,lv));i:=ceil(12*power(1.35,lv));
 if c.gold<g or c.wood<w or c.iron<i then raise exception 'الموارد غير كافية: تحتاج % ذهب و% خشب و% حديد',g,w,i;end if;
 update public.commanders set gold=gold-g,wood=wood-w,iron=iron-i,updated_at=now() where user_id=u;
 update private.player_academy_research set level=level+1,updated_at=now() where user_id=u and research_id=p_research_id;
 return private.get_academy_research();
end $$;

create or replace function private.apply_academy_job_speed()
returns trigger language plpgsql security definer set search_path=''
as $$ declare m jsonb;pct numeric;secs int;begin
 m:=private.get_commander_modifiers(new.user_id,'[]'::jsonb,null);
 pct:=case when new.job_type='build' then coalesce((m->>'build_speed_pct')::numeric,0) else coalesce((m->>'training_speed_pct')::numeric,0) end;
 secs:=greatest(5,ceil(new.duration_seconds*(1-least(30,pct)/100.0))::int);
 new.duration_seconds:=secs;new.completes_at:=new.started_at+make_interval(secs=>secs);return new;
end $$;
drop trigger if exists game_action_job_academy_speed on public.game_action_jobs;
create trigger game_action_job_academy_speed before insert on public.game_action_jobs for each row execute function private.apply_academy_job_speed();

create or replace function private.apply_campaign_army_modifiers()
returns trigger language plpgsql security definer set search_path=''
as $$ declare m jsonb;pct numeric;begin
 m:=private.get_commander_modifiers(new.user_id,coalesce(new.frontline_heroes,'[]'::jsonb)||coalesce(new.backline_heroes,'[]'::jsonb),null);
 pct:=coalesce((m->>'army_power_pct')::numeric,0);
 new.army_power:=greatest(1,round(new.army_power*(1+least(35,pct)/100.0))::int);
 new.skill_defense_bonus:=least(0.20,coalesce(new.skill_defense_bonus,0)+coalesce((m->>'beast_reduction_pct')::numeric,0)/100.0);
 return new;
end $$;
drop trigger if exists campaign_session_academy_beast_power on private.campaign_battle_sessions;
create trigger campaign_session_academy_beast_power before insert on private.campaign_battle_sessions for each row execute function private.apply_campaign_army_modifiers();

create or replace function private.apply_world_march_army_modifiers()
returns trigger language plpgsql security definer set search_path=''
as $$ declare m jsonb;pct numeric;begin
 m:=private.get_commander_modifiers(new.owner_id,'[]'::jsonb,new.leader_id);
 pct:=coalesce((m->>'army_power_pct')::numeric,0);new.troop_power:=greatest(1,round(new.troop_power*(1+least(35,pct)/100.0))::int);return new;
end $$;
drop trigger if exists world_march_academy_beast_power on public.world_marches;
create trigger world_march_academy_beast_power before insert on public.world_marches for each row execute function private.apply_world_march_army_modifiers();

create or replace function private.attack_crusader_patrol(p_location_id uuid,p_leader_id text,p_units jsonb)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare u uuid:=auth.uid();c public.commanders%rowtype;l public.world_locations%rowtype;inf int;arc int;cav int;total int;power int;enemy int;won boolean;loss numeric;
 wi int;wa int;wc int;ki int;ka int;kc int;si int;sa int;sc int;cap int;room int;loot jsonb:='{}'::jsonb;xp_gain int;mods jsonb;bonus int;today text;q text;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة';end if;
 select * into c from public.commanders where user_id=u for update;if not found then raise exception 'أنشئ مملكتك أولاً';end if;
 select * into l from public.world_locations where id=p_location_id for update;
 if not found or l.location_type not in ('bandit','crusader_patrol') then raise exception 'هذه ليست دورية صليبية متاحة';end if;
 if l.available_at>now() or l.occupied_until>now() then raise exception 'الدورية تتعافى أو تقاتل حالياً';end if;
 if coalesce((c.leaders->>p_leader_id)::int,0)<=0 then raise exception 'اختر قائداً تمتلكه';end if;
 inf:=greatest(0,coalesce((p_units->>'infantry')::int,0));arc:=greatest(0,coalesce((p_units->>'archers')::int,0));cav:=greatest(0,coalesce((p_units->>'cavalry')::int,0));total:=inf+arc+cav;
 if total=0 or inf>coalesce((c.units->>'infantry')::int,0) or arc>coalesce((c.units->>'archers')::int,0) or cav>coalesce((c.units->>'cavalry')::int,0) then raise exception 'تشكيلة الجنود غير صالحة';end if;
 if total>(case p_leader_id when 'saladin' then 500 when 'taqi' then 650 when 'qarq' then 550 when 'lu_lu' then 600 when 'asad_al_din' then 700 when 'saif_al_din' then 650 when 'imad_al_din' then 600 when 'muin_al_din' then 550 when 'izz_al_din_isa' then 620 else 300 end) then raise exception 'تجاوزت سعة هذا القائد';end if;
 mods:=private.get_commander_modifiers(u,'[]'::jsonb,p_leader_id);
 bonus:=private.active_leader_bonus(c.active_leaders,'attack')+private.hero_progress_bonus(u,coalesce(c.active_leaders,'[]'::jsonb),'attack')+
 case when coalesce(c.active_leaders,'[]'::jsonb) ? p_leader_id then 0 else private.hero_progress_bonus(u,jsonb_build_array(p_leader_id),'attack') end+
 case p_leader_id when 'saladin' then 10 when 'taqi' then 12 when 'qarq' then 5 when 'lu_lu' then 8 when 'asad_al_din' then 15 when 'saif_al_din' then 12 when 'imad_al_din' then 10 when 'muin_al_din' then 7 when 'izz_al_din_isa' then 12 else 0 end;
 power:=round((inf*12+arc*17+cav*32)*(1+bonus/100.0)*(1+coalesce((mods->>'army_power_pct')::numeric,0)/100.0))::int;
 enemy:=greatest(1,l.enemy_power);won:=power>=enemy;
 loss:=case when won then 0.08 else 0.22 end;
 loss:=greatest(0.02,loss*(1-least(20,coalesce((mods->>'beast_reduction_pct')::numeric,0))/100.0));
 wi:=ceil(inf*loss)::int;wa:=ceil(arc*loss)::int;wc:=ceil(cav*loss)::int;
 cap:=coalesce((c.buildings->>'hospital')::int,1)*100;
 room:=greatest(0,cap-coalesce((c.wounded->>'infantry')::int,0)-coalesce((c.wounded->>'archers')::int,0)-coalesce((c.wounded->>'cavalry')::int,0));
 ki:=greatest(0,wi-room);room:=greatest(0,room-wi);ka:=greatest(0,wa-room);room:=greatest(0,room-wa);kc:=greatest(0,wc-room);
 wi:=wi-ki;wa:=wa-ka;wc:=wc-kc;si:=inf-wi-ki;sa:=arc-wa-ka;sc:=cav-wc-kc;
 xp_gain:=case when won then 55*l.level else 18*l.level end;
 if won then loot:=jsonb_build_object('gold',60*l.level,'wheat',35*l.level,'wood',25*l.level);end if;
 update public.commanders set units=jsonb_build_object('infantry',coalesce((units->>'infantry')::int,0)-inf+si,'archers',coalesce((units->>'archers')::int,0)-arc+sa,'cavalry',coalesce((units->>'cavalry')::int,0)-cav+sc),
 wounded=jsonb_build_object('infantry',coalesce((wounded->>'infantry')::int,0)+wi,'archers',coalesce((wounded->>'archers')::int,0)+wa,'cavalry',coalesce((wounded->>'cavalry')::int,0)+wc),
 gold=gold+coalesce((loot->>'gold')::int,0),wheat=wheat+coalesce((loot->>'wheat')::int,0),wood=wood+coalesce((loot->>'wood')::int,0),xp=xp+xp_gain,updated_at=now() where user_id=u;
 insert into public.battle_reports(attacker_id,defender_id,battle_type,attacker_name,defender_name,result,attacker_power,defender_power,loot,attacker_casualties,defender_casualties)
 values(u,null,'crusader_patrol',c.commander_name,l.name,case when won then 'victory' else 'defeat' end,power,enemy,loot,
 jsonb_build_object('killed',ki+ka+kc,'injured',wi+wa+wc,'survivors',si+sa+sc,'infantry',jsonb_build_object('killed',ki,'injured',wi,'survivors',si),'archers',jsonb_build_object('killed',ka,'injured',wa,'survivors',sa),'cavalry',jsonb_build_object('killed',kc,'injured',wc,'survivors',sc)),'{}'::jsonb);
 update public.world_locations set available_at=now()+interval '10 minutes',occupied_by=null,occupied_until=null where id=l.id;
 today:=to_char(now() at time zone 'utc','YYYY-MM-DD');q:=to_char(now() at time zone 'utc','YYYY')||'-Q'||extract(quarter from now() at time zone 'utc')::int;
 insert into public.game_mission_progress(user_id,period_type,period_key) values(u,'daily',today),(u,'season',q) on conflict do nothing;
 update public.game_mission_progress set progress=jsonb_set(progress,'{battles}',to_jsonb(coalesce((progress->>'battles')::int,0)+1),true),updated_at=now()
 where user_id=u and ((period_type='daily' and period_key=today) or (period_type='season' and period_key=q));
 if won then update public.game_mission_progress set progress=jsonb_set(progress,'{wins}',to_jsonb(coalesce((progress->>'wins')::int,0)+1),true),updated_at=now() where user_id=u and period_type='season' and period_key=q;end if;
 return jsonb_build_object('won',won,'patrol_name',l.name,'level',l.level,'army_power',power,'enemy_power',enemy,'loot',loot,'xp',xp_gain,'wounded',jsonb_build_object('infantry',wi,'archers',wa,'cavalry',wc),'killed',ki+ka+kc,'survivors',jsonb_build_object('infantry',si,'archers',sa,'cavalry',sc),'hospital_capacity',cap,'modifiers',mods);
end $$;

-- Apply the same academy/beast power to the map's displayed army power.
do $$
declare d text;old_expr text;new_expr text;
begin
 old_expr:='*(1+(private.active_leader_bonus(c.active_leaders,''power'')+private.hero_progress_bonus(c.user_id,c.active_leaders,''power''))/100.0))::int,';
 new_expr:='*(1+(private.active_leader_bonus(c.active_leaders,''power'')+private.hero_progress_bonus(c.user_id,c.active_leaders,''power''))/100.0)*(1+coalesce((private.get_commander_modifiers(c.user_id,coalesce(c.frontline_heroes,''[]''::jsonb)||coalesce(c.backline_heroes,''[]''::jsonb),null)->>''army_power_pct'')::numeric,0)/100.0))::int,';
 d:=pg_get_functiondef('private.get_world_map()'::regprocedure);
 if position(old_expr in d)>0 then execute replace(d,old_expr,new_expr);end if;
end $$;

revoke all on function private.get_commander_modifiers(uuid,jsonb,text) from public,anon,authenticated;
revoke all on function private.get_academy_research() from public,anon,authenticated;
revoke all on function private.upgrade_academy_research(text) from public,anon,authenticated;
revoke all on function private.attack_crusader_patrol(uuid,text,jsonb) from public,anon,authenticated;
revoke all on function private.apply_academy_job_speed() from public,anon,authenticated;
revoke all on function private.apply_campaign_army_modifiers() from public,anon,authenticated;
revoke all on function private.apply_world_march_army_modifiers() from public,anon,authenticated;
grant execute on function private.get_commander_modifiers(uuid,jsonb,text) to postgres;
grant execute on function private.get_academy_research() to authenticated,postgres;
grant execute on function private.upgrade_academy_research(text) to authenticated,postgres;
grant execute on function private.attack_crusader_patrol(uuid,text,jsonb) to authenticated,postgres;
grant execute on function private.apply_academy_job_speed() to postgres;
grant execute on function private.apply_campaign_army_modifiers() to postgres;
grant execute on function private.apply_world_march_army_modifiers() to postgres;

create or replace function public.get_academy_research() returns jsonb language sql security invoker set search_path='' as $$ select private.get_academy_research(); $$;
create or replace function public.upgrade_academy_research(p_research_id text) returns jsonb language sql security invoker set search_path='' as $$ select private.upgrade_academy_research(p_research_id); $$;
create or replace function public.attack_crusader_patrol(p_location_id uuid,p_leader_id text,p_units jsonb) returns jsonb language sql security invoker set search_path='' as $$ select private.attack_crusader_patrol(p_location_id,p_leader_id,p_units); $$;
revoke all on function public.get_academy_research() from public,anon;
revoke all on function public.upgrade_academy_research(text) from public,anon;
revoke all on function public.attack_crusader_patrol(uuid,text,jsonb) from public,anon;
grant execute on function public.get_academy_research() to authenticated;
grant execute on function public.upgrade_academy_research(text) to authenticated;
grant execute on function public.attack_crusader_patrol(uuid,text,jsonb) to authenticated;

update public.world_locations set name='دورية صليبية · المستوى '||level where location_type='bandit';
