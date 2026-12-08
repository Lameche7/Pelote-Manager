-- Sandbox return lookup, read only. The callback URL is never proof of payment.
create function pilotoki_payment_private.get_sandbox_tournament_payment_return(
  target_actor uuid,target_attempt uuid
) returns jsonb language sql security invoker set search_path=''
as $$
  select jsonb_build_object(
    'team_id',a.team_id,'tournament_id',a.tournament_id,
    'status',case
      when a.status='paid' and a.payment_id is not null and a.order_id is not null
        and a.paid_at is not null then 'confirmed'
      when a.status='refunded' and a.payment_id is not null and a.order_id is not null
        and a.paid_at is not null then 'refunded'
      when a.status in ('expired','failed') then 'not_completed'
      else 'pending_verification' end
  )
  from pilotoki_payment_private.helloasso_tournament_attempts a
  join public.tournament_teams t on t.id=a.team_id and t.tournament_id=a.tournament_id
  join public.tournaments tour on tour.id=t.tournament_id and tour.club_id=a.club_id
  where a.id=target_attempt and a.environment='sandbox'
    and t.submitted_by=target_actor
$$;
revoke all on function pilotoki_payment_private.get_sandbox_tournament_payment_return(uuid,uuid) from public,anon,authenticated,service_role;
