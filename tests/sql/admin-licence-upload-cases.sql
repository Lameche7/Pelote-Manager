-- Execute only against the synthetic PostgreSQL fixture.
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);

-- A missing object must not replace the existing document.
do $$
begin
  begin
    perform public.admin_attach_licence_document(
      '00000000-0000-0000-0000-000000000100',
      'requests/00000000-0000-0000-0000-000000000002/00000000-0000-0000-0000-000000000100/admin-11111111-1111-4111-8111-111111111111',
      'missing.pdf','application/pdf');
    raise exception 'Missing object accepted';
  exception when invalid_parameter_value then null;
  end;
  if (select document_path from public.licence_requests where id='00000000-0000-0000-0000-000000000100') is distinct from 'old-document' then
    raise exception 'Old document lost';
  end if;
end $$;

-- Admin can upload an object for their club, but cannot upload for another club.
insert into storage.objects values (
 'licence-documents',
 'requests/00000000-0000-0000-0000-000000000002/00000000-0000-0000-0000-000000000100/admin-22222222-2222-4222-8222-222222222222',
 auth.uid()::text,'{"mimetype":"application/pdf"}'
);
do $$
begin
  begin
    insert into storage.objects values (
      'licence-documents',
      'requests/00000000-0000-0000-0000-000000000002/00000000-0000-0000-0000-000000000200/admin-33333333-3333-4333-8333-333333333333',
      auth.uid()::text,'{"mimetype":"application/pdf"}');
    raise exception 'Cross-club upload accepted';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.admin_attach_licence_document(
      '00000000-0000-0000-0000-000000000200','invalid','x.pdf','application/pdf');
    raise exception 'Cross-club RPC accepted';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.admin_attach_licence_document(
      '00000000-0000-0000-0000-000000000300','invalid','x.pdf','application/pdf');
    raise exception 'Approved request accepted';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'Cette demande ne peut plus être modifiée' then raise; end if;
  end;
end $$;

select public.admin_attach_licence_document(
 '00000000-0000-0000-0000-000000000100',
 'requests/00000000-0000-0000-0000-000000000002/00000000-0000-0000-0000-000000000100/admin-22222222-2222-4222-8222-222222222222',
 'replacement.pdf','application/pdf'
);
reset role;
do $$
begin
  if not exists (select 1 from public.licence_requests where id='00000000-0000-0000-0000-000000000100' and status='ready_for_review' and document_original_name='replacement.pdf') then
    raise exception 'Replacement did not update request';
  end if;
  if (select count(*) from public.payments where licence_request_id='00000000-0000-0000-0000-000000000100' and status='paid') <> 1 then
    raise exception 'Existing payment changed';
  end if;
  if has_function_privilege('anon','public.admin_attach_licence_document(uuid,text,text,text)','execute') then
    raise exception 'Anonymous execution permitted';
  end if;
end $$;

-- Player may still upload their own normal document, but not admin objects.
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
do $$
declare affected integer;
begin
  begin
    perform public.admin_attach_licence_document(
      '00000000-0000-0000-0000-000000000100','invalid','x.pdf','application/pdf');
    raise exception 'Player invoked admin RPC';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into storage.objects values (
      'licence-documents',
      'requests/00000000-0000-0000-0000-000000000002/00000000-0000-0000-0000-000000000100/admin-44444444-4444-4444-8444-444444444444',
      auth.uid()::text,'{"mimetype":"application/pdf"}');
    raise exception 'Player created admin object';
  exception when insufficient_privilege then null;
  end;
  update storage.objects set metadata='{"mimetype":"image/png"}' where name like '%/admin-22222222-2222-4222-8222-222222222222';
  get diagnostics affected = row_count;
  if affected <> 0 then raise exception 'Player modified admin object'; end if;
  delete from storage.objects where name like '%/admin-22222222-2222-4222-8222-222222222222';
  get diagnostics affected = row_count;
  if affected <> 0 then raise exception 'Player deleted admin object'; end if;
end $$;
insert into storage.objects values (
 'licence-documents',
 'requests/00000000-0000-0000-0000-000000000002/00000000-0000-0000-0000-000000000200/document',
 auth.uid()::text,'{"mimetype":"application/pdf"}'
);
reset role;
select 'Licence document security tests passed' as result;
