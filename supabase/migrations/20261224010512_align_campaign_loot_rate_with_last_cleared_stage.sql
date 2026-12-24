do $$
declare d text; old text;
begin
 d:=pg_get_functiondef('private.get_campaign_state()'::regprocedure); old:=d;
 d:=replace(d,'(8+p.unlocked_stage*2)','(8+greatest(1,p.unlocked_stage-1)*2)');
 d:=replace(d,'(10+p.unlocked_stage*3)','(10+greatest(1,p.unlocked_stage-1)*3)');
 d:=replace(d,'(6+p.unlocked_stage*2)','(6+greatest(1,p.unlocked_stage-1)*2)');
 d:=replace(d,'(0.05+p.unlocked_stage*0.01)','(0.05+greatest(1,p.unlocked_stage-1)*0.01)');
 if d=old then raise exception 'Campaign loot rate expressions not found'; end if;
 execute d;
end $$;