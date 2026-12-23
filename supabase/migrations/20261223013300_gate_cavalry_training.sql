-- Gate advanced cavalry training behind the level-2 main castle.
do $$
declare v_def text; v_old text; v_new text;
begin
  v_def:=pg_get_functiondef('private.start_game_action_job(text,text)'::regprocedure);
  v_old:='  elsif p_type=''train'' then';
  v_new:='  elsif p_type=''train'' then
    if p_target=''cavalry'' and clv<2 then
      raise exception ''يتطلب تدريب الفرسان ترقية القصر الرئيسي إلى المستوى 2'';
    end if;';
  if position(v_old in v_def)=0 then raise exception 'Could not locate training gate insertion point'; end if;
  execute replace(v_def,v_old,v_new);
end $$;
