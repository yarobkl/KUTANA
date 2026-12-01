\set ON_ERROR_STOP true
\ir chat_profile.sql
begin;
do $$
declare
  a text := repeat('a',64);
  b text := repeat('b',64);
  ta text := repeat('1',64);
  tb text := repeat('2',64);
  tc text := repeat('3',64);
  t uuid;
  answer jsonb;
begin
  t := ((public.kutana_chat_auto_access(ta,'inbox')->0)->>'thread_id')::uuid;
  if t is null then raise exception 'Missing thread fixture'; end if;
  answer := public.kutana_chat_profile_access(tb,'save',p_name=>'Camille Test',p_avatar=>'/9j/2Q==');
  if answer <> '{"display_name":"Camille Test","avatar_jpeg":"/9j/2Q=="}'::jsonb then
    raise exception 'Profile output contains data other than the chosen name/photo';
  end if;
  if public.kutana_chat_profile_access(ta,'listing',p_peer=>b)->>'display_name' is distinct from 'Camille Test' then
    raise exception 'Cannot see consenting seller before the first send';
  end if;
  if public.kutana_chat_profile_access(ta,'thread',p_reference=>t)->>'display_name' is distinct from 'Camille Test' then
    raise exception 'Member cannot see peer';
  end if;
  begin
    perform public.kutana_chat_profile_access(tc,'thread',p_reference=>t);
    raise exception 'Unrelated account read the thread identity';
  exception when insufficient_privilege then null;
  end;
  perform public.kutana_chat_profile_access(tb,'save',p_name=>'Camille 2');
  if public.kutana_chat_profile_access(ta,'thread',p_reference=>t)->>'display_name' is distinct from 'Camille 2' then
    raise exception 'Alias update replaced or broke the existing thread';
  end if;
  perform public.kutana_chat_profile_access(tb,'hide');
  if public.kutana_chat_profile_access(ta,'thread',p_reference=>t) <> '{}'::jsonb then
    raise exception 'Hidden profile is still exposed';
  end if;
  if has_function_privilege('anon','public.kutana_chat_profile_access(text,text,uuid,text,text,text)','execute')
     or has_function_privilege('authenticated','public.kutana_chat_profile_access(text,text,uuid,text,text,text)','execute')
     or has_table_privilege('authenticated','kutana_chat_profile.profiles','select') then
    raise exception 'Chat profile data accessible directly';
  end if;
end
$$;
rollback;
