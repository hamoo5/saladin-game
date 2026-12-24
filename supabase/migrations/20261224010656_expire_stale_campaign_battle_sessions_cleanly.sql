do $$
declare d text; old text;
begin
 d:=pg_get_functiondef('private.resolve_campaign_battle()'::regprocedure); old:=d;
 d:=replace(d,'if elapsed>1800 then delete from private.campaign_battle_sessions where user_id=u; raise exception ''انتهت صلاحية المعركة''; end if;','if elapsed>1800 then delete from private.campaign_battle_sessions where user_id=u; return jsonb_build_object(''result'',''expired'',''stage_no'',b.stage_no,''stars'',0,''rewards'',''{}''::jsonb); end if;');
 if d=old then raise exception 'Expired campaign session branch not found'; end if;
 execute d;
end $$;