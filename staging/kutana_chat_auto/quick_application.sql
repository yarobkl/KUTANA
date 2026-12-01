create schema kutana_quick_apply;
revoke all on schema kutana_quick_apply from public, anon, authenticated;
create table kutana_quick_apply.entries (
  job uuid not null,
  applicant text not null check (applicant ~ '^[0-9a-f]{64}$'),
  recruiter text not null check (recruiter ~ '^[0-9a-f]{64}$' and recruiter<>applicant),
  given_name text not null check (char_length(btrim(given_name)) between 1 and 80 and given_name !~ '[[:cntrl:]]'),
  family_name text not null check (char_length(btrim(family_name)) between 1 and 80 and family_name !~ '[[:cntrl:]]'),
  phone text not null check (phone ~ '^([+])?[0-9]{8,15}$'),
  created_at timestamptz not null default clock_timestamp(),
  primary key (job, applicant)
);
create index on kutana_quick_apply.entries(recruiter,job,created_at desc);
create index on kutana_quick_apply.entries(applicant,created_at desc);
alter table kutana_quick_apply.entries enable row level security;
revoke all on all tables in schema kutana_quick_apply from public, anon, authenticated;

-- Only the gateway calls this RPC, using the system creator resolved from
-- CloudKit's published PublicJob record. Never accept a recipient from iOS.
create function public.kutana_quick_application(p_digest text, p_job uuid, p_recruiter text,
  p_action text, p_given text default null, p_family text default null, p_phone text default null,
  p_before timestamptz default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_account text; inserted boolean;
begin
  select s.owner_hash into v_account from kutana_chat_auto.sessions s
    where s.digest=p_digest and s.until_at>statement_timestamp();
  if v_account is null then raise exception using errcode='28000',message='Invalid session'; end if;
  if p_job is null or p_recruiter is null or p_recruiter !~ '^[0-9a-f]{64}$' then
    raise exception using errcode='22023',message='Invalid application';
  end if;
  if p_action='list' then
    if v_account<>p_recruiter then raise exception using errcode='42501',message='Not available'; end if;
    return coalesce((select jsonb_agg(jsonb_build_object('given_name',q.given_name,'family_name',q.family_name,
      'phone',q.phone,'received_at',q.created_at) order by q.created_at desc) from (
        select e.given_name,e.family_name,e.phone,e.created_at from kutana_quick_apply.entries e
        where e.job=p_job and e.recruiter=v_account and (p_before is null or e.created_at<p_before)
        order by e.created_at desc limit 30
      ) q),'[]'::jsonb);
  elsif p_action<>'send' or p_action is null or p_before is not null or v_account=p_recruiter then
    raise exception using errcode='42501',message='Not available';
  end if;
  if p_given is null or char_length(btrim(p_given)) not between 1 and 80 or p_given ~ '[[:cntrl:]]'
     or p_family is null or char_length(btrim(p_family)) not between 1 and 80 or p_family ~ '[[:cntrl:]]'
     or p_phone is null or p_phone !~ '^([+])?[0-9]{8,15}$' then
    raise exception using errcode='22023',message='Invalid application';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(v_account,447226));
  if exists(select 1 from kutana_quick_apply.entries e where e.job=p_job and e.applicant=v_account) then
    return jsonb_build_object('submitted',true,'already_submitted',true);
  end if;
  if (select count(*) from kutana_quick_apply.entries e where e.applicant=v_account
      and e.created_at>statement_timestamp()-interval '10 minutes')>=10 then
    raise exception using errcode='54000',message='Too many applications';
  end if;
  insert into kutana_quick_apply.entries(job,applicant,recruiter,given_name,family_name,phone)
    values(p_job,v_account,p_recruiter,btrim(p_given),btrim(p_family),p_phone)
    on conflict(job,applicant) do nothing returning true into inserted;
  return jsonb_build_object('submitted',true,'already_submitted',coalesce(not inserted,true));
end;
$$;
revoke all on function public.kutana_quick_application(text,uuid,text,text,text,text,text,timestamptz) from public,anon,authenticated;
grant execute on function public.kutana_quick_application(text,uuid,text,text,text,text,text,timestamptz) to service_role;
