-- Experimental sandbox-only configuration. No production routing changes.
create function pilotoki_payment_private.set_sandbox_activity_payment_preference(
  target_actor uuid, target_club uuid, target_activity text, target_provider text
) returns boolean language plpgsql security invoker set search_path = ''
as $$
begin
  if target_activity is distinct from 'tournament'
    or target_provider is distinct from 'helloasso'
  then return false; end if;
  if not pilotoki_payment_private.lock_helloasso_payment_authorization(target_actor,target_club)
  then return false; end if;
  -- Serialize preference writes with sandbox checkout preparation.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('pilotoki:sandbox:tournament:'||target_club::text,0));
  perform 1 from pilotoki_payment_private.helloasso_connections h
    join pilotoki_payment_private.helloasso_credentials c using (credential_ref)
    where h.club_id=target_club and h.environment='sandbox'
      and h.verified_at is not null and h.disconnected_at is null
      and h.charges_enabled and h.cash_in_compliance='eligible'
      and not c.reconnect_required and c.refresh_claim is null
      and c.access_expires_at>clock_timestamp()+interval '1 minute'
      and c.refresh_expires_at>clock_timestamp()
    for share of h,c;
  if not found then return false; end if;
  insert into pilotoki_payment_private.activity_preferences as p
    (club_id,environment,activity,provider)
    values(target_club,'sandbox',target_activity,target_provider)
    on conflict (club_id,environment,activity) do update
      set provider=excluded.provider,updated_at=clock_timestamp()
      where p.provider is distinct from excluded.provider;
  return true;
end;
$$;
revoke all on function pilotoki_payment_private.set_sandbox_activity_payment_preference(uuid,uuid,text,text) from public,anon,authenticated;
grant execute on function pilotoki_payment_private.set_sandbox_activity_payment_preference(uuid,uuid,text,text) to service_role;

-- Disable NEW sandbox HelloAsso checkouts without deleting payment history,
-- credentials, or changing production preferences. Existing attempts can
-- still be reconciled via their original provider.
create function pilotoki_payment_private.clear_sandbox_tournament_helloasso_preference(
  target_actor uuid,target_club uuid
) returns boolean language plpgsql security invoker set search_path=''
as $$
begin
  if not pilotoki_payment_private.lock_helloasso_payment_authorization(target_actor,target_club)
  then return false; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('pilotoki:sandbox:tournament:'||target_club::text,0));
  delete from pilotoki_payment_private.activity_preferences
    where club_id=target_club and environment='sandbox'
      and activity='tournament' and provider='helloasso';
  return true;
end;
$$;
revoke all on function pilotoki_payment_private.clear_sandbox_tournament_helloasso_preference(uuid,uuid) from public,anon,authenticated,service_role;
-- Owner-only until the reviewed dispatch and writer guards are deployed.
