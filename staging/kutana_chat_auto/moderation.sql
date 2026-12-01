-- Additive, private moderation intake. Apply after private chat tables.
-- No observer/client read policy and no routing, sanctions or public removals.
begin;

create table kutana_chat_auto.moderation_reports (
  reporter text not null check (reporter ~ '^[0-9a-f]{64}$'),
  id uuid not null,
  kind text not null check (kind in ('appProblem','job','listing','conversation')),
  reference uuid,
  target_owner text check (target_owner ~ '^[0-9a-f]{64}$'),
  reason text not null check (reason in ('misleading','abuse','prohibited','technical','other')),
  details text not null check (char_length(details)<=2000 and octet_length(details)<=12000),
  received_at timestamptz not null default clock_timestamp(),
  primary key(reporter,id),
  check (case when kind='appProblem' then
      reference is null and target_owner is null and reason in ('technical','other') and details<>''
    else reference is not null and target_owner is not null and reason<>'technical' end)
);

alter table kutana_chat_auto.moderation_reports enable row level security;
revoke all on table kutana_chat_auto.moderation_reports from public,anon,authenticated,service_role;
create index moderation_report_reporter_time on kutana_chat_auto.moderation_reports(reporter,received_at desc);
create index moderation_report_received_time on kutana_chat_auto.moderation_reports(received_at,id);

create function public.kutana_moderation_submit(
  p_digest text,p_id uuid,p_kind text,p_reference uuid,p_target_owner text,p_reason text,p_details text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare viewer text; verified_target text; existing kutana_chat_auto.moderation_reports%rowtype;
begin
  select s.owner_hash into viewer from kutana_chat_auto.sessions s
    where s.digest=p_digest and s.until_at>statement_timestamp();
  if viewer is null then raise exception using errcode='28000',message='Invalid session'; end if;

  if p_id is null or p_kind is null or p_kind not in ('appProblem','job','listing','conversation')
    or p_reason is null or p_reason not in ('misleading','abuse','prohibited','technical','other')
    or p_details is null or char_length(p_details)>2000 or octet_length(p_details)>12000
    or (p_kind='appProblem' and (p_reference is not null or p_target_owner is not null
      or p_reason not in ('technical','other') or btrim(p_details)=''))
    or (p_kind<>'appProblem' and (p_reference is null or p_reason='technical'))
    or (p_kind='conversation' and p_target_owner is not null)
    then raise exception using errcode='22023',message='Invalid report'; end if;

  -- One reporter's business limits, retries and writes are serialized.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(viewer,441449));
  select * into existing from kutana_chat_auto.moderation_reports m
    where m.reporter=viewer and m.id=p_id;
  if found then
    if existing.kind=p_kind and existing.reference is not distinct from p_reference
      and existing.reason=p_reason and existing.details=p_details
      then return jsonb_build_object('id',p_id); end if;
    raise exception using errcode='23505',message='Report receipt conflict';
  end if;

  if p_kind='conversation' then
    select case when t.member_a=viewer then t.member_b else t.member_a end
      into verified_target from kutana_chat_auto.threads t where t.id=p_reference and viewer in (t.member_a,t.member_b);
  elsif p_kind in ('job','listing') then
    verified_target:=p_target_owner; -- only backend service role can supply CloudKit metadata
  end if;
  if p_kind<>'appProblem' and (verified_target is null or verified_target !~ '^[0-9a-f]{64}$') then
    raise exception using errcode='42501',message='Unknown report target';
  end if;
  if (select count(*) from kutana_chat_auto.moderation_reports m
    where m.reporter=viewer and m.received_at>statement_timestamp()-interval '1 hour')>=8 then
    raise exception using errcode='54000',message='Report rate limit';
  end if;

  insert into kutana_chat_auto.moderation_reports(reporter,id,kind,reference,target_owner,reason,details)
    values(viewer,p_id,p_kind,p_reference,verified_target,p_reason,p_details);
  return jsonb_build_object('id',p_id);
end;
$$;

revoke all on function public.kutana_moderation_submit(text,uuid,text,uuid,text,text,text)
  from public,anon,authenticated;
grant execute on function public.kutana_moderation_submit(text,uuid,text,uuid,text,text,text)
  to service_role;
commit;
