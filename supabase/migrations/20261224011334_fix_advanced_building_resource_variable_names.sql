CREATE OR REPLACE FUNCTION public.upgrade_advanced_building(p_building_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
declare
 u uuid:=auth.uid(); c public.commanders%rowtype; d private.game_building_catalog%rowtype;
 lv integer; v_gold bigint; v_wheat bigint; v_wood bigint; v_iron bigint;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 select * into d from private.game_building_catalog where building_id=p_building_id;
 if not found then raise exception 'المبنى غير معروف'; end if;
 select * into c from public.commanders where user_id=u for update;
 if not found then raise exception 'أنشئ مملكتك أولاً'; end if;
 lv:=case when p_building_id='palace' then c.castle_level else coalesce((c.buildings->>p_building_id)::int,1) end;
 if lv>=d.max_level then raise exception 'وصل المبنى إلى المستوى الأقصى'; end if;
 if p_building_id<>'palace' and lv+1>c.castle_level then raise exception 'يتطلب القصر السلطاني المستوى %',lv+1; end if;
 v_gold:=ceil(80*power(1.38,lv-1)); v_wheat:=ceil(45*power(1.35,lv-1)); v_wood:=ceil(55*power(1.36,lv-1)); v_iron:=ceil(18*power(1.34,lv-1));
 if c.gold<v_gold or c.wheat<v_wheat or c.wood<v_wood or c.iron<v_iron then
  raise exception 'الموارد غير كافية: ذهب %، قمح %، خشب %، حديد %',v_gold,v_wheat,v_wood,v_iron;
 end if;
 if p_building_id='palace' then
  update public.commanders set gold=gold-v_gold,wheat=wheat-v_wheat,wood=wood-v_wood,iron=iron-v_iron,castle_level=castle_level+1 where user_id=u;
 else
  update public.commanders set gold=gold-v_gold,wheat=wheat-v_wheat,wood=wood-v_wood,iron=iron-v_iron,
   buildings=jsonb_set(coalesce(buildings,'{}'::jsonb),array[p_building_id],to_jsonb(lv+1),true)
  where user_id=u;
 end if;
 return public.get_war_council_state();
end $function$

