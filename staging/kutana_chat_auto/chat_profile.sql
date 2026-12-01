create schema kutana_chat_profile;
revoke all on schema kutana_chat_profile from public, anon, authenticated;
create table kutana_chat_profile.profiles (
  owner_hash text primary key check (owner_hash ~ '^[0-9a-f]{64}$'),
  display_name text not null check (char_length(btrim(display_name)) between 1 and 44
    and display_name !~ '[[:cntrl:]@]' and display_name !~ '^[+0-9(). -]+$'),
  avatar_jpeg bytea check (avatar_jpeg is null or octet_length(avatar_jpeg) between 4 and 14000)
);
alter table kutana_chat_profile.profiles enable row level security;
revoke all on kutana_chat_profile.profiles from public, anon, authenticated;

create function public.kutana_chat_profile_access(p_digest text,p_operation text,p_reference uuid default null,
  p_peer text default null,p_name text default null,p_avatar text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare viewer text; owner_key text; picture bytea;
begin
  select s.owner_hash into viewer from kutana_chat_auto.sessions s
    where s.digest=p_digest and s.until_at>statement_timestamp();
  if viewer is null then raise exception using errcode='28000',message='Invalid session'; end if;
  if p_operation='self' then
    owner_key:=viewer;
  elsif p_operation='hide' then
    delete from kutana_chat_profile.profiles p where p.owner_hash=viewer;
    return '{}'::jsonb;
  elsif p_operation='save' then
    if p_name is null or char_length(btrim(p_name)) not between 1 and 44
      or p_name ~ '[[:cntrl:]@]' or p_name ~ '^[+0-9(). -]+$'
      or (p_avatar is not null and length(p_avatar)>18668) then
      raise exception using errcode='22023',message='Invalid profile';
    end if;
    picture:=decode(p_avatar,'base64');
    if picture is not null and (octet_length(picture) not between 4 and 14000 or
      substring(picture from 1 for 2)<>decode('ffd8','hex') or
      substring(picture from octet_length(picture)-1 for 2)<>decode('ffd9','hex')) then
      raise exception using errcode='22023',message='Invalid photo';
    end if;
    insert into kutana_chat_profile.profiles(owner_hash,display_name,avatar_jpeg) values(viewer,btrim(p_name),picture)
      on conflict(owner_hash) do update set display_name=excluded.display_name,avatar_jpeg=excluded.avatar_jpeg;
    owner_key:=viewer;
  elsif p_operation='listing' then
    -- The service supplies only the owner fingerprint from the exact published Apple listing.
    if p_peer is null or p_peer !~ '^[0-9a-f]{64}$' or p_peer=viewer then
      raise exception using errcode='42501',message='Unavailable';
    end if;
    owner_key:=p_peer;
  elsif p_operation='thread' then
    select case when t.member_a=viewer then t.member_b else t.member_a end into owner_key
      from kutana_chat_auto.threads t where t.id=p_reference and viewer in (t.member_a,t.member_b);
    if owner_key is null then raise exception using errcode='42501',message='Unavailable'; end if;
  else
    raise exception using errcode='22023',message='Invalid operation';
  end if;
  return coalesce((select jsonb_build_object('display_name',p.display_name,
    'avatar_jpeg',replace(encode(p.avatar_jpeg,'base64'),chr(10),'')) from kutana_chat_profile.profiles p
    where p.owner_hash=owner_key),'{}'::jsonb);
end
$$;
revoke all on function public.kutana_chat_profile_access(text,text,uuid,text,text,text) from public,anon,authenticated;
grant execute on function public.kutana_chat_profile_access(text,text,uuid,text,text,text) to service_role;
