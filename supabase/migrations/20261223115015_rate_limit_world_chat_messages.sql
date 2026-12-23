create or replace function public.send_world_chat(p_message text)
returns jsonb language plpgsql security definer
set search_path=public,private,pg_temp as $$
declare u uuid:=auth.uid(); n text;
begin
 if u is null then raise exception 'جلسة اللاعب غير صالحة'; end if;
 if char_length(trim(coalesce(p_message,''))) not between 1 and 180 then raise exception 'الرسالة يجب أن تكون من 1 إلى 180 حرفاً'; end if;
 select commander_name into n from public.commanders where user_id=u;
 if n is null then raise exception 'أنشئ مملكتك أولاً'; end if;
 if exists(select 1 from public.world_chat_messages where user_id=u and created_at>now()-interval '4 seconds') then
   raise exception 'انتظر قليلاً قبل إرسال رسالة أخرى';
 end if;
 insert into public.world_chat_messages(user_id,commander_name,message) values(u,n,trim(p_message));
 delete from public.world_chat_messages where created_at<now()-interval '3 days';
 return public.get_world_chat();
end $$;
revoke execute on function public.send_world_chat(text) from public,anon;
grant execute on function public.send_world_chat(text) to authenticated;