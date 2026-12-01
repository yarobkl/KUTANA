\set ON_ERROR_STOP true
create role anon;
create role authenticated;
create role service_role;
\ir migration.sql
\ir moderation.sql

do $$
declare
  a text:=repeat('a',64);
  b text:=repeat('b',64);
  c text:=repeat('c',64);
  sa text:=repeat('1',64);
  sc text:=repeat('3',64);
  id uuid:=gen_random_uuid();
  target uuid:=gen_random_uuid();
  conversation uuid;
begin
  perform public.kutana_chat_auto_session(sa,a);
  perform public.kutana_chat_auto_session(sc,c);
  insert into kutana_chat_auto.threads(member_a,member_b,label) values(a,b,'Test') returning kutana_chat_auto.threads.id into conversation;

  if (public.kutana_moderation_submit(sa,id,'listing',target,b,'abuse','Example')->>'id')::uuid is distinct from id
     or (public.kutana_moderation_submit(sa,id,'listing',target,null,'abuse','Example')->>'id')::uuid is distinct from id then
    raise exception 'Initial or retry receipt missing';
  end if;
  if (select count(*) from kutana_chat_auto.moderation_reports where reporter=a)<>1 then raise exception 'Duplicate report'; end if;

  begin
    perform public.kutana_moderation_submit(sa,id,'listing',target,b,'abuse','Changed');
    raise exception 'Mismatch accepted';
  exception when unique_violation then null; end;
  begin
    perform public.kutana_moderation_submit(sa,gen_random_uuid(),'listing',target,null,'abuse','Missing');
    raise exception 'Unknown target accepted';
  exception when insufficient_privilege then null; end;
  begin
    perform public.kutana_moderation_submit(sc,gen_random_uuid(),'conversation',conversation,null,'abuse','Other account');
    raise exception 'Non-member report accepted';
  exception when insufficient_privilege then null; end;
  begin
    perform public.kutana_moderation_submit(repeat('9',64),gen_random_uuid(),'appProblem',null,null,'technical','No session');
    raise exception 'Unsigned report accepted';
  exception when invalid_authorization_specification then null; end;

  perform public.kutana_moderation_submit(sa,gen_random_uuid(),'conversation',conversation,null,'abuse','Reported thread');
  if (select target_owner from kutana_chat_auto.moderation_reports where reference=conversation) is distinct from b
    then raise exception 'Real peer not resolved'; end if;

  for i in 1..6 loop
    perform public.kutana_moderation_submit(sa,gen_random_uuid(),'appProblem',null,null,'technical','Test');
  end loop;
  begin
    perform public.kutana_moderation_submit(sa,gen_random_uuid(),'appProblem',null,null,'technical','Limited');
    raise exception 'Budget exceeded';
  exception when program_limit_exceeded then null; end;

  if has_function_privilege('anon','public.kutana_moderation_submit(text,uuid,text,uuid,text,text,text)','execute')
     or has_function_privilege('authenticated','public.kutana_moderation_submit(text,uuid,text,uuid,text,text,text)','execute')
     or not has_function_privilege('service_role','public.kutana_moderation_submit(text,uuid,text,uuid,text,text,text)','execute')
     or has_table_privilege('anon','kutana_chat_auto.moderation_reports','select')
     or has_table_privilege('authenticated','kutana_chat_auto.moderation_reports','select')
     or has_table_privilege('service_role','kutana_chat_auto.moderation_reports','select')
     then raise exception 'Unexpected moderation privileges'; end if;
end $$;
