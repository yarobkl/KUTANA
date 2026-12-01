\ir identity_proof.sql
begin;
do $$
declare
  item uuid := '00000000-0000-4000-8000-000000000056';
begin
  if not public.kutana_chat_auto_proof_session(item,repeat('a',64),repeat('c',64)) then
    raise exception 'First proof rejected';
  end if;
  if public.kutana_chat_auto_proof_session(item,repeat('b',64),repeat('d',64)) then
    raise exception 'Proof replay accepted';
  end if;
  if exists(select from kutana_chat_auto.sessions where digest=repeat('b',64)) then
    raise exception 'Proof replay created session';
  end if;
  if has_function_privilege('anon','public.kutana_chat_auto_proof_session(uuid,text,text)','execute')
   or has_function_privilege('authenticated','public.kutana_chat_auto_proof_session(uuid,text,text)','execute') then
    raise exception 'Proof RPC public';
  end if;
end;
$$;
rollback;
