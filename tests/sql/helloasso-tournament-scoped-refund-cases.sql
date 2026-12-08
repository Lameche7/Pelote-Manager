-- Synthetic refund preparation only. No external API or financial mutation.
begin;
insert into public.club_role_permissions(role_id,permission_key)
values('10000000-0000-0000-0000-000000000001','payments.manage')
on conflict do nothing;
insert into public.tournaments(id,club_id) values
 ('5b000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001');
do $$
declare
  club uuid := '00000000-0000-0000-0000-000000000001';
  other_club uuid := '00000000-0000-0000-0000-000000000002';
  tour uuid := '5b000000-0000-0000-0000-000000000001';
  actor uuid := '20000000-0000-0000-0000-000000000001';
  cred uuid := gen_random_uuid();
  team uuid := gen_random_uuid();
  attempt uuid;
  refund uuid;
  claim_signature text := 'pilotoki_payment_private.claim_sandbox_helloasso_refund_checks(integer)';
  result jsonb;
  signature text := 'pilotoki_payment_private.prepare_scoped_helloasso_tournament_refund(uuid,uuid,uuid,uuid,uuid,text)';
begin
  if has_function_privilege('service_role',signature,'EXECUTE')
    or has_function_privilege('authenticated',signature,'EXECUTE')
    or has_function_privilege('anon',signature,'EXECUTE')
  then raise exception 'Refund preparation enabled prematurely'; end if;
  if has_function_privilege('service_role','pilotoki_payment_private.list_sandbox_helloasso_refund_sources(uuid,uuid,uuid,uuid)','EXECUTE')
    or has_function_privilege('authenticated','pilotoki_payment_private.list_sandbox_helloasso_refund_sources(uuid,uuid,uuid,uuid)','EXECUTE')
    or has_function_privilege('anon','pilotoki_payment_private.list_sandbox_helloasso_refund_sources(uuid,uuid,uuid,uuid)','EXECUTE')
  then raise exception 'Refund eligibility exposed prematurely'; end if;
  insert into pilotoki_payment_private.helloasso_connections(club_id,environment,organization_slug,credential_ref,verified_at,charges_enabled,refunds_enabled,cash_in_compliance)
  values(club,'sandbox','ci-scoped-refund',cred,now(),true,true,'eligible');
  insert into pilotoki_payment_private.helloasso_credentials
    (credential_ref,key_version,nonce,ciphertext,access_expires_at,refresh_expires_at)
  values(cred,'ci-v1',repeat('A',16),repeat('B',32),now()+interval '20 minutes',now()+interval '1 day');
  insert into public.club_payment_policies(club_id,tournament_confirmation)
    values(club,'payment_required') on conflict(club_id) do update set tournament_confirmation='payment_required';
  insert into public.tournament_teams(id,tournament_id,submitted_by,registration_price_cents)
    values(team,tour,actor,3000);
  insert into pilotoki_payment_private.helloasso_tournament_attempts
    (club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
  values(club,tour,team,'sandbox','ci-scoped-refund',cred,3000) returning id into attempt;
  perform pilotoki_payment_private.save_helloasso_tournament_checkout(attempt,'sandbox','ci-scoped-refund',998701,'https://www.helloasso-sandbox.com/checkout/998701');
  if pilotoki_payment_private.prepare_scoped_helloasso_tournament_refund(actor,club,tour,team,attempt,'sandbox') is not null
  then raise exception 'Unpaid attempt accepted'; end if;
  update pilotoki_payment_private.helloasso_tournament_attempts
    set status='paid',order_id=998702,payment_id=998703,paid_at=clock_timestamp()
    where id=attempt;
  result:=pilotoki_payment_private.list_sandbox_helloasso_refund_sources(actor,club,tour,team);
  if result is distinct from jsonb_build_array(jsonb_build_object('attempt_id',attempt,'amount_cents',3000,'environment','sandbox'))
  then raise exception 'Eligible source incorrect: %',result; end if;
  if pilotoki_payment_private.list_sandbox_helloasso_refund_sources(actor,club,tour,gen_random_uuid()) is distinct from '[]'::jsonb
    or pilotoki_payment_private.list_sandbox_helloasso_refund_sources(actor,other_club,tour,team) is not null
  then raise exception 'Refund eligibility scope leak'; end if;
  update pilotoki_payment_private.helloasso_connections set refunds_enabled=false where credential_ref=cred;
  if pilotoki_payment_private.prepare_scoped_helloasso_tournament_refund(actor,club,tour,team,attempt,'sandbox') is not null
  then raise exception 'Disabled refund permission ignored'; end if;
  update pilotoki_payment_private.helloasso_connections set refunds_enabled=true where credential_ref=cred;
  if pilotoki_payment_private.prepare_scoped_helloasso_tournament_refund(gen_random_uuid(),club,tour,team,attempt,'sandbox') is not null
    or pilotoki_payment_private.prepare_scoped_helloasso_tournament_refund(actor,other_club,tour,team,attempt,'sandbox') is not null
    or pilotoki_payment_private.prepare_scoped_helloasso_tournament_refund(actor,club,tour,team,attempt,'production') is not null
    or pilotoki_payment_private.prepare_scoped_helloasso_tournament_refund(actor,club,gen_random_uuid(),team,attempt,'sandbox') is not null
    or pilotoki_payment_private.prepare_scoped_helloasso_tournament_refund(actor,club,tour,gen_random_uuid(),attempt,'sandbox') is not null
  then raise exception 'Unauthorized refund accepted'; end if;
  update pilotoki_payment_private.helloasso_credentials set reconnect_required=true where credential_ref=cred;
  if pilotoki_payment_private.prepare_scoped_helloasso_tournament_refund(actor,club,tour,team,attempt,'sandbox') is not null
  then raise exception 'Revoked credentials accepted'; end if;
  update pilotoki_payment_private.helloasso_credentials set reconnect_required=false where credential_ref=cred;
  result:=pilotoki_payment_private.prepare_scoped_helloasso_tournament_refund(actor,club,tour,team,attempt,'sandbox');
  if result->>'action' is distinct from 'prepared' or result->>'amount_cents' is distinct from '3000'
  then raise exception 'Valid synthetic refund refused'; end if;
  refund:=(result->>'refund_id')::uuid;
  if pilotoki_payment_private.claim_sandbox_helloasso_refund_checks(10) is distinct from '[]'::jsonb
  then raise exception 'Unsubmitted or production refund selected'; end if;
  if pilotoki_payment_private.list_sandbox_helloasso_refund_history(actor,club,tour,team) is distinct from jsonb_build_array(jsonb_build_object('refund_id',refund,'attempt_id',attempt,'amount_cents',3000,'status','requested','environment','sandbox'))
  then raise exception 'Prepared refund missing from history'; end if;
  if pilotoki_payment_private.list_sandbox_helloasso_refund_history(actor,other_club,tour,team) is not null
    or pilotoki_payment_private.list_sandbox_helloasso_refund_history(gen_random_uuid(),club,tour,team) is not null
    or pilotoki_payment_private.list_sandbox_helloasso_refund_history(actor,club,tour,gen_random_uuid()) is not null
  then raise exception 'Refund history scope leak'; end if;
  if pilotoki_payment_private.list_sandbox_helloasso_refund_sources(actor,club,tour,team) is distinct from '[]'::jsonb
  then raise exception 'Existing refund still eligible'; end if;
  result:=pilotoki_payment_private.prepare_scoped_helloasso_tournament_refund(actor,club,tour,team,attempt,'sandbox');
  if result->>'action' is distinct from 'reconcile' or result->>'refund_id' is distinct from refund::text
  then raise exception 'Duplicate refund request'; end if;
  begin
    update pilotoki_payment_private.helloasso_tournament_refunds set amount_cents=1 where id=refund;
    raise exception 'Refund amount mutable';
  exception when check_violation then null;
  end;
  begin
    update pilotoki_payment_private.helloasso_tournament_refunds set status='succeeded' where id=refund;
    raise exception 'Unsubmitted refund confirmed';
  exception when check_violation then null;
  end;
  update pilotoki_payment_private.helloasso_tournament_refunds
    set status='submitting',submission_id=gen_random_uuid(),submission_started_at=clock_timestamp()
    where id=refund;
  update pilotoki_payment_private.helloasso_tournament_refunds set status='uncertain' where id=refund;
  if has_function_privilege('service_role',claim_signature,'EXECUTE')
    or has_function_privilege('authenticated',claim_signature,'EXECUTE')
    or has_function_privilege('anon',claim_signature,'EXECUTE')
  then raise exception 'Refund worker selection exposed prematurely'; end if;
  if pilotoki_payment_private.claim_sandbox_helloasso_refund_checks(0) is distinct from '[]'::jsonb
    or pilotoki_payment_private.claim_sandbox_helloasso_refund_checks(11) is distinct from '[]'::jsonb
    or pilotoki_payment_private.claim_sandbox_helloasso_refund_checks(null) is distinct from '[]'::jsonb
  then raise exception 'Invalid batch limit accepted'; end if;
  result:=pilotoki_payment_private.claim_sandbox_helloasso_refund_checks(1);
  if result is distinct from jsonb_build_array(jsonb_build_object('refund_id',refund,'club_id',club))
  then raise exception 'Incorrect sandbox refund claim: %',result; end if;
  if not exists(select 1 from pilotoki_payment_private.helloasso_tournament_refunds
    where id=refund and next_reconciliation_at>clock_timestamp()+interval '110 seconds'
      and next_reconciliation_at<=clock_timestamp()+interval '2 minutes')
  then raise exception 'Missing reconciliation cooldown'; end if;
  if pilotoki_payment_private.claim_sandbox_helloasso_refund_checks(10) is distinct from '[]'::jsonb
  then raise exception 'Refund reclaimed during cooldown'; end if;
  update pilotoki_payment_private.helloasso_tournament_refunds
    set next_reconciliation_at=clock_timestamp()-interval '1 second' where id=refund;
  if pilotoki_payment_private.claim_sandbox_helloasso_refund_checks(10) is distinct from
    jsonb_build_array(jsonb_build_object('refund_id',refund,'club_id',club))
  then raise exception 'Due refund not reclaimed'; end if;
  if pilotoki_payment_private.list_sandbox_helloasso_refund_history(actor,club,tour,team)->0->>'status' is distinct from 'uncertain'
  then raise exception 'Refund history not refreshed'; end if;
  if has_function_privilege('service_role','pilotoki_payment_private.list_sandbox_helloasso_refund_history(uuid,uuid,uuid,uuid)','EXECUTE')
    or has_function_privilege('authenticated','pilotoki_payment_private.list_sandbox_helloasso_refund_history(uuid,uuid,uuid,uuid)','EXECUTE')
    or has_function_privilege('anon','pilotoki_payment_private.list_sandbox_helloasso_refund_history(uuid,uuid,uuid,uuid)','EXECUTE')
  then raise exception 'Refund history exposed prematurely'; end if;
  result:=pilotoki_payment_private.prepare_scoped_helloasso_tournament_refund(actor,club,tour,team,attempt,'sandbox');
  if result->>'status' is distinct from 'uncertain' or result->>'action' is distinct from 'reconcile'
  then raise exception 'Ambiguous refund retried'; end if;
  if not exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts where id=attempt and status='paid')
  then raise exception 'Refund request altered original payment'; end if;
end;
$$;
rollback;
