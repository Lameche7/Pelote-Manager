-- Experimental read-only provider provenance. Do not expose transaction IDs,
-- credentials or infer the provider from the club's current preference.
create function public.admin_list_tournament_payment_sources_for_club(
  target_club_id uuid,target_tournament_id uuid
) returns jsonb language plpgsql stable security definer set search_path=''
as $$
begin
  if auth.uid() is null or target_club_id is null or not coalesce(
    public.can_administer_club(target_club_id,'payments.manage')
    or public.can_administer_club(target_club_id,'tournaments.manage')
    or pilotoki_private.has_active_platform_lease(auth.uid(),target_club_id),false
  ) then raise exception 'Access denied' using errcode='42501'; end if;
  if not exists(select 1 from public.tournaments
    where id=target_tournament_id and club_id=target_club_id)
  then raise exception 'Tournament not found' using errcode='42501'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'team_id',t.id,
      'sources',coalesce((
        select jsonb_agg(distinct evidence.source order by evidence.source)
        from (
          select 'stripe'::text as source
          from public.tournament_stripe_payment_attempts s
          where s.team_id=t.id and s.club_id=target_club_id
            and s.tournament_id=target_tournament_id and s.livemode
          union all
          select 'helloasso'::text
          from pilotoki_payment_private.helloasso_tournament_attempts h
          where h.team_id=t.id and h.club_id=target_club_id
            and h.tournament_id=target_tournament_id and h.environment='production'
          union all
          select 'manual'::text
          from public.tournament_manual_receipts m
          where m.team_id=t.id and m.club_id=target_club_id
            and m.tournament_id=target_tournament_id
        ) evidence
      ),'[]'::jsonb)
    ) order by t.id)
    from public.tournament_teams t where t.tournament_id=target_tournament_id
  ),'[]'::jsonb);
end;
$$;
revoke all on function public.admin_list_tournament_payment_sources_for_club(uuid,uuid) from public,anon,authenticated;
grant execute on function public.admin_list_tournament_payment_sources_for_club(uuid,uuid) to authenticated;
