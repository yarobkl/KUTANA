-- Additive. Existing chat and catalogue data remain untouched.
create schema kutana_engagement;
revoke all on schema kutana_engagement from public, anon, authenticated;
create table kutana_engagement.views (
  kind text not null check (kind in ('job','listing')),
  publication uuid not null,
  viewer text not null check (viewer ~ '^[0-9a-f]{64}$'),
  primary key (kind, publication, viewer)
);
create table kutana_engagement.favorites (like kutana_engagement.views including all);
alter table kutana_engagement.views enable row level security;
alter table kutana_engagement.favorites enable row level security;
revoke all on all tables in schema kutana_engagement from public, anon, authenticated;

-- Only the gateway can call this function. p_owner is the fingerprint of
-- CloudKit's system creator returned by an exact public-record lookup.
create function public.kutana_publication_engagement(p_kind text, p_reference uuid,
  p_action text, p_digest text default null, p_owner text default null, p_favorite boolean default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_account text;
begin
  if p_kind is null or p_kind not in ('job','listing') or p_reference is null
     or p_action is null or p_action not in ('stats','view','favorite')
     or p_owner is null or p_owner !~ '^[0-9a-f]{64}$'
     or ((p_action = 'favorite') <> (p_favorite is not null)) then
    raise exception using errcode='22023', message='Invalid engagement request';
  end if;
  if p_digest is not null then
    select s.owner_hash into v_account from kutana_chat_auto.sessions s
      where s.digest=p_digest and s.until_at>statement_timestamp();
  end if;
  if (p_digest is not null or p_action <> 'stats') and v_account is null then
    raise exception using errcode='28000',message='Invalid session';
  end if;
  if p_action='view' and v_account<>p_owner then
    insert into kutana_engagement.views values(p_kind,p_reference,v_account) on conflict do nothing;
  elsif p_action='favorite' then
    -- Serialize sets/removals from the same account, never other accounts.
    perform pg_advisory_xact_lock(hashtextextended(p_kind || p_reference::text || v_account,447222));
    if p_favorite then
      insert into kutana_engagement.favorites values(p_kind,p_reference,v_account) on conflict do nothing;
    else
      delete from kutana_engagement.favorites f where f.kind=p_kind and f.publication=p_reference and f.viewer=v_account;
    end if;
  end if;
  return jsonb_build_object(
    'views',(select count(*) from kutana_engagement.views v where v.kind=p_kind and v.publication=p_reference),
    'favorites',(select count(*) from kutana_engagement.favorites f where f.kind=p_kind and f.publication=p_reference),
    'is_favorite',case when v_account is null then null else exists(select 1 from kutana_engagement.favorites f
      where f.kind=p_kind and f.publication=p_reference and f.viewer=v_account) end);
end;
$$;
revoke all on function public.kutana_publication_engagement(text,uuid,text,text,text,boolean) from public, anon, authenticated;
grant execute on function public.kutana_publication_engagement(text,uuid,text,text,text,boolean) to service_role;
