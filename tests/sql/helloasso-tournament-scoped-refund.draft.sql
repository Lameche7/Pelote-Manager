-- Experimental owner-only preparation bound to the exact team and tournament.
-- No live provider call and no service_role grant.
create function pilotoki_payment_private.prepare_scoped_helloasso_tournament_refund(
  target_actor uuid,target_club uuid,target_tournament uuid,target_team uuid,
  target_attempt uuid,target_environment text
) returns jsonb language plpgsql security invoker set search_path=''
as $$
begin
  if target_environment is distinct from 'sandbox' then return null; end if;
  if not pilotoki_payment_private.lock_helloasso_payment_authorization(target_actor,target_club)
  then return null; end if;
  if not exists(
    select 1 from pilotoki_payment_private.helloasso_tournament_attempts a
    join public.tournament_teams t on t.id=a.team_id and t.tournament_id=a.tournament_id
    join public.tournaments tour on tour.id=t.tournament_id and tour.club_id=a.club_id
    where a.id=target_attempt and a.club_id=target_club
      and a.tournament_id=target_tournament and a.team_id=target_team
      and a.environment=target_environment
  ) then return null; end if;
  return pilotoki_payment_private.prepare_helloasso_tournament_refund(
    target_actor,target_attempt,target_club,target_environment
  );
end;
$$;
revoke all on function pilotoki_payment_private.prepare_scoped_helloasso_tournament_refund(uuid,uuid,uuid,uuid,uuid,text) from public,anon,authenticated,service_role;
