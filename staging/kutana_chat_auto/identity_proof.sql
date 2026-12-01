-- Private replay guard for the short-lived CloudKit proof used at sign-in.
create table kutana_chat_auto.used_identity_proofs (
  id uuid primary key,
  used_at timestamptz not null default clock_timestamp()
);
create index on kutana_chat_auto.used_identity_proofs(used_at);
alter table kutana_chat_auto.used_identity_proofs enable row level security;
revoke all on kutana_chat_auto.used_identity_proofs from public, anon, authenticated;
create function public.kutana_chat_auto_proof_session(p_proof uuid,p_digest text,p_owner text)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if p_proof is null or p_digest is null or p_digest !~ '^[0-9a-f]{64}$'
     or p_owner is null or p_owner !~ '^[0-9a-f]{64}$' then
    raise exception using errcode='22023',message='Invalid proof';
  end if;
  delete from kutana_chat_auto.used_identity_proofs where id in (
    select id from kutana_chat_auto.used_identity_proofs
    where used_at < statement_timestamp() - interval '20 minutes' order by used_at limit 64
  );
  insert into kutana_chat_auto.used_identity_proofs(id) values(p_proof)
    on conflict do nothing;
  if not found then return false; end if;
  return public.kutana_chat_auto_session(p_digest,p_owner);
end;
$$;
revoke all on function public.kutana_chat_auto_proof_session(uuid,text,text) from public,anon,authenticated;
grant execute on function public.kutana_chat_auto_proof_session(uuid,text,text) to service_role;
