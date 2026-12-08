-- Experimental retry transition. Never install in production as-is.
-- No-order observations and elapsed time alone are not authorization.
-- This function is reserved for a future trusted reconciliation worker
-- with independently confirmed final provider abandonment.
create function pilotoki_payment_private.release_helloasso_abandoned_checkout(
  target_attempt uuid, target_team uuid, target_club uuid,
  target_environment text, target_organization text, target_intent bigint,
  confirmed_at timestamptz, final_abandonment_confirmed boolean
) returns boolean language plpgsql security invoker set search_path = ''
as $$
declare
  attempt_row pilotoki_payment_private.helloasso_tournament_attempts%rowtype;
begin
  if final_abandonment_confirmed is distinct from true
    or confirmed_at is null or confirmed_at>clock_timestamp()
    or confirmed_at<clock_timestamp()-interval '1 minute'
    or target_intent is null or target_intent<=0
  then return false; end if;
  -- Same lock order as checkout preparation and competing payment writers.
  perform 1 from public.tournament_teams t
    join public.tournaments r on r.id=t.tournament_id
    where t.id=target_team and r.club_id=target_club
    for update of t;
  if not found then return false; end if;
  select * into attempt_row
    from pilotoki_payment_private.helloasso_tournament_attempts a
    where a.id=target_attempt and a.team_id=target_team
      and a.club_id=target_club and a.environment=target_environment
      and a.organization_slug=target_organization
      and a.checkout_intent_id=target_intent
    for update;
  if not found or attempt_row.status<>'open'
    or attempt_row.order_id is not null or attempt_row.paid_at is not null
    or confirmed_at<attempt_row.created_at+interval '45 minutes'
  then return false; end if;
  update pilotoki_payment_private.helloasso_tournament_attempts
    set status='expired' where id=attempt_row.id;
  return true;
end;
$$;
-- Intentionally grant no application role access yet. A provider-finality
-- contract and a trusted evidence ingestion path are activation prerequisites.
revoke all on function pilotoki_payment_private.release_helloasso_abandoned_checkout(uuid,uuid,uuid,text,text,bigint,timestamptz,boolean) from public,anon,authenticated,service_role;
