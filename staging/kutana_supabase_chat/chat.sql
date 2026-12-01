-- Draft for the existing KUTANA project. Deploy only after inspecting its live schema.
-- Keep unverified CloudKit identities and listing ownership out of client-controlled rows.
create schema kutana_chat;
revoke all on schema kutana_chat from public, anon, authenticated;

create table kutana_chat.account_links (
  user_id uuid primary key references auth.users(id) on delete cascade,
  cloudkit_user_key text not null unique check (length(cloudkit_user_key) between 1 and 200),
  linked_at timestamptz not null default now()
);
create table kutana_chat.threads (
  id uuid primary key default gen_random_uuid(),
  member_a uuid not null references auth.users(id) on delete cascade,
  member_b uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  check (member_a < member_b),
  unique (member_a, member_b)
);
create index kutana_chat_threads_member_b on kutana_chat.threads (member_b);
create table kutana_chat.messages (
  thread_id uuid not null references kutana_chat.threads(id) on delete cascade,
  id uuid not null,
  sender_id uuid not null references auth.users(id) on delete cascade,
  body text not null check (char_length(btrim(body)) between 1 and 4000 and octet_length(body) <= 16000),
  sent_at timestamptz not null default now(),
  primary key (thread_id, id)
);
create index kutana_chat_messages_order on kutana_chat.messages (thread_id, sent_at desc, id desc);

alter table kutana_chat.account_links enable row level security;
alter table kutana_chat.threads enable row level security;
alter table kutana_chat.messages enable row level security;
-- No client grants or policies here: only explicitly granted RPC access.
-- Supabase service role may manage bindings and threads after validating Apple evidence.
grant usage on schema kutana_chat to service_role;
grant select, insert, update, delete on kutana_chat.account_links to service_role;
grant select, insert on kutana_chat.threads to service_role;

create function public.kutana_chat_send(p_thread_id uuid, p_message_id uuid, p_body text)
returns table (message_id uuid, sender_id uuid, body text, sent_at timestamptz)
language plpgsql security definer set search_path = ''
as $$
declare
  viewer uuid := auth.uid();
begin
  if viewer is null or not exists (
    select 1 from kutana_chat.threads t where t.id = p_thread_id
    and viewer in (t.member_a, t.member_b)
  ) then raise exception using errcode = '42501', message = 'Conversation indisponible'; end if;

  if p_message_id is null or p_body is null or char_length(btrim(p_body)) not between 1 and 4000
     or octet_length(p_body) > 16000
  then raise exception using errcode = '22023', message = 'Message invalide'; end if;

  insert into kutana_chat.messages as m (thread_id, id, sender_id, body)
    values (p_thread_id, p_message_id, viewer, p_body)
    on conflict (thread_id, id) do nothing;
  return query select m.id, m.sender_id, m.body, m.sent_at
    from kutana_chat.messages m
    where m.thread_id = p_thread_id and m.id = p_message_id and m.sender_id = viewer and m.body = p_body;
  if not found then raise exception using errcode = '23505', message = 'Identifiant de message déjà utilisé'; end if;
end;
$$;

create function public.kutana_chat_messages(p_thread_id uuid, p_before timestamptz default null,
  p_before_id uuid default null, p_limit integer default 40)
returns table (message_id uuid, sender_id uuid, body text, sent_at timestamptz)
language plpgsql stable security definer set search_path = ''
as $$
declare viewer uuid := auth.uid();
begin
  if viewer is null or not exists (
    select 1 from kutana_chat.threads t where t.id = p_thread_id
    and viewer in (t.member_a, t.member_b)
  ) then raise exception using errcode = '42501', message = 'Conversation indisponible'; end if;

  if (p_before is null) <> (p_before_id is null)
  then raise exception using errcode = '22023', message = 'Curseur invalide'; end if;

  return query
    select m.id, m.sender_id, m.body, m.sent_at from kutana_chat.messages m
    where m.thread_id = p_thread_id and (p_before is null or (m.sent_at, m.id) < (p_before, p_before_id))
    order by m.sent_at desc, m.id desc limit least(greatest(coalesce(p_limit, 40), 1), 100);
end;
$$;

create function public.kutana_chat_threads(p_limit integer default 40)
returns table (thread_id uuid, peer_id uuid, last_message_at timestamptz)
language sql stable security definer set search_path = ''
as $$
  select t.id, case when t.member_a = auth.uid() then t.member_b else t.member_a end, latest.sent_at
  from kutana_chat.threads t
  join lateral (
    select m.sent_at from kutana_chat.messages m where m.thread_id = t.id
    order by m.sent_at desc, m.id desc limit 1
  ) latest on true
  where auth.uid() in (t.member_a, t.member_b)
  order by latest.sent_at desc, t.id desc
  limit least(greatest(coalesce(p_limit, 40), 1), 100);
$$;
revoke all on function public.kutana_chat_send(uuid, uuid, text) from public, anon;
revoke all on function public.kutana_chat_messages(uuid, timestamptz, uuid, integer) from public, anon;
revoke all on function public.kutana_chat_threads(integer) from public, anon;
grant execute on function public.kutana_chat_send(uuid, uuid, text) to authenticated;
grant execute on function public.kutana_chat_messages(uuid, timestamptz, uuid, integer) to authenticated;
grant execute on function public.kutana_chat_threads(integer) to authenticated;
