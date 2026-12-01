-- Only the gateway may call these after real Supabase JWT verification and
-- authenticated CloudKit record lookup. Never put service_role in the app.
create table kutana_chat.proof_challenges (
  user_id uuid primary key references auth.users(id) on delete cascade,
  id uuid not null unique,
  expires_at timestamptz not null
);
alter table kutana_chat.proof_challenges enable row level security;

create function public.kutana_chat_issue_proof(p_user uuid)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare challenge uuid := gen_random_uuid();
begin
  insert into kutana_chat.proof_challenges(user_id,id,expires_at)
  values (p_user,challenge,clock_timestamp() + interval '3 minutes')
  on conflict (user_id) do update set id=excluded.id,expires_at=excluded.expires_at;
  return challenge;
end;
$$;

create function public.kutana_chat_bind_proof(p_user uuid,p_challenge uuid,p_cloudkit_hash text)
returns boolean language plpgsql security definer set search_path = ''
as $$
begin
  if p_cloudkit_hash is null or p_cloudkit_hash !~ '^[a-f0-9]{64}$' then return false; end if;
  delete from kutana_chat.proof_challenges
  where user_id=p_user and id=p_challenge and expires_at > clock_timestamp();
  if not found then return false; end if;
  insert into kutana_chat.account_links(user_id,cloudkit_user_key) values(p_user,p_cloudkit_hash)
    on conflict do nothing;
  return exists(select 1 from kutana_chat.account_links a
    where a.user_id=p_user and a.cloudkit_user_key=p_cloudkit_hash);
end;
$$;

create function public.kutana_chat_start_verified(p_user uuid,p_peer_hash text,p_id uuid,p_body text)
returns table (thread_id uuid,message_id uuid,sender_id uuid,body text,sent_at timestamptz)
language plpgsql security definer set search_path = ''
as $$
declare peer uuid; thread uuid;
begin
  if p_user is null or p_peer_hash is null or p_peer_hash !~ '^[a-f0-9]{64}$' or
     not exists(select 1 from kutana_chat.account_links a where a.user_id=p_user)
  then raise exception using errcode='42501',message='Conversation indisponible'; end if;

  select a.user_id into peer from kutana_chat.account_links a where a.cloudkit_user_key=p_peer_hash;
  if peer is null or peer=p_user
  then raise exception using errcode='42501',message='Conversation indisponible'; end if;

  if p_id is null or p_body is null or char_length(btrim(p_body)) not between 1 and 4000
     or octet_length(p_body) > 16000
  then raise exception using errcode='22023',message='Message invalide'; end if;

  insert into kutana_chat.threads as t(member_a,member_b)
    values (least(p_user,peer),greatest(p_user,peer)) on conflict on constraint threads_member_a_member_b_key do nothing;
  select t.id into strict thread from kutana_chat.threads t
    where t.member_a=least(p_user,peer) and t.member_b=greatest(p_user,peer);
  insert into kutana_chat.messages as m(thread_id,id,sender_id,body) values(thread,p_id,p_user,p_body)
    on conflict on constraint messages_pkey do nothing;
  return query select m.thread_id,m.id,m.sender_id,m.body,m.sent_at from kutana_chat.messages m
    where m.thread_id=thread and m.id=p_id and m.sender_id=p_user and m.body=p_body;
  if not found then raise exception using errcode='23505',message='Identifiant de message déjà utilisé'; end if;
end;
$$;

revoke all on function public.kutana_chat_issue_proof(uuid) from public,anon,authenticated;
revoke all on function public.kutana_chat_bind_proof(uuid,uuid,text) from public,anon,authenticated;
revoke all on function public.kutana_chat_start_verified(uuid,text,uuid,text) from public,anon,authenticated;
grant execute on function public.kutana_chat_issue_proof(uuid) to service_role;
grant execute on function public.kutana_chat_bind_proof(uuid,uuid,text) to service_role;
grant execute on function public.kutana_chat_start_verified(uuid,text,uuid,text) to service_role;
