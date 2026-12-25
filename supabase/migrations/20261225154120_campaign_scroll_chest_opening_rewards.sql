create or replace function private.open_campaign_scroll_chest()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare u uuid:=auth.uid();p private.campaign_player_progress%rowtype;books integer:=5;forge jsonb;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة';end if;
 select * into p from private.campaign_player_progress where user_id=u for update;
 if not found or p.scroll_chests<1 then raise exception 'لا يوجد صندوق مخطوطات متاح';end if;
 update private.campaign_player_progress set scroll_chests=scroll_chests-1,updated_at=now() where user_id=u;
 forge:=jsonb_build_object('iron',3,'leather',2);
 update public.commanders set hero_xp_books=hero_xp_books+books,forge_materials=jsonb_build_object('iron',coalesce((forge_materials->>'iron')::int,0)+3,'leather',coalesce((forge_materials->>'leather')::int,0)+2,'wood',coalesce((forge_materials->>'wood')::int,0)),updated_at=now() where user_id=u;
 return jsonb_build_object('success',true,'hero_xp_books',books,'forge_materials',forge,'remaining',p.scroll_chests-1);
end $$;
revoke all on function private.open_campaign_scroll_chest() from public,anon;
grant execute on function private.open_campaign_scroll_chest() to authenticated;
create or replace function public.open_campaign_scroll_chest() returns jsonb language sql security invoker set search_path='' as $$ select private.open_campaign_scroll_chest(); $$;
revoke all on function public.open_campaign_scroll_chest() from public,anon;
grant execute on function public.open_campaign_scroll_chest() to authenticated;