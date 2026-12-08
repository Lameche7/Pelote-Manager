-- Synthetic refund confirmation against the six completed submission fixtures.
begin;
do $$
declare
  a record;
  observed timestamptz;
  original_paid timestamptz;
  original_team_status text;
  signature text := 'pilotoki_payment_private.record_helloasso_verified_refund(uuid,uuid,uuid,text,text,bigint,bigint,integer,timestamptz)';
  n integer := 0;
begin
  if has_function_privilege('service_role',signature,'EXECUTE')
    or has_function_privilege('authenticated',signature,'EXECUTE')
    or has_function_privilege('anon',signature,'EXECUTE')
  then raise exception 'Refund confirmation enabled prematurely'; end if;
  for a in select p.*,r.id as refund_id,r.submission_id,r.status as refund_status
    from pilotoki_payment_private.helloasso_tournament_attempts p
    join pilotoki_payment_private.helloasso_tournament_refunds r on r.attempt_id=p.id
    where p.tournament_id='5c000000-0000-0000-0000-000000000001'
  loop
    n:=n+1;
    observed:=clock_timestamp();
    original_paid:=a.paid_at;
    select status into original_team_status from public.tournament_teams where id=a.team_id;
    if pilotoki_payment_private.record_helloasso_verified_refund(a.refund_id,a.submission_id,a.club_id,'sandbox',a.organization_slug,a.payment_id,900000+n,a.amount_cents,observed)
      or pilotoki_payment_private.record_helloasso_verified_refund(a.refund_id,a.submission_id,a.club_id,a.environment,'other-club',a.payment_id,900000+n,a.amount_cents,observed)
      or pilotoki_payment_private.record_helloasso_verified_refund(a.refund_id,a.submission_id,a.club_id,a.environment,a.organization_slug,a.payment_id,900000+n,a.amount_cents-1,observed)
      or pilotoki_payment_private.record_helloasso_verified_refund(a.refund_id,gen_random_uuid(),a.club_id,a.environment,a.organization_slug,a.payment_id,900000+n,a.amount_cents,observed)
      or pilotoki_payment_private.record_helloasso_verified_refund(a.refund_id,a.submission_id,a.club_id,a.environment,a.organization_slug,a.payment_id,900000+n,a.amount_cents,observed-interval '2 minutes')
    then raise exception 'Invalid refund evidence accepted'; end if;
    if not pilotoki_payment_private.record_helloasso_verified_refund(a.refund_id,a.submission_id,a.club_id,a.environment,a.organization_slug,a.payment_id,900000+n,a.amount_cents,observed)
    then raise exception 'Valid synthetic refund refused'; end if;
    if not pilotoki_payment_private.record_helloasso_verified_refund(a.refund_id,a.submission_id,a.club_id,a.environment,a.organization_slug,a.payment_id,900000+n,a.amount_cents,clock_timestamp())
      or pilotoki_payment_private.record_helloasso_verified_refund(a.refund_id,a.submission_id,a.club_id,a.environment,a.organization_slug,a.payment_id,910000+n,a.amount_cents,clock_timestamp())
    then raise exception 'Refund replay incorrect'; end if;
    if not exists(select 1 from pilotoki_payment_private.helloasso_tournament_refunds r
      where r.id=a.refund_id and r.status='succeeded' and r.provider_refund_id=900000+n and r.confirmed_at=observed)
      or not exists(select 1 from pilotoki_payment_private.helloasso_tournament_attempts p
      where p.id=a.id and p.status='refunded' and p.paid_at=original_paid and p.amount_cents=a.amount_cents and p.payment_id=a.payment_id)
      or (select status from public.tournament_teams where id=a.team_id) is distinct from original_team_status
    then raise exception 'Refund changed original payment or registration'; end if;
  end loop;
  if n<>6 then raise exception 'Missing refund race fixtures'; end if;
end;
$$;
rollback;
