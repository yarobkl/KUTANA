\set ON_ERROR_STOP true
\ir quick_application.sql
begin;
do $$
declare
  a text := repeat('a',64);
  b text := repeat('b',64);
  ta text := repeat('d',64);
  tb text := repeat('e',64);
  item uuid := '00000000-0000-4000-8000-000000000057';
  unrelated uuid := '00000000-0000-4000-8000-000000000058';
  result jsonb;
begin
  perform public.kutana_chat_auto_session(ta,a);
  perform public.kutana_chat_auto_session(tb,b);
  begin
    perform public.kutana_quick_application(ta,item,b,'send','Camille','Exemple',null);
    raise exception 'Missing phone accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.kutana_quick_application(tb,item,b,'send','Camille','Exemple','99999999');
    raise exception 'Self-application accepted';
  exception when insufficient_privilege then null;
  end;
  result := public.kutana_quick_application(ta,item,b,'send','Camille','Exemple','99999999');
  if result <> '{"submitted":true,"already_submitted":false}'::jsonb then raise exception 'No confirmation'; end if;
  result := public.kutana_quick_application(ta,item,b,'send','Camille','Exemple','88888888');
  if result <> '{"submitted":true,"already_submitted":true}'::jsonb then raise exception 'Duplicate'; end if;
  result := public.kutana_quick_application(tb,item,b,'list');
  if jsonb_array_length(result)<>1 or result->0->>'phone'<>'99999999' then raise exception 'Recruiter view or idempotency failed'; end if;
  if public.kutana_quick_application(tb,unrelated,b,'list') <> '[]'::jsonb then raise exception 'Job isolation failed'; end if;
  begin
    perform public.kutana_quick_application(ta,item,b,'list');
    raise exception 'Unauthorized applicant can see contact data';
  exception when insufficient_privilege then null;
  end;
  if has_function_privilege('anon','public.kutana_quick_application(text,uuid,text,text,text,text,text,timestamptz)','execute')
     or has_function_privilege('authenticated','public.kutana_quick_application(text,uuid,text,text,text,text,text,timestamptz)','execute')
     or has_schema_privilege('anon','kutana_quick_apply','usage') then raise exception 'PII exposed'; end if;
end;
$$;
rollback;
