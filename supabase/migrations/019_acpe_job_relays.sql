-- Only a controlled publisher can write, never a recruiter/client session.
-- This is a redirect directory, not an internally hosted recruitment listing.
begin;
create table public.job_relays (
    reference text primary key check (reference ~ '^JOB[0-9]{9}$'),
    source text not null default 'ACPE' check (source = 'ACPE'),
    source_url text not null unique check (source_url ~ '^https://www[.]acpe[.]cg/(public/)?details-offre-emplois/[0-9]+$'),
    title text not null check (char_length(btrim(title)) between 5 and 160),
    company text not null check (char_length(btrim(company)) between 2 and 120),
    city text not null check (char_length(btrim(city)) between 2 and 80),
    contract_type text not null check (contract_type in ('CDI', 'CDD', 'Stage', 'Autre')),
    closes_on date not null,
    checked_at timestamptz not null default now(),
    published boolean not null default false
);
alter table public.job_relays enable row level security;
revoke all on public.job_relays from public, anon, authenticated;
grant select on public.job_relays to anon, authenticated;
grant select, insert, update, delete on public.job_relays to service_role;
create policy "Public can read only current published relays" on public.job_relays
    for select to anon, authenticated
    using (published and closes_on >= (now() at time zone 'Africa/Brazzaville')::date);
create index job_relays_closing_idx on public.job_relays (closes_on, reference) where published;
commit;
