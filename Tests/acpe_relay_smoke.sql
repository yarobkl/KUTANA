-- Run only against an isolated Postgres instance with migration 019 applied.
begin;
insert into public.job_relays
  (reference, source_url, title, company, city, contract_type, closes_on, published)
values
 ('JOB999900001','https://www.acpe.cg/details-offre-emplois/999900001','Essai actif','QA','Brazzaville','CDD',(now() at time zone 'Africa/Brazzaville')::date,true),
 ('JOB999900002','https://www.acpe.cg/details-offre-emplois/999900002','Essai expiré','QA','Brazzaville','CDD',(now() at time zone 'Africa/Brazzaville')::date-1,true),
 ('JOB999900003','https://www.acpe.cg/details-offre-emplois/999900003','Essai masqué','QA','Brazzaville','CDD',(now() at time zone 'Africa/Brazzaville')::date,false);
set local role anon;
do $$
begin
  if (select count(*) from public.job_relays where reference like 'JOB99990000%') <> 1
  then raise exception 'Expected only the active published relay'; end if;
  if has_table_privilege('public.job_relays','INSERT')
  then raise exception 'Anonymous users can write'; end if;
end $$;
reset role;
update public.job_relays set published=false where reference='JOB999900001';
set local role authenticated;
do $$
begin
  if exists(select from public.job_relays where reference like 'JOB99990000%')
  then raise exception 'Withdrawn relay still visible'; end if;
  if has_table_privilege('public.job_relays','UPDATE')
  then raise exception 'App users can modify relays'; end if;
end $$;
rollback;
