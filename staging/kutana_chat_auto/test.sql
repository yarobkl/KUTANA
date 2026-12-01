\set ON_ERROR_STOP true
create role anon;
create role authenticated;
create role service_role;
\ir migration.sql
\ir receipts.sql
do $$
declare
  a text := repeat('a',64);
  b text := repeat('b',64);
  c text := repeat('c',64);
  ta text := repeat('1',64);
  tb text := repeat('2',64);
  tc text := repeat('3',64);
  thread uuid; msg uuid := '00000000-0000-4000-8000-000000000001'; result jsonb;
begin
  perform public.kutana_chat_auto_session(ta,a);
  if (public.kutana_chat_auto_access(ta,'open_listing',p_peer=>b)->>'thread_id') is not null then
    raise exception 'Opening created a thread';
  end if;
  result:=public.kutana_chat_auto_access(ta,'send_listing',p_peer=>b,p_id=>msg,p_body=>'Bonjour',p_label=>'Annonce');
  thread:=(result->>'thread_id')::uuid;
  if thread is null or not (result->>'mine')::boolean then raise exception 'First message was not delivered'; end if;
  perform public.kutana_chat_auto_session(tb,b);
  if public.kutana_chat_auto_access(tb,'inbox')->0->>'thread_id' is distinct from thread::text then
    raise exception 'Recipient without prior activation does not see thread';
  end if;
  if public.kutana_chat_auto_access(tb,'messages',thread)->0->>'body' is distinct from 'Bonjour' then
    raise exception 'Recipient did not see first message';
  end if;
  if public.kutana_chat_auto_access(tb,'inbox')->0->>'incoming_id' is distinct from msg::text then
    raise exception 'Inbox did not offer delivered acknowledgement anchor';
  end if;
  if public.kutana_chat_auto_access(ta,'messages',thread)->0->>'receipt' is distinct from 'sent' then
    raise exception 'A server write was incorrectly shown as delivered';
  end if;
  begin
    perform public.kutana_chat_auto_access(ta,'read',thread,p_id=>msg);
    raise exception 'Sender forged own receipt';
  exception when insufficient_privilege then null;
  end;
  perform public.kutana_chat_auto_access(tb,'delivered',thread,p_id=>msg);
  if public.kutana_chat_auto_access(ta,'messages',thread)->0->>'receipt' is distinct from 'delivered' then
    raise exception 'Delivery was not recorded';
  end if;
  perform public.kutana_chat_auto_access(tb,'read',thread,p_id=>msg);
  perform public.kutana_chat_auto_access(tb,'delivered',thread,p_id=>msg);
  if public.kutana_chat_auto_access(ta,'messages',thread)->0->>'receipt' is distinct from 'read' then
    raise exception 'Read receipt rolled back';
  end if;
  perform public.kutana_chat_auto_access(tb,'send',thread,p_id=>gen_random_uuid(),p_body=>'Salut');
  if public.kutana_chat_auto_access(ta,'messages',thread)->0->>'body' is distinct from 'Salut' then
    raise exception 'Reply not visible';
  end if;
  perform public.kutana_chat_auto_access(ta,'send_listing',p_peer=>b,p_id=>msg,p_body=>'Bonjour');
  if (select count(*) from kutana_chat_auto.messages where thread_id=thread) <> 2 then raise exception 'Duplicate'; end if;
  perform public.kutana_chat_auto_session(tc,c);
  begin
    perform public.kutana_chat_auto_access(tc,'messages',thread);
    raise exception 'Third party accessed the chat';
  exception when insufficient_privilege then null;
  end;
  if has_function_privilege('anon','public.kutana_chat_auto_access(text,text,uuid,text,uuid,text,text)','execute')
     or has_function_privilege('authenticated','public.kutana_chat_auto_session(text,text)','execute') then
    raise exception 'Unexpected RPC grant';
  end if;
end $$;
