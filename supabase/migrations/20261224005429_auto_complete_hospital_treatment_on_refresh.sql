
do $$
declare d text; old text;
begin
 d:=pg_get_functiondef('private.get_my_commander()'::regprocedure);
 old:=d;
 d:=replace(d,'if v_user is null then raise exception ''جلسة اللاعب غير صالحة''; end if;','if v_user is null then raise exception ''جلسة اللاعب غير صالحة''; end if; perform private.complete_hospital_treatment(v_user);');
 if d=old then raise exception 'Could not connect hospital completion to commander refresh'; end if;
 execute d;
end $$;
