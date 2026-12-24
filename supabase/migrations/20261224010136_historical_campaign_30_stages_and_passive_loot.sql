alter table public.commanders add column if not exists hero_xp_books integer not null default 0, add column if not exists forge_materials jsonb not null default '{"iron":0,"leather":0,"wood":0}'::jsonb;
create table if not exists private.campaign_stage_definitions(stage_no integer primary key check(stage_no between 1 and 30),chapter_no integer not null,stage_in_chapter integer not null,title text not null,description text not null,enemy_name text not null,required_power integer not null,enemy_units jsonb not null);
alter table private.campaign_stage_definitions enable row level security;
revoke all on private.campaign_stage_definitions from public,anon,authenticated;
insert into private.campaign_stage_definitions
select n,((n-1)/10)+1,((n-1)%10)+1,
(case ((n-1)/10)+1 when 1 then (array['حماية طريق الإمداد','تأمين معبر النهر','صد غارة الحدود','استعادة برج المراقبة','توحيد رايات الحلفاء','كسر حصار القرية','تطهير التلال','حماية مخازن القمح','إسقاط حصن العدو','راية الجبهة الموحدة']) when 2 then (array['مرافقة قافلة المؤن','تطهير طريق القوافل','إنقاذ حامية القافلة','السيطرة على مفترق الطرق','صد فرسان الغارة','تأمين الجسر القديم','تحرير مخازن الإمداد','مواجهة أمير القطاع','فتح طريق التجارة','معركة القافلة الكبرى']) else (array['اقتحام حصن الوادي','تحرير برج الشمال','كسر بوابة الحصن','السيطرة على التلال الحصينة','إسقاط قلعة الممر','إنقاذ الأسرى','مواجهة قائد الحصون','اقتحام الأسوار الكبرى','تحرير المدينة القديمة','راية النصر والتحرير']) end)[((n-1)%10)+1],
'معركة تدريبية آمنة ضمن الحملة التاريخية. اختر تشكيلتك وحقق النصر بأقل وقت وأعلى كفاءة.',
(case ((n-1)/10)+1 when 1 then 'حامية الحدود' when 2 then 'قطاع طرق القوافل' else 'حامية الحصون' end)||' · '||((n-1)%10+1)::text,
round(620*power(1.155,n-1))::int,
jsonb_build_object('infantry',greatest(5,round(8*power(1.13,n-1))::int),'archers',greatest(4,round(6*power(1.13,n-1))::int),'cavalry',greatest(3,round(4*power(1.13,n-1))::int))
from generate_series(1,30) n on conflict(stage_no) do update set chapter_no=excluded.chapter_no,stage_in_chapter=excluded.stage_in_chapter,title=excluded.title,description=excluded.description,enemy_name=excluded.enemy_name,required_power=excluded.required_power,enemy_units=excluded.enemy_units;
create table if not exists private.campaign_player_progress(user_id uuid primary key references public.commanders(user_id) on delete cascade,unlocked_stage integer not null default 1 check(unlocked_stage between 1 and 30),best_stars jsonb not null default '{}'::jsonb,loot_bank jsonb not null default '{"gold":0,"wheat":0,"wood":0,"books":0}'::jsonb,last_loot_at timestamptz not null default now(),total_victories integer not null default 0,updated_at timestamptz not null default now());
create table if not exists private.campaign_battle_sessions(user_id uuid primary key references public.commanders(user_id) on delete cascade,stage_no integer not null references private.campaign_stage_definitions(stage_no),selected_units jsonb not null,frontline_heroes jsonb not null default '[]'::jsonb,backline_heroes jsonb not null default '[]'::jsonb,army_power integer not null,started_at timestamptz not null default now());
create table if not exists private.campaign_stage_results(id bigint generated always as identity primary key,user_id uuid not null references public.commanders(user_id) on delete cascade,stage_no integer not null references private.campaign_stage_definitions(stage_no),result text not null check(result in ('victory','defeat')),stars integer not null default 0,army_power integer not null,elapsed_seconds integer not null,estimated_losses integer not null default 0,rewards jsonb not null default '{}'::jsonb,created_at timestamptz not null default now());
alter table private.campaign_player_progress enable row level security; alter table private.campaign_battle_sessions enable row level security; alter table private.campaign_stage_results enable row level security;
revoke all on private.campaign_player_progress,private.campaign_battle_sessions,private.campaign_stage_results from public,anon,authenticated;
grant usage on schema private to authenticated;
CREATE OR REPLACE FUNCTION private.get_campaign_state()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare u uuid:=auth.uid(); c public.commanders%rowtype; p private.campaign_player_progress%rowtype; secs numeric; bank jsonb; stages jsonb;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into c from public.commanders where user_id=u; if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 insert into private.campaign_player_progress(user_id) values(u) on conflict do nothing;
 select * into p from private.campaign_player_progress where user_id=u for update;
 secs:=greatest(0,least(259200,extract(epoch from now()-p.last_loot_at)));
 bank:=jsonb_build_object('gold',coalesce((p.loot_bank->>'gold')::numeric,0)+secs/60*(8+p.unlocked_stage*2),'wheat',coalesce((p.loot_bank->>'wheat')::numeric,0)+secs/60*(10+p.unlocked_stage*3),'wood',coalesce((p.loot_bank->>'wood')::numeric,0)+secs/60*(6+p.unlocked_stage*2),'books',coalesce((p.loot_bank->>'books')::numeric,0)+secs/60*(0.05+p.unlocked_stage*0.01));
 update private.campaign_player_progress set loot_bank=bank,last_loot_at=now(),updated_at=now() where user_id=u;
 select jsonb_agg(jsonb_build_object('stage_no',d.stage_no,'chapter_no',d.chapter_no,'stage_in_chapter',d.stage_in_chapter,'title',d.title,'description',d.description,'enemy_name',d.enemy_name,'required_power',d.required_power,'unlocked',d.stage_no<=p.unlocked_stage,'stars',coalesce((p.best_stars->>d.stage_no::text)::int,0)) order by d.stage_no) into stages from private.campaign_stage_definitions d;
 return jsonb_build_object('stages',coalesce(stages,'[]'::jsonb),'unlocked_stage',p.unlocked_stage,'total_victories',p.total_victories,'loot_bank',bank,'hero_xp_books',c.hero_xp_books,'forge_materials',c.forge_materials,'gems',c.gems,'medals',c.hero_medals,'active_battle',exists(select 1 from private.campaign_battle_sessions where user_id=u));
end $function$
;
CREATE OR REPLACE FUNCTION private.begin_campaign_battle(p_stage_no integer, p_units jsonb, p_front jsonb DEFAULT '[]'::jsonb, p_back jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare u uuid:=auth.uid(); c public.commanders%rowtype; d private.campaign_stage_definitions%rowtype; p private.campaign_player_progress%rowtype; ids jsonb; hp integer:=0; up integer; ap integer;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 if jsonb_typeof(coalesce(p_units,'{}'::jsonb))<>'object' or jsonb_typeof(coalesce(p_front,'[]'::jsonb))<>'array' or jsonb_typeof(coalesce(p_back,'[]'::jsonb))<>'array' then raise exception 'التشكيلة غير صالحة'; end if;
 if jsonb_array_length(coalesce(p_front,'[]'::jsonb))>2 or jsonb_array_length(coalesce(p_back,'[]'::jsonb))>2 then raise exception 'كل صف يستوعب بطلين فقط'; end if;
 ids:=coalesce(p_front,'[]'::jsonb)||coalesce(p_back,'[]'::jsonb);
 if (select count(*) from jsonb_array_elements_text(ids))<>(select count(distinct value) from jsonb_array_elements_text(ids)) then raise exception 'لا يمكن تكرار البطل'; end if;
 select * into c from public.commanders where user_id=u for update; if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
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
 delete from private.campaign_battle_sessions where user_id=u;
 insert into private.campaign_battle_sessions(user_id,stage_no,selected_units,frontline_heroes,backline_heroes,army_power) values(u,p_stage_no,p_units,coalesce(p_front,'[]'::jsonb),coalesce(p_back,'[]'::jsonb),ap);
 return jsonb_build_object('stage_no',p_stage_no,'army_power',ap,'required_power',d.required_power,'enemy_name',d.enemy_name,'enemy_units',d.enemy_units);
end $function$
;
CREATE OR REPLACE FUNCTION private.resolve_campaign_battle()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare u uuid:=auth.uid(); b private.campaign_battle_sessions%rowtype; d private.campaign_stage_definitions%rowtype; p private.campaign_player_progress%rowtype; ratio numeric; elapsed integer; res text; stars integer:=0; losses integer:=0; books integer:=0; v_medals integer:=0; v_gems integer:=0; v_gold integer:=0; v_wheat integer:=0; v_wood integer:=0; forge jsonb:='{}'::jsonb; rewards jsonb;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into b from private.campaign_battle_sessions where user_id=u for update; if not found then raise exception 'لا توجد معركة نشطة'; end if;
 elapsed:=greatest(0,extract(epoch from now()-b.started_at)::int); if elapsed<3 then raise exception 'انتظر اكتمال حركة المعركة'; end if;
 if elapsed>1800 then delete from private.campaign_battle_sessions where user_id=u; raise exception 'انتهت صلاحية المعركة'; end if;
 select * into d from private.campaign_stage_definitions where stage_no=b.stage_no;
 insert into private.campaign_player_progress(user_id) values(u) on conflict do nothing;
 select * into p from private.campaign_player_progress where user_id=u for update;
 ratio:=b.army_power::numeric/greatest(1,d.required_power); res:=case when ratio>=0.82 then 'victory' else 'defeat' end;
 if res='victory' then
  losses:=greatest(0,round((1-least(1.5,ratio)/1.5)*((d.enemy_units->>'infantry')::int+(d.enemy_units->>'archers')::int+(d.enemy_units->>'cavalry')::int)*0.08)::int);
  stars:=case when ratio>=1.55 and elapsed<=35 and losses<=2 then 3 when ratio>=1.18 and elapsed<=90 and losses<=6 then 2 else 1 end;
  books:=1+((b.stage_no-1)%4); v_medals:=1+case when b.stage_no%5=0 then 2 else 0 end; v_gems:=2+((b.stage_no-1)%5);
  v_gold:=25+b.stage_no*8; v_wheat:=20+b.stage_no*6; v_wood:=15+b.stage_no*5;
  forge:=jsonb_build_object('iron',1+(b.stage_no%3),'leather',1+(b.stage_no%2),'wood',1+(b.stage_no%4));
  update public.commanders c set hero_xp_books=c.hero_xp_books+books,hero_medals=c.hero_medals+v_medals,gems=c.gems+v_gems,gold=c.gold+v_gold,wheat=c.wheat+v_wheat,wood=c.wood+v_wood,forge_materials=jsonb_build_object('iron',coalesce((c.forge_materials->>'iron')::int,0)+(forge->>'iron')::int,'leather',coalesce((c.forge_materials->>'leather')::int,0)+(forge->>'leather')::int,'wood',coalesce((c.forge_materials->>'wood')::int,0)+(forge->>'wood')::int),updated_at=now() where c.user_id=u;
  update private.campaign_player_progress set unlocked_stage=greatest(unlocked_stage,least(30,b.stage_no+1)),best_stars=jsonb_set(best_stars,array[b.stage_no::text],to_jsonb(greatest(coalesce((best_stars->>b.stage_no::text)::int,0),stars)),true),total_victories=total_victories+1,updated_at=now() where user_id=u;
 end if;
 rewards:=jsonb_build_object('hero_xp_books',books,'medals',v_medals,'gems',v_gems,'gold',v_gold,'wheat',v_wheat,'wood',v_wood,'forge_materials',forge);
 insert into private.campaign_stage_results(user_id,stage_no,result,stars,army_power,elapsed_seconds,estimated_losses,rewards) values(u,b.stage_no,res,stars,b.army_power,elapsed,losses,rewards);
 delete from private.campaign_battle_sessions where user_id=u;
 return jsonb_build_object('result',res,'stage_no',b.stage_no,'stars',stars,'army_power',b.army_power,'required_power',d.required_power,'elapsed_seconds',elapsed,'estimated_losses',losses,'rewards',rewards,'unlocked_stage',case when res='victory' then least(30,greatest(p.unlocked_stage,b.stage_no+1)) else p.unlocked_stage end);
end $function$
;
CREATE OR REPLACE FUNCTION private.claim_campaign_loot()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare u uuid:=auth.uid(); p private.campaign_player_progress%rowtype; g integer; w integer; wd integer; bk integer; bank jsonb;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 perform private.get_campaign_state();
 select * into p from private.campaign_player_progress where user_id=u for update;
 g:=floor(coalesce((p.loot_bank->>'gold')::numeric,0)); w:=floor(coalesce((p.loot_bank->>'wheat')::numeric,0)); wd:=floor(coalesce((p.loot_bank->>'wood')::numeric,0)); bk:=floor(coalesce((p.loot_bank->>'books')::numeric,0));
 if g+w+wd+bk=0 then raise exception 'صندوق الغنائم لم يجمع مكافآت كافية بعد'; end if;
 bank:=jsonb_build_object('gold',coalesce((p.loot_bank->>'gold')::numeric,0)-g,'wheat',coalesce((p.loot_bank->>'wheat')::numeric,0)-w,'wood',coalesce((p.loot_bank->>'wood')::numeric,0)-wd,'books',coalesce((p.loot_bank->>'books')::numeric,0)-bk);
 update public.commanders set gold=gold+g,wheat=wheat+w,wood=wood+wd,hero_xp_books=hero_xp_books+bk,updated_at=now() where user_id=u;
 update private.campaign_player_progress set loot_bank=bank,updated_at=now() where user_id=u;
 return jsonb_build_object('gold',g,'wheat',w,'wood',wd,'hero_xp_books',bk,'loot_bank',bank);
end $function$
;
CREATE OR REPLACE FUNCTION public.get_campaign_state()
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.get_campaign_state(); $function$
;
CREATE OR REPLACE FUNCTION public.begin_campaign_battle(p_stage_no integer, p_units jsonb, p_front jsonb DEFAULT '[]'::jsonb, p_back jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.begin_campaign_battle(p_stage_no,p_units,p_front,p_back); $function$
;
CREATE OR REPLACE FUNCTION public.resolve_campaign_battle()
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.resolve_campaign_battle(); $function$
;
CREATE OR REPLACE FUNCTION public.claim_campaign_loot()
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.claim_campaign_loot(); $function$

;
revoke all on function private.get_campaign_state(),private.begin_campaign_battle(integer,jsonb,jsonb,jsonb),private.resolve_campaign_battle(),private.claim_campaign_loot() from public,anon,authenticated;
grant execute on function private.get_campaign_state(),private.begin_campaign_battle(integer,jsonb,jsonb,jsonb),private.resolve_campaign_battle(),private.claim_campaign_loot() to authenticated;
revoke all on function public.get_campaign_state(),public.begin_campaign_battle(integer,jsonb,jsonb,jsonb),public.resolve_campaign_battle(),public.claim_campaign_loot() from public,anon;
grant execute on function public.get_campaign_state(),public.begin_campaign_battle(integer,jsonb,jsonb,jsonb),public.resolve_campaign_battle(),public.claim_campaign_loot() to authenticated;