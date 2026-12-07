-- Synthetic reconciliation fixtures from the concurrent submission tests.
begin;
do $$
declare
  a record;
  result jsonb;
  n integer:=0;
begin
  if has_function_privilege('service_role','pilotoki_payment_private.load_helloasso_refund_reconciliation(uuid,uuid,text)','EXECUTE')
    or has_function_privilege('authenticated','pilotoki_payment_private.load_helloasso_refund_reconciliation_credential(uuid,uuid,uuid,text,text,uuid,bigint,bigint,integer)','EXECUTE')
  then raise exception 'Reconciliation enabled prematurely'; end if;
  for a in select p.*,r.id as refund_id,r.submission_id
    from pilotoki_payment_private.helloasso_tournament_attempts p
    join pilotoki_payment_private.helloasso_tournament_refunds r on r.attempt_id=p.id
    where p.tournament_id='5c000000-0000-0000-0000-000000000001'
  loop
    n:=n+1;
    result:=pilotoki_payment_private.load_helloasso_refund_reconciliation(a.refund_id,a.club_id,a.environment);
    if result->>'order_id' is distinct from a.order_id::text
      or result->>'payment_id' is distinct from a.payment_id::text
      or result->>'submission_id' is distinct from a.submission_id::text
      or result->>'amount_cents' is distinct from a.amount_cents::text
    then raise exception 'Incorrect reconciliation context'; end if;
    if pilotoki_payment_private.load_helloasso_refund_reconciliation(a.refund_id,gen_random_uuid(),a.environment) is not null
      or pilotoki_payment_private.load_helloasso_refund_reconciliation(a.refund_id,a.club_id,'sandbox') is not null
    then raise exception 'Cross-club or cross-environment read'; end if;
    update pilotoki_payment_private.helloasso_connections set refunds_enabled=false where credential_ref=a.credential_ref;
    result:=pilotoki_payment_private.load_helloasso_refund_reconciliation_credential(a.refund_id,a.submission_id,a.club_id,a.environment,a.organization_slug,a.credential_ref,a.order_id,a.payment_id,a.amount_cents);
    if result->>'key_version' is distinct from 'ci-v1'
    then raise exception 'Historical read after permission withdrawal refused'; end if;
    if pilotoki_payment_private.load_helloasso_refund_reconciliation_credential(a.refund_id,gen_random_uuid(),a.club_id,a.environment,a.organization_slug,a.credential_ref,a.order_id,a.payment_id,a.amount_cents) is not null
      or pilotoki_payment_private.load_helloasso_refund_reconciliation_credential(a.refund_id,a.submission_id,a.club_id,a.environment,'wrong-club',a.credential_ref,a.order_id,a.payment_id,a.amount_cents) is not null
      or pilotoki_payment_private.load_helloasso_refund_reconciliation_credential(a.refund_id,a.submission_id,a.club_id,a.environment,a.organization_slug,a.credential_ref,a.order_id+1,a.payment_id,a.amount_cents) is not null
      or pilotoki_payment_private.load_helloasso_refund_reconciliation_credential(a.refund_id,a.submission_id,a.club_id,a.environment,a.organization_slug,a.credential_ref,a.order_id,a.payment_id,a.amount_cents-1) is not null
    then raise exception 'Invalid reconciliation credentials returned'; end if;
    update pilotoki_payment_private.helloasso_credentials set reconnect_required=true where credential_ref=a.credential_ref;
    if pilotoki_payment_private.load_helloasso_refund_reconciliation_credential(a.refund_id,a.submission_id,a.club_id,a.environment,a.organization_slug,a.credential_ref,a.order_id,a.payment_id,a.amount_cents) is not null
    then raise exception 'Invalid credential allowed'; end if;
    update pilotoki_payment_private.helloasso_credentials set reconnect_required=false where credential_ref=a.credential_ref;
    if not pilotoki_payment_private.record_helloasso_verified_refund(a.refund_id,a.submission_id,a.club_id,a.environment,a.organization_slug,a.payment_id,920000+n,a.amount_cents,clock_timestamp())
    then raise exception 'Synthetic confirmation failed'; end if;
    if pilotoki_payment_private.load_helloasso_refund_reconciliation(a.refund_id,a.club_id,a.environment) is not null
    then raise exception 'Completed refund returned as pending'; end if;
  end loop;
  if n<>6 then raise exception 'Missing refund race fixtures'; end if;
end;
$$;
rollback;
