create schema kutana_alerts;
revoke all on schema kutana_alerts from public, anon, authenticated;
create table kutana_alerts.events (
  id uuid primary key default gen_random_uuid(),
  owner_hash text not null check (owner_hash ~ '^[0-9a-f]{64}$'),
  kind text not null check (kind in ('message','quick_application')),
  destination uuid not null,
  source uuid,
  applicant_hash text,
  created_at timestamptz not null default clock_timestamp(),
  read_at timestamptz,
  check ((kind='message' and source is not null and applicant_hash is null)
      or (kind='quick_application' and source is null and applicant_hash ~ '^[0-9a-f]{64}$' and applicant_hash is not null))
);
create index on kutana_alerts.events(owner_hash,created_at desc,id);
alter table kutana_alerts.events enable row level security;
revoke all on all tables in schema kutana_alerts from public, anon, authenticated;

create function kutana_alerts.on_message() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into kutana_alerts.events(owner_hash,kind,destination,source,created_at)
  select case when t.member_a=new.sender then t.member_b else t.member_a end,
         'message',new.thread_id,new.id,new.sent_at
  from kutana_chat_auto.threads t where t.id=new.thread_id and new.sender in (t.member_a,t.member_b);
  return new;
end; $$;
create function kutana_alerts.on_application() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into kutana_alerts.events(owner_hash,kind,destination,applicant_hash,created_at)
  values(new.recruiter,'quick_application',new.job,new.applicant,new.created_at);
  return new;
end; $$;
revoke all on function kutana_alerts.on_message(),kutana_alerts.on_application() from public,anon,authenticated;
create trigger kutana_message_alert after insert on kutana_chat_auto.messages
for each row execute function kutana_alerts.on_message();
create trigger kutana_application_alert after insert on kutana_quick_apply.entries
for each row execute function kutana_alerts.on_application();

create function public.kutana_alert_access(p_digest text,p_action text,p_id uuid default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare viewer text; event kutana_alerts.events%rowtype; payload jsonb;
begin
  select s.owner_hash into viewer from kutana_chat_auto.sessions s
   where s.digest=p_digest and s.until_at>statement_timestamp();
  if viewer is null then raise exception using errcode='28000',message='Invalid session'; end if;
  if p_action='list' and p_id is null then
    return jsonb_build_object('unread_count',(select count(*) from kutana_alerts.events e
      where e.owner_hash=viewer and e.read_at is null and e.created_at>=statement_timestamp()-interval '30 days'),
    'events',coalesce((select jsonb_agg(jsonb_build_object('id',q.id,'kind',q.kind,'created_at',q.created_at,'read',q.read_at is not null) order by q.created_at desc,q.id)
      from (select e.id,e.kind,e.created_at,e.read_at from kutana_alerts.events e
        where e.owner_hash=viewer and e.created_at>=statement_timestamp()-interval '30 days'
        order by e.created_at desc,e.id limit 100) q),'[]'::jsonb));
  end if;
  if p_id is null or p_action is distinct from 'open' then
    raise exception using errcode='22023',message='Invalid alert';
  end if;
  select e.* into event from kutana_alerts.events e
   where e.id=p_id and e.owner_hash=viewer and e.created_at>=statement_timestamp()-interval '30 days';
  if not found then raise exception using errcode='42501',message='Not available'; end if;
  if event.kind='message' then
    select jsonb_build_object('kind',event.kind,'destination',t.id,'title',t.label)
    into payload from kutana_chat_auto.threads t join kutana_chat_auto.messages m
    on m.thread_id=t.id and m.id=event.source
    where t.id=event.destination and viewer in (t.member_a,t.member_b) and m.sender<>viewer;
  else
    select jsonb_build_object('kind',event.kind,'destination',e.job,
      'candidate',jsonb_build_object('given_name',e.given_name,'family_name',e.family_name,'phone',e.phone))
    into payload from kutana_quick_apply.entries e
    where e.job=event.destination and e.recruiter=viewer and e.applicant=event.applicant_hash;
  end if;
  if payload is null then raise exception using errcode='42501',message='Not available'; end if;
  update kutana_alerts.events e set read_at=statement_timestamp()
    where e.id=p_id and e.owner_hash=viewer and e.read_at is null;
  return payload;
end; $$;
revoke all on function public.kutana_alert_access(text,text,uuid) from public,anon,authenticated;
grant execute on function public.kutana_alert_access(text,text,uuid) to service_role;
