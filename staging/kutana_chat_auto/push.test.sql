\set ON_ERROR_STOP true
\ir push.sql
begin;
do $$
declare
  a text := repeat('a',64); b text := repeat('b',64); ta text := repeat('7',64); tb text := repeat('8',64);
  dev text := repeat('9',64); inst text := repeat('e',64); wrong text := repeat('f',64);
  msg uuid := 'b0000000-0000-4000-8000-000000000091'; x jsonb;
begin
  perform public.kutana_chat_auto_session(ta,a);
  perform public.kutana_chat_auto_session(tb,b);
  perform public.kutana_push_device(tb,inst,dev,true,false,false);
  begin
    perform public.kutana_push_device(ta,wrong,dev,true,true,false);
    raise exception 'other installation stole a token';
  exception when insufficient_privilege then null; end;
  perform public.kutana_chat_auto_access(ta,'send_listing',p_peer=>b,p_id=>msg,p_body=>'synthetic private message',p_label=>'Test');
  x:=public.kutana_claim_push();
  if jsonb_array_length(x)<>1 or x->0->>'deviceToken' is distinct from dev or x->0 ? 'body' then raise exception 'wrong push lease'; end if;
  if jsonb_array_length(public.kutana_claim_push())<>0 then raise exception 'duplicate push lease'; end if;
  if not public.kutana_finish_push((x->0->>'deliveryId')::uuid,(x->0->>'attempt')::int,'accepted') then
    raise exception 'did not finish lease'; end if;
  perform public.kutana_quick_application(ta,'b0000000-0000-4000-8000-000000000092',b,'send','Amina','Test','+242000000000');
  if jsonb_array_length(public.kutana_claim_push())<>0 then raise exception 'disabled topic queued'; end if;
  perform public.kutana_push_device(null,inst,null,null,null,true);
  if exists(select from kutana_alerts.devices) then raise exception 'device not removed'; end if;
  if has_function_privilege('authenticated','public.kutana_claim_push()','execute') then raise exception 'direct queue available'; end if;
end; $$;
rollback;
