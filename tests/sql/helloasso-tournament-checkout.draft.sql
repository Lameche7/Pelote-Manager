-- Experimental server-only preparation, never a production migration.
-- The caller derives actor identity from a verified session and environment
-- from trusted server configuration. No external request occurs here.
create function pilotoki_payment_private.prepare_helloasso_tournament_checkout(
  target_actor uuid, target_team uuid, target_environment text
) returns jsonb language plpgsql security invoker set search_path = ''
as $$
declare
  team_row public.tournament_teams%rowtype;
  tournament_row public.tournaments%rowtype;
  connection_row pilotoki_payment_private.helloasso_connections%rowtype;
  attempt_row pilotoki_payment_private.helloasso_tournament_attempts%rowtype;
  remaining bigint;
begin
  if target_actor is null or target_team is null or target_environment is null
    or target_environment not in ('sandbox','production')
  then raise exception 'Invalid checkout parameters' using errcode='22023'; end if;
  select * into team_row from public.tournament_teams
    where id=target_team and submitted_by=target_actor for update;
  if not found or team_row.status not in ('pending','accepted')
  then raise exception 'Checkout unavailable' using errcode='42501'; end if;
  select * into tournament_row from public.tournaments
    where id=team_row.tournament_id for share;
  if not found or team_row.registration_price_cents is null
    or team_row.registration_price_cents<=0
    or not coalesce(public.tournament_registration_is_open(tournament_row.id),false)
  then raise exception 'Checkout unavailable' using errcode='22023'; end if;
  if target_environment='sandbox' then
    perform pg_catalog.pg_advisory_xact_lock_shared(pg_catalog.hashtextextended('pilotoki:sandbox:tournament:'||tournament_row.club_id::text,0));
  end if;
  -- Existing attempts must be reconciled, never blindly recreated.
  select * into attempt_row from pilotoki_payment_private.helloasso_tournament_attempts
    where team_id=target_team and environment=target_environment
      and status in ('creating','open','processing','paid','uncertain','refunded')
    for update;
  if found then
    return jsonb_build_object('action','reconcile','attempt_id',attempt_row.id,
      'status',attempt_row.status);
  end if;
  if target_environment='production' and exists(
    select 1 from public.tournament_payment_refunds r
    where r.team_id=target_team and r.club_id=tournament_row.club_id
      and r.tournament_id=tournament_row.id and r.status in ('requested','pending','succeeded')
  ) then raise exception 'Refund requires reconciliation' using errcode='22023'; end if;
  perform 1 from pilotoki_payment_private.activity_preferences p
    where p.club_id=tournament_row.club_id and p.environment=target_environment
      and p.activity='tournament' and p.provider='helloasso' for share;
  if not found then raise exception 'HelloAsso not selected' using errcode='22023'; end if;
  select h.* into connection_row
    from pilotoki_payment_private.helloasso_connections h
    join pilotoki_payment_private.helloasso_credentials c using (credential_ref)
    where h.club_id=tournament_row.club_id and h.environment=target_environment
      and h.disconnected_at is null and h.verified_at is not null
      and h.charges_enabled and h.cash_in_compliance='eligible'
      and not c.reconnect_required and c.refresh_claim is null
      and c.access_expires_at>clock_timestamp()+interval '1 minute'
      and c.refresh_expires_at>clock_timestamp()
    for share of h,c;
  if not found then raise exception 'HelloAsso connection unavailable' using errcode='22023'; end if;
  remaining:=team_row.registration_price_cents;
  if target_environment='production' then
    select remaining-coalesce(sum(r.amount_cents),0) into remaining
    from public.tournament_manual_receipts r where r.team_id=target_team
      and r.club_id=tournament_row.club_id and r.tournament_id=tournament_row.id;
  end if;
  if remaining<=0 then raise exception 'Registration already paid' using errcode='22023'; end if;
  -- The shared insert guard rechecks other providers under the same team lock.
  insert into pilotoki_payment_private.helloasso_tournament_attempts
    (club_id,tournament_id,team_id,environment,organization_slug,credential_ref,amount_cents)
  values(tournament_row.club_id,tournament_row.id,target_team,target_environment,
    connection_row.organization_slug,connection_row.credential_ref,remaining::integer)
  returning * into attempt_row;
  return jsonb_build_object('action','create','attempt_id',attempt_row.id,
    'club_id',attempt_row.club_id,'tournament_id',attempt_row.tournament_id,
    'team_id',attempt_row.team_id,'environment',attempt_row.environment,
    'organization_slug',attempt_row.organization_slug,'credential_ref',attempt_row.credential_ref,
    'amount_cents',attempt_row.amount_cents,'currency',attempt_row.currency,'status',attempt_row.status);
end;
$$;
revoke all on function pilotoki_payment_private.prepare_helloasso_tournament_checkout(uuid,uuid,text) from public,anon,authenticated;
grant execute on function pilotoki_payment_private.prepare_helloasso_tournament_checkout(uuid,uuid,text) to service_role;
