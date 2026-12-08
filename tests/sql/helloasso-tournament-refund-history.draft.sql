-- Experimental read-only refund history scoped to the selected sandbox team.
-- Remains available after provider disconnection; no provider credentials exposed.
create function pilotoki_payment_private.list_sandbox_helloasso_refund_history(
  target_actor uuid,target_club uuid,target_tournament uuid,target_team uuid
) returns jsonb language plpgsql security invoker set search_path=''
as $$
begin
  if not pilotoki_payment_private.lock_helloasso_payment_authorization(target_actor,target_club)
  then return null; end if;
  if not exists(
    select 1 from public.tournament_teams t
    join public.tournaments tour on tour.id=t.tournament_id
    where t.id=target_team and tour.id=target_tournament and tour.club_id=target_club
  ) then return null; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'refund_id',r.id,'attempt_id',a.id,'amount_cents',r.amount_cents,
      'status',r.status,'environment','sandbox'
    ) order by r.requested_at,r.id)
    from pilotoki_payment_private.helloasso_tournament_refunds r
    join pilotoki_payment_private.helloasso_tournament_attempts a on a.id=r.attempt_id
    where a.club_id=target_club and a.tournament_id=target_tournament
      and a.team_id=target_team and a.environment='sandbox'
  ),'[]'::jsonb);
end;
$$;
revoke all on function pilotoki_payment_private.list_sandbox_helloasso_refund_history(uuid,uuid,uuid,uuid) from public,anon,authenticated,service_role;
