-- Ephemeral database only; envelope placeholders are not actual tokens.
begin;
set local role service_role;
do $check$
declare
  a uuid := '00000000-0000-0000-0000-000000000001';
  b uuid := '00000000-0000-0000-0000-000000000002';
  ref_a uuid := gen_random_uuid();
  ref_b uuid := gen_random_uuid();
  claim_a uuid := gen_random_uuid();
  claim_b uuid := gen_random_uuid();
  nonce text := repeat('A',16);
  envelope text := repeat('A',32);
begin
  insert into pilotoki_payment_private.helloasso_connections
    (club_id, environment, organization_slug, credential_ref)
  values (a,'sandbox','ci-a',ref_a), (b,'sandbox','ci-b',ref_b);
  insert into pilotoki_payment_private.helloasso_credentials
    (credential_ref,key_version,nonce,ciphertext,access_expires_at,refresh_expires_at)
  values
    (ref_a,'ci-v1',nonce,envelope,now()+interval '10 minutes',now()+interval '1 day'),
    (ref_b,'ci-v1',nonce,envelope,now()-interval '2 hours',now()-interval '1 hour');

  if pilotoki_payment_private.claim_helloasso_refresh(ref_b,1,claim_b) then
    raise exception 'Expired refresh token accepted';
  end if;
  if not pilotoki_payment_private.claim_helloasso_refresh(ref_a,1,claim_a) then
    raise exception 'Valid claim rejected';
  end if;
  if pilotoki_payment_private.claim_helloasso_refresh(ref_a,1,claim_b) then
    raise exception 'Second claim accepted';
  end if;
  if pilotoki_payment_private.complete_helloasso_refresh(
    ref_a,1,claim_b,'ci-v2',nonce,envelope,now()+interval '30 minutes',now()+interval '2 days'
  ) then raise exception 'Foreign claim completed'; end if;
  if pilotoki_payment_private.complete_helloasso_refresh(
    ref_a,1,claim_a,'ci-v2',nonce,envelope,now()-interval '1 minute',now()+interval '2 days'
  ) then raise exception 'Expired replacement accepted'; end if;
  if not pilotoki_payment_private.complete_helloasso_refresh(
    ref_a,1,claim_a,'ci-v2',nonce,envelope,now()+interval '30 minutes',now()+interval '2 days'
  ) then raise exception 'Valid rotation rejected'; end if;
  if pilotoki_payment_private.claim_helloasso_refresh(ref_a,1,claim_b) then
    raise exception 'Stale revision accepted';
  end if;
  if pilotoki_payment_private.complete_helloasso_refresh(
    ref_a,1,claim_a,'ci-v1',nonce,envelope,now()+interval '30 minutes',now()+interval '2 days'
  ) then raise exception 'Old worker overwrote replacement'; end if;
  if not exists (
    select 1 from pilotoki_payment_private.helloasso_credentials
    where credential_ref=ref_a and revision=2 and key_version='ci-v2'
      and refresh_claim is null and refresh_started_at is null
  ) then raise exception 'Rotation not atomic'; end if;
  if not pilotoki_payment_private.claim_helloasso_refresh(ref_a,2,claim_b) then
    raise exception 'Second valid rotation rejected';
  end if;
  if pilotoki_payment_private.fail_helloasso_refresh(ref_a,2,claim_a) then
    raise exception 'Foreign worker invalidated current authorization';
  end if;
  if not pilotoki_payment_private.fail_helloasso_refresh(ref_a,2,claim_b) then
    raise exception 'Failure not recorded';
  end if;
  if pilotoki_payment_private.claim_helloasso_refresh(ref_a,3,claim_a) then
    raise exception 'Ambiguous token reused after failure';
  end if;
  update pilotoki_payment_private.helloasso_credentials
    set reconnect_required=false where credential_ref=ref_a;
  update pilotoki_payment_private.helloasso_connections
    set disconnected_at=now() where credential_ref=ref_a;
  if pilotoki_payment_private.claim_helloasso_refresh(ref_a,3,claim_a) then
    raise exception 'Disconnected authorization renewed';
  end if;
end;
$check$;
rollback;
begin;
set local role service_role;

-- Exercise the periodic selector across clubs and environments.
do $check$
declare
  a uuid := '00000000-0000-0000-0000-000000000001';
  b uuid := '00000000-0000-0000-0000-000000000002';
  ra uuid := gen_random_uuid();
  rb uuid := gen_random_uuid();
  rp uuid := gen_random_uuid();
  selected uuid[];
begin
  insert into pilotoki_payment_private.helloasso_connections
    (club_id,environment,organization_slug,credential_ref)
  values (a,'sandbox','select-a',ra),(b,'sandbox','select-b',rb),
    (a,'production','select-a',rp);
  insert into pilotoki_payment_private.helloasso_credentials
    (credential_ref,key_version,nonce,ciphertext,access_expires_at,refresh_expires_at)
  values
    (ra,'ci-v1',repeat('A',16),repeat('A',32),now()+interval '1 minute',now()+interval '1 day'),
    (rb,'ci-v1',repeat('A',16),repeat('A',32),now()-interval '1 minute',now()+interval '1 day'),
    (rp,'ci-v1',repeat('A',16),repeat('A',32),now()-interval '2 minutes',now()+interval '1 day');
  select array(select credential_ref from pilotoki_payment_private.list_due_helloasso_refresh('sandbox',now()+interval '5 minutes',10)) into selected;
  if selected is distinct from array[rb,ra] then raise exception 'Incorrect multiclub selection'; end if;
  select array(select credential_ref from pilotoki_payment_private.list_due_helloasso_refresh('sandbox',now()+interval '5 minutes',1)) into selected;
  if selected is distinct from array[rb] then raise exception 'Incorrect batch limit'; end if;
  select array(select credential_ref from pilotoki_payment_private.list_due_helloasso_refresh('production',now()+interval '5 minutes',10)) into selected;
  if selected is distinct from array[rp] then raise exception 'Environment isolation failed'; end if;
  if not pilotoki_payment_private.claim_helloasso_refresh(rb,1,gen_random_uuid()) then
    raise exception 'Fixture claim rejected';
  end if;
  if exists (select 1 from pilotoki_payment_private.list_due_helloasso_refresh('sandbox',now()+interval '5 minutes',10) where credential_ref=rb) then
    raise exception 'Claimed credential selected';
  end if;
  update pilotoki_payment_private.helloasso_credentials set reconnect_required=true where credential_ref=ra;
  if exists (select 1 from pilotoki_payment_private.list_due_helloasso_refresh('sandbox',now()+interval '5 minutes',10)) then
    raise exception 'Reconnect credential selected';
  end if;
  update pilotoki_payment_private.helloasso_credentials set reconnect_required=false,access_expires_at=now()+interval '30 minutes' where credential_ref=ra;
  if exists (select 1 from pilotoki_payment_private.list_due_helloasso_refresh('sandbox',now()+interval '1 day',10)) then
    raise exception 'Premature renewal selected';
  end if;
  update pilotoki_payment_private.helloasso_credentials set access_expires_at=now()-interval '2 hours',refresh_expires_at=now()-interval '1 hour' where credential_ref=ra;
  if exists (select 1 from pilotoki_payment_private.list_due_helloasso_refresh('sandbox',now()+interval '5 minutes',10)) then
    raise exception 'Expired refresh selected';
  end if;
  update pilotoki_payment_private.helloasso_credentials set access_expires_at=now(),refresh_expires_at=now()+interval '1 day' where credential_ref=ra;
  update pilotoki_payment_private.helloasso_connections set disconnected_at=now() where credential_ref=ra;
  if exists (select 1 from pilotoki_payment_private.list_due_helloasso_refresh('sandbox',now()+interval '5 minutes',10)) then
    raise exception 'Disconnected credential selected';
  end if;
end;
$check$;

reset role;

do $check$
declare
  actor text;
  endpoint record;
  endpoint_count integer := 0;
begin
  for endpoint in
    select p.oid from pg_proc p
    join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='pilotoki_payment_private'
      and p.proname in ('claim_helloasso_refresh','complete_helloasso_refresh','fail_helloasso_refresh','list_due_helloasso_refresh')
  loop
    endpoint_count := endpoint_count+1;
    foreach actor in array array['anon','authenticated'] loop
      if has_function_privilege(actor,endpoint.oid,'EXECUTE')
        or has_table_privilege(actor,'pilotoki_payment_private.helloasso_credentials','SELECT')
        or has_table_privilege(actor,'pilotoki_payment_private.helloasso_credentials','UPDATE')
      then raise exception 'Unexpected credential access for %',actor; end if;
    end loop;
    if not has_function_privilege('service_role',endpoint.oid,'EXECUTE') then
      raise exception 'Missing server permission';
    end if;
  end loop;
  if endpoint_count<>4 then raise exception 'Missing refresh functions'; end if;
end;
$check$;
rollback;
