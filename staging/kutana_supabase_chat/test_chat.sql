\set ON_ERROR_STOP on
begin;
-- Local PostgreSQL only. No Supabase connection or real account data.
create schema auth;
create role anon;
create role authenticated;
create role service_role bypassrls;
create table auth.users(id uuid primary key);
create function auth.uid() returns uuid language sql stable
as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
grant usage on schema auth to authenticated;
grant execute on function auth.uid() to authenticated;
\ir chat.sql
\ir trusted_gateway.sql
insert into auth.users values ('00000000-0000-4000-8000-000000000001'),
 ('00000000-0000-4000-8000-000000000002'), ('00000000-0000-4000-8000-000000000003');
insert into kutana_chat.threads(id,member_a,member_b)
values ('00000000-0000-4000-8000-000000000020','00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002');
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002', true);
select * from public.kutana_chat_send('00000000-0000-4000-8000-000000000020','00000000-0000-4000-8000-000000000041','Bonjour');
select * from public.kutana_chat_send('00000000-0000-4000-8000-000000000020','00000000-0000-4000-8000-000000000041','Bonjour');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001', true);
do $$ begin
  if (select count(*) from public.kutana_chat_messages('00000000-0000-4000-8000-000000000020')) <> 1
    or (select count(*) from public.kutana_chat_threads()) <> 1 then raise exception 'First message or dedup failed'; end if;
end $$;
select * from public.kutana_chat_send('00000000-0000-4000-8000-000000000020','00000000-0000-4000-8000-000000000042','Oui, disponible');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002', true);
do $$ begin
  if (select count(*) from public.kutana_chat_messages('00000000-0000-4000-8000-000000000020')) <> 2
    then raise exception 'Reply not visible'; end if;
  begin
    perform public.kutana_chat_send('00000000-0000-4000-8000-000000000020','00000000-0000-4000-8000-000000000042','Different');
    raise exception 'Could replace peer message';
  exception when unique_violation then null; end;
end $$;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000003', true);
do $$ begin
  if (select count(*) from public.kutana_chat_threads()) <> 0 then raise exception 'Third party sees threads'; end if;
  begin
    perform public.kutana_chat_messages('00000000-0000-4000-8000-000000000020');
    raise exception 'Third party can read';
  exception when insufficient_privilege then null; end;
  begin
    perform public.kutana_chat_send('00000000-0000-4000-8000-000000000020','00000000-0000-4000-8000-000000000041','Unauthorized');
    raise exception 'Third party can send';
  exception when insufficient_privilege then null; end;
  if has_schema_privilege('authenticated', 'kutana_chat', 'usage')
    then raise exception 'Private schema exposed'; end if;
end $$;
reset role;
set local role anon;
do $$ begin
  if has_function_privilege('public.kutana_chat_threads(integer)', 'execute')
    then raise exception 'Anonymous has access'; end if;
end $$;
reset role;
set local role service_role;
do $$
declare
  a uuid:='00000000-0000-4000-8000-000000000001';
  b uuid:='00000000-0000-4000-8000-000000000002';
  c uuid:='00000000-0000-4000-8000-000000000003';
  a_challenge uuid;
  b_challenge uuid;
  c_challenge uuid;
begin
  a_challenge := public.kutana_chat_issue_proof(a);
  b_challenge := public.kutana_chat_issue_proof(b);
  c_challenge := public.kutana_chat_issue_proof(c);
  if public.kutana_chat_bind_proof(b,a_challenge,repeat('a',64))
    then raise exception 'Challenge transferable'; end if;
  if not public.kutana_chat_bind_proof(a,a_challenge,repeat('a',64))
    or not public.kutana_chat_bind_proof(b,b_challenge,repeat('b',64))
    then raise exception 'Verified binding failed'; end if;
  if public.kutana_chat_bind_proof(a,a_challenge,repeat('a',64))
    then raise exception 'Challenge replay'; end if;
  if public.kutana_chat_bind_proof(c,c_challenge,repeat('b',64))
    then raise exception 'CloudKit identity belongs to two accounts'; end if;
  if (select count(*) from public.kutana_chat_start_verified(
    b,repeat('a',64),'00000000-0000-4000-8000-000000000059','Vendeur écrit en premier')) <> 1
    then raise exception 'Verified first send failed'; end if;
  if (select count(*) from public.kutana_chat_start_verified(
    a,repeat('b',64),'00000000-0000-4000-8000-000000000060','Acheteur écrit aussi')) <> 1
    then raise exception 'Reverse send failed'; end if;
end $$;
reset role;
set local role authenticated;
do $$ begin
  if has_function_privilege('public.kutana_chat_start_verified(uuid,text,uuid,text)','execute')
    then raise exception 'Client can call trusted gateway RPC'; end if;
end $$;
rollback;
