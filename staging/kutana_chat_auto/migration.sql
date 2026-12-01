-- Parallel private chat storage; leaves the build 44 tables and permissions untouched.
create schema kutana_chat_auto;
revoke all on schema kutana_chat_auto from public, anon, authenticated;

create table kutana_chat_auto.sessions (
  digest text primary key check (digest ~ '^[0-9a-f]{64}$'),
  owner_hash text not null check (owner_hash ~ '^[0-9a-f]{64}$'),
  until_at timestamptz not null default (clock_timestamp() + interval '15 minutes')
);
create index on kutana_chat_auto.sessions (until_at);

create table kutana_chat_auto.threads (
  id uuid primary key default gen_random_uuid(),
  member_a text not null check (member_a ~ '^[0-9a-f]{64}$'),
  member_b text not null check (member_b ~ '^[0-9a-f]{64}$'),
  label text,
  check (member_a < member_b),
  unique (member_a, member_b)
);
create index on kutana_chat_auto.threads(member_b);

create table kutana_chat_auto.messages (
  thread_id uuid not null references kutana_chat_auto.threads(id) on delete cascade,
  id uuid not null,
  sender text not null check (sender ~ '^[0-9a-f]{64}$'),
  body text not null check (char_length(btrim(body)) between 1 and 4000 and octet_length(body) <= 16000),
  sent_at timestamptz not null default clock_timestamp(),
  primary key(thread_id,id)
);
create index on kutana_chat_auto.messages(thread_id,sent_at desc,id desc);
create index on kutana_chat_auto.messages(sender,sent_at desc);

alter table kutana_chat_auto.sessions enable row level security;
alter table kutana_chat_auto.threads enable row level security;
alter table kutana_chat_auto.messages enable row level security;

create function public.kutana_chat_auto_session(p_digest text,p_owner text)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if p_digest is null or p_digest !~ '^[0-9a-f]{64}$' or p_owner is null or p_owner !~ '^[0-9a-f]{64}$' then
    raise exception using errcode='22023',message='Invalid session';
  end if;
  delete from kutana_chat_auto.sessions where digest in (
    select digest from kutana_chat_auto.sessions where until_at <= statement_timestamp() order by until_at limit 64
  );
  insert into kutana_chat_auto.sessions(digest,owner_hash) values(p_digest,p_owner);
  return true;
end;
$$;

create function public.kutana_chat_auto_access(p_digest text,p_action text,p_reference uuid default null,
  p_peer text default null,p_id uuid default null,p_body text default null,p_label text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare viewer text; thread uuid; item jsonb;
begin
  select s.owner_hash into viewer from kutana_chat_auto.sessions s
    where s.digest=p_digest and s.until_at>statement_timestamp();
  if viewer is null then raise exception using errcode='28000',message='Invalid session'; end if;

  if p_action='validate' then
    return 'true'::jsonb;
  elsif p_action='inbox' then
    return coalesce((select jsonb_agg(q.payload order by q.sent_at desc)
      from (select jsonb_build_object('thread_id',t.id,'last_message_at',m.sent_at,'title',t.label) as payload,m.sent_at
        from kutana_chat_auto.threads t cross join lateral
          (select sent_at from kutana_chat_auto.messages where thread_id=t.id order by sent_at desc,id desc limit 1) m
        where viewer in (t.member_a,t.member_b) order by m.sent_at desc,t.id desc limit 50) q),'[]'::jsonb);
  elsif p_action in ('open_listing','send_listing') then
    if p_peer is null or p_peer !~ '^[0-9a-f]{64}$' or viewer=p_peer then
      raise exception using errcode='42501',message='Invalid contact';
    end if;
    if p_action='send_listing' then
      if p_id is null or p_body is null or char_length(btrim(p_body)) not between 1 and 4000 or octet_length(p_body)>16000 then
        raise exception using errcode='22023',message='Invalid message';
      end if;
      insert into kutana_chat_auto.threads(member_a,member_b,label)
        values(least(viewer,p_peer),greatest(viewer,p_peer),left(p_label,80)) on conflict(member_a,member_b) do nothing;
    end if;
    select t.id into thread from kutana_chat_auto.threads t
      where t.member_a=least(viewer,p_peer) and t.member_b=greatest(viewer,p_peer);
    if p_action='open_listing' then return jsonb_build_object('thread_id',thread); end if;
  elsif p_action in ('messages','send') then
    select t.id into thread from kutana_chat_auto.threads t
      where t.id=p_reference and viewer in (t.member_a,t.member_b);
    if thread is null then raise exception using errcode='42501',message='Invalid contact'; end if;
  else
    raise exception using errcode='22023',message='Invalid action';
  end if;

  if p_action='messages' then
    return coalesce((select jsonb_agg(q.payload order by q.sent_at desc,q.id desc) from (
      select m.id,m.sent_at,jsonb_build_object('id',m.id,'mine',m.sender=viewer,'body',m.body,
        'sent_at',m.sent_at,'thread_id',m.thread_id) as payload
      from kutana_chat_auto.messages m where m.thread_id=thread order by m.sent_at desc,m.id desc limit 100
    ) q),'[]'::jsonb);
  end if;

  if p_id is null or p_body is null or char_length(btrim(p_body)) not between 1 and 4000 or octet_length(p_body)>16000 then
    raise exception using errcode='22023',message='Invalid message';
  end if;
  -- Serialize this sender's budget without delaying unrelated senders.
  perform pg_advisory_xact_lock(hashtextextended(viewer,441445));
  select jsonb_build_object('id',m.id,'mine',true,'body',m.body,'sent_at',m.sent_at,'thread_id',m.thread_id)
    into item from kutana_chat_auto.messages m where m.thread_id=thread and m.id=p_id and m.sender=viewer and m.body=p_body;
  if item is not null then return item; end if;
  if (select count(*) from kutana_chat_auto.messages where sender=viewer and sent_at>statement_timestamp()-interval '1 minute')>=12 then
    raise exception using errcode='54000',message='Message rate limit';
  end if;
  insert into kutana_chat_auto.messages as m(thread_id,id,sender,body) values(thread,p_id,viewer,p_body)
    on conflict(thread_id,id) do nothing
    returning jsonb_build_object('id',m.id,'mine',true,'body',m.body,'sent_at',m.sent_at,'thread_id',m.thread_id) into item;
  if item is null then raise exception using errcode='23505',message='Invalid message receipt'; end if;
  return item;
end;
$$;

revoke all on function public.kutana_chat_auto_session(text,text) from public,anon,authenticated;
revoke all on function public.kutana_chat_auto_access(text,text,uuid,text,uuid,text,text) from public,anon,authenticated;
grant execute on function public.kutana_chat_auto_session(text,text) to service_role;
grant execute on function public.kutana_chat_auto_access(text,text,uuid,text,uuid,text,text) to service_role;
