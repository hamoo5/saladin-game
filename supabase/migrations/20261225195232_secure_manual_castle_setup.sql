revoke all on function public.register_commander(text,text,text) from public,anon;
grant execute on function public.register_commander(text,text,text) to authenticated;
revoke all on function public.found_castle(text,integer,integer) from public,anon;
grant execute on function public.found_castle(text,integer,integer) to authenticated;