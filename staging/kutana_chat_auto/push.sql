create table kutana_alerts.devices (
  token text primary key check (token ~ '^([0-9a-f]{2}){16,128}$'),
  install_hash text not null unique check (install_hash ~ '^[0-9a-f]{64}$'),
  owner_hash text not null check (owner_hash ~ '^[0-9a-f]{64}$'),
  messages boolean not null,
  applications boolean not null,
  renewed_at timestamptz not null default clock_timestamp()
);
create index on kutana_alerts.devices(owner_hash);
create table kutana_alerts.outbox (
  id uuid primary key default gen_random_uuid(),
  event uuid not null references kutana_alerts.events(id) on delete cascade,
  token text not null references kutana_alerts.devices(token) on delete cascade,
  next_at timestamptz not null default clock_timestamp(),
  attempts int not null default 0,
  state text not null default 'pending' check (state in ('pending','accepted','discard')),
  unique(event,token)
);
create index on kutana_alerts.outbox(next_at) where state='pending';
alter table kutana_alerts.devices enable row level security;
alter table kutana_alerts.outbox enable row level security;
revoke all on all tables in schema kutana_alerts from public,anon,authenticated;

create function public.kutana_push_device(p_digest text,p_install_hash text,p_token text,p_messages boolean,p_applications boolean,p_remove boolean)
returns boolean language plpgsql security definer set search_path = '' as $$
declare viewer text;
begin
  if p_install_hash is null or p_install_hash !~ '^[0-9a-f]{64}$' then
    raise exception using errcode='22023',message='Invalid device'; end if;
  if p_remove is true then
    delete from kutana_alerts.devices where install_hash=p_install_hash;
    return true;
  end if;
  select s.owner_hash into viewer from kutana_chat_auto.sessions s where
    s.digest=p_digest and s.until_at>statement_timestamp();
  if viewer is null then raise exception using errcode='28000',message='Invalid session'; end if;
  if p_token is null or p_token !~ '^([0-9a-f]{2}){16,128}$' or p_messages is null or p_applications is null then
    raise exception using errcode='22023',message='Invalid device'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_install_hash,448608));
  if exists(select from kutana_alerts.devices d where d.token=p_token and d.install_hash<>p_install_hash) then
    raise exception using errcode='42501',message='Not available'; end if;
  delete from kutana_alerts.devices d where d.install_hash=p_install_hash and (d.token<>p_token or d.owner_hash<>viewer);
  insert into kutana_alerts.devices(token,install_hash,owner_hash,messages,applications)
  values(p_token,p_install_hash,viewer,p_messages,p_applications)
  on conflict(token) do update set messages=excluded.messages,applications=excluded.applications,renewed_at=clock_timestamp()
  where devices.install_hash=excluded.install_hash and devices.owner_hash=excluded.owner_hash;
  if not found then raise exception using errcode='42501',message='Not available'; end if;
  return true;
end; $$;

create function kutana_alerts.queue_push() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into kutana_alerts.outbox(event,token)
    select new.id,d.token from kutana_alerts.devices d where d.owner_hash=new.owner_hash
      and d.renewed_at > statement_timestamp()-interval '14 days'
      and ((new.kind='message' and d.messages) or (new.kind='quick_application' and d.applications))
    on conflict do nothing;
  return new;
end; $$;
create trigger kutana_queue_apns after insert on kutana_alerts.events
  for each row execute function kutana_alerts.queue_push();

create function public.kutana_claim_push()
returns jsonb language sql security definer set search_path = '' as $$
 with available as (
   select o.id from kutana_alerts.outbox o join kutana_alerts.events e on e.id=o.event
    join kutana_alerts.devices d on d.token=o.token and d.owner_hash=e.owner_hash
    where o.state='pending' and o.attempts<5 and o.next_at<=statement_timestamp()
      and e.read_at is null and e.created_at>=statement_timestamp()-interval '1 hour'
      and d.renewed_at > statement_timestamp()-interval '14 days'
      and ((e.kind='message' and d.messages) or (e.kind='quick_application' and d.applications))
    order by o.next_at limit 12 for update of o skip locked
 ), claimed as (
   update kutana_alerts.outbox o set attempts=o.attempts+1,next_at=statement_timestamp()+interval '60 seconds'
     from available v where o.id=v.id
     returning o.id,o.event,o.token,o.attempts
 )
 select coalesce(jsonb_agg(jsonb_build_object('deliveryId',c.id,'eventId',c.event,'deviceToken',c.token,'kind',e.kind,'attempt',c.attempts)),'[]'::jsonb)
 from claimed c join kutana_alerts.events e on e.id=c.event;
$$;
create function public.kutana_finish_push(p_id uuid,p_attempt int,p_outcome text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare device text;
begin
  if p_outcome not in ('accepted','discard','unregistered','retry') or p_outcome is null then
    raise exception using errcode='22023',message='Invalid outcome'; end if;
  update kutana_alerts.outbox set state=case when p_outcome='unregistered' then 'discard'
       when p_outcome='retry' and attempts<5 then 'pending'
       when p_outcome='retry' then 'discard' else p_outcome end,
     next_at=statement_timestamp()+make_interval(secs=>least(900,30*(1<<least(attempts,5))))
    where id=p_id and attempts=p_attempt and state='pending' returning token into device;
  if device is not null and p_outcome='unregistered' then
    delete from kutana_alerts.devices d where d.token=device
      and d.renewed_at<=statement_timestamp()-interval '30 seconds';
  end if;
  return device is not null;
end; $$;
revoke all on function kutana_alerts.queue_push() from public,anon,authenticated;
revoke all on function public.kutana_push_device(text,text,text,boolean,boolean,boolean),
  public.kutana_claim_push(),public.kutana_finish_push(uuid,int,text) from public,anon,authenticated;
grant execute on function public.kutana_push_device(text,text,text,boolean,boolean,boolean),
  public.kutana_claim_push(),public.kutana_finish_push(uuid,int,text) to service_role;
