\set ON_ERROR_STOP true
\ir notifications.sql
begin;
do $$
declare
  a text := repeat('a',64); b text := repeat('b',64); c text := repeat('c',64);
  ta text := repeat('f',64); tb text := repeat('e',64); tc text := repeat('d',64);
  msg uuid := 'b0000000-0000-4000-8000-000000000001'; job uuid := 'c0000000-0000-4000-8000-000000000001';
  chat uuid; x jsonb; alert uuid;
begin
  perform public.kutana_chat_auto_session(ta,a);
  perform public.kutana_chat_auto_session(tb,b);
  perform public.kutana_chat_auto_session(tc,c);
  chat:=(public.kutana_chat_auto_access(ta,'send_listing',p_peer=>b,p_id=>msg,p_body=>'synthetic private message',p_label=>'Test')->>'thread_id')::uuid;
  perform public.kutana_chat_auto_access(ta,'send',chat,p_id=>msg,p_body=>'synthetic private message');
  if (public.kutana_alert_access(tb,'list')->>'unread_count')::int <> 1 then raise exception 'duplicate message alert'; end if;
  if (public.kutana_alert_access(ta,'list')->>'unread_count')::int <> 0 then raise exception 'sender notified'; end if;
  x:=public.kutana_alert_access(tb,'list')->'events'->0;
  if x ?| array['destination','phone','body','title','owner_hash'] then raise exception 'private data exposed in summary'; end if;
  alert:=(x->>'id')::uuid;
  begin perform public.kutana_alert_access(tc,'open',alert); raise exception 'cross-account open';
  exception when insufficient_privilege then null; end;
  if (public.kutana_alert_access(tb,'open',alert)->>'destination')::uuid <> chat then raise exception 'wrong thread'; end if;
  if (public.kutana_alert_access(tb,'list')->>'unread_count')::int <> 0 then raise exception 'read not recorded'; end if;
  perform public.kutana_quick_application(ta,job,b,'send','Amina','Test','+242000000000');
  perform public.kutana_quick_application(ta,job,b,'send','Amina','Test','+242000000000');
  if (public.kutana_alert_access(tb,'list')->>'unread_count')::int <> 1 then raise exception 'duplicate application alert'; end if;
  x:=public.kutana_alert_access(tb,'list')->'events'->0;
  alert:=(x->>'id')::uuid;
  begin perform public.kutana_alert_access(ta,'open',alert); raise exception 'applicant saw recruiter notification';
  exception when insufficient_privilege then null; end;
  x:=public.kutana_alert_access(tb,'open',alert);
  if (x->>'destination')::uuid <> job or x#>>'{candidate,given_name}' is distinct from 'Amina' then
    raise exception 'wrong candidate'; end if;
  if has_function_privilege('authenticated','public.kutana_alert_access(text,text,uuid)','execute') then raise exception 'direct RPC available'; end if;
end; $$;
rollback;
