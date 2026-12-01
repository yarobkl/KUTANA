\set ON_ERROR_STOP true
\ir engagement.sql
begin;
do $$
declare
  a text := repeat('a',64);
  ta text := repeat('d',64);
  tb text := repeat('e',64);
  tc text := repeat('f',64);
  item uuid := '00000000-0000-4000-8000-000000000054';
  result jsonb;
begin
  perform public.kutana_chat_auto_session(ta,a);
  perform public.kutana_chat_auto_session(tb,repeat('b',64));
  perform public.kutana_chat_auto_session(tc,repeat('c',64));
  perform public.kutana_publication_engagement('listing',item,'view',ta,a);
  perform public.kutana_publication_engagement('listing',item,'view',tb,a);
  perform public.kutana_publication_engagement('listing',item,'view',tb,a);
  result := public.kutana_publication_engagement('listing',item,'view',tc,a);
  if result->>'views' <> '2' then raise exception 'Views must count distinct non-owners'; end if;
  perform public.kutana_publication_engagement('listing',item,'favorite',tb,a,true);
  perform public.kutana_publication_engagement('listing',item,'favorite',tb,a,true);
  result := public.kutana_publication_engagement('listing',item,'stats',tc,a);
  if result->>'favorites' <> '1' or result->>'is_favorite' <> 'false' then
    raise exception 'Duplicate favorite or wrong account state';
  end if;
  result := public.kutana_publication_engagement('listing',item,'favorite',tb,a,false);
  if result->>'favorites' <> '0' then raise exception 'Unfavorite was not reflected'; end if;
  result := public.kutana_publication_engagement('listing',item,'favorite',tb,a,false);
  if result->>'favorites' <> '0' then raise exception 'Repeated unfavorite changed count'; end if;
  result := public.kutana_publication_engagement('job',item,'stats',null,a);
  if result <> '{"views":0,"favorites":0,"is_favorite":null}'::jsonb then
    raise exception 'Guest must see totals only, with job and listing entirely separate';
  end if;
  begin
    perform public.kutana_publication_engagement('listing',item,'view',null,a);
    raise exception 'Unauthenticated view was accepted';
  exception when invalid_authorization_specification then null;
  end;
  if has_function_privilege('anon','public.kutana_publication_engagement(text,uuid,text,text,text,boolean)','EXECUTE') OR
     has_function_privilege('authenticated','public.kutana_publication_engagement(text,uuid,text,text,text,boolean)','EXECUTE') OR
     not has_function_privilege('service_role','public.kutana_publication_engagement(text,uuid,text,text,text,boolean)','EXECUTE') OR
     has_schema_privilege('anon','kutana_engagement','USAGE') then
    raise exception 'Private gateway grants are incorrect';
  end if;
end;
$$;
rollback;
