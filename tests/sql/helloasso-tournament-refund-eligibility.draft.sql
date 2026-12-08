-- Experimental sandbox-only refund eligibility read. Never included in real totals.
create function pilotoki_payment_private.list_sandbox_helloasso_refund_sources(
  target_actor uuid,target_club uuid,target_tournament uuid,target_team uuid
) returns jsonb language plpgsql security invoker set search_path=''
as $$
begin
  if not pilotoki_payment_private.lock_helloasso_payment_authorization(target_actor,target_club)
  then return null; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'attempt_id',a.id,'amount_cents',a.amount_cents,'environment','sandbox'
    ) order by a.id)
    from pilotoki_payment_private.helloasso_tournament_attempts a
    join public.tournament_teams t on t.id=a.team_id and t.tournament_id=a.tournament_id
    join public.tournaments tour on tour.id=t.tournament_id and tour.club_id=a.club_id
    join pilotoki_payment_private.helloasso_connections h
      on h.club_id=a.club_id and h.environment=a.environment
      and h.organization_slug=a.organization_slug and h.credential_ref=a.credential_ref
    join pilotoki_payment_private.helloasso_credentials c on c.credential_ref=h.credential_ref
    where a.club_id=target_club and a.tournament_id=target_tournament and a.team_id=target_team
      and a.environment='sandbox' and a.status='paid'
      and a.payment_id is not null and a.order_id is not null and a.paid_at is not null
      and h.refunds_enabled and h.verified_at is not null and h.disconnected_at is null
      and not c.reconnect_required and c.refresh_claim is null
      and c.access_expires_at>clock_timestamp()+interval '1 minute'
      and c.refresh_expires_at>clock_timestamp()
      and not exists(select 1 from pilotoki_payment_private.helloasso_tournament_refunds r
        where r.attempt_id=a.id)
  ),'[]'::jsonb);
end;
$$;
revoke all on function pilotoki_payment_private.list_sandbox_helloasso_refund_sources(uuid,uuid,uuid,uuid) from public,anon,authenticated,service_role;
