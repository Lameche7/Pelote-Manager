begin;
create or replace function pilotoki_private.tournament_visible_to_current_actor(target_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
 select exists(
  select 1 from public.tournaments t where t.id=target_id
  and (t.audience='external' or (
    auth.uid() is not null and (
      pilotoki_private.tournament_member_is_licensed(public.profile_club_member_id(auth.uid(),t.club_id),t.club_id)
      or coalesce(public.can_administer_club(t.club_id,'tournaments.manage'),false)
      or coalesce(pilotoki_private.has_active_platform_lease(auth.uid(),t.club_id),false)
    )
  ))
 );
$$;
revoke all on function pilotoki_private.tournament_visible_to_current_actor(uuid) from public,anon,authenticated;
CREATE OR REPLACE FUNCTION public.get_public_tournament(target_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_club_id uuid;
  result jsonb;
begin
  select tournament.club_id
  into target_club_id
  from public.tournaments as tournament
  where tournament.id = target_id;

  if target_club_id is null then
    return null;
  end if;

  perform public.sync_tournament_registration_states(target_club_id);

  select jsonb_build_object(
    'id', tournament.id,
    'name', tournament.name,
    'description', tournament.description,
    'rules', tournament.rules,
    'starts_on', tournament.starts_on,
    'ends_on', tournament.ends_on,
    'registration_opens_at', tournament.registration_opens_at,
    'registration_closes_at', tournament.registration_closes_at,
    'status', tournament.status,
    'can_register', public.tournament_registration_is_open(tournament.id),
    'series', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', series.id,
            'name', series.name,
            'capacity', series.capacity,
            'accepted_count', (
              select count(*)
              from public.tournament_teams as accepted_team
              where accepted_team.series_id = series.id
                and accepted_team.status = 'accepted'
            ),
            'remaining_slots', greatest(
              series.capacity - public.tournament_series_reserved_count(series.id, null),
              0
            )
          )
          order by series.display_order, series.name
        ),
        '[]'::jsonb
      )
      from public.tournament_series as series
      where series.tournament_id = tournament.id
        and series.enabled
    ),
    'play_windows', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', play_window.id,
            'weekday', play_window.weekday,
            'opens_at', play_window.opens_at,
            'closes_at', play_window.closes_at
          )
          order by play_window.display_order, play_window.weekday, play_window.opens_at
        ),
        '[]'::jsonb
      )
      from public.tournament_play_windows as play_window
      where play_window.tournament_id = tournament.id
    ),
    'teams', (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id', team.id,
            'series_id', team.series_id,
            'series_name', series.name,
            'players', (
              select coalesce(
                jsonb_agg(
                  jsonb_build_object(
                    'first_name', player.first_name,
                    'last_name', player.last_name,
                    'role', player.role
                  )
                  order by player.display_order
                ),
                '[]'::jsonb
              )
              from public.tournament_team_players as player
              where player.team_id = team.id
            )
          )
          order by series.display_order, team.registered_at, team.id
        ),
        '[]'::jsonb
      )
      from public.tournament_teams as team
      join public.tournament_series as series on series.id = team.series_id
      where team.tournament_id = tournament.id
        and team.status = 'accepted'
    )
  )
  into result
  from public.tournaments as tournament
  where tournament.id = target_id
    and tournament.status not in ('preparation', 'configuration', 'cancelled')
    and pilotoki_private.tournament_visible_to_current_actor(tournament.id);

  return result;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.list_public_tournaments()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_club_id uuid;
begin
  for target_club_id in
    select distinct tournament.club_id
    from public.tournaments as tournament
    where tournament.status in ('configuration', 'registrations_open')
  loop
    perform public.sync_tournament_registration_states(target_club_id);
  end loop;

  return (
    select coalesce(
      jsonb_agg(
        jsonb_build_object(
          'id', tournament.id,
          'name', tournament.name,
          'description', tournament.description,
          'starts_on', tournament.starts_on,
          'ends_on', tournament.ends_on,
          'registration_opens_at', tournament.registration_opens_at,
          'registration_closes_at', tournament.registration_closes_at,
          'status', tournament.status,
          'team_count', (
            select count(*)
            from public.tournament_teams as team
            where team.tournament_id = tournament.id
              and team.status = 'accepted'
          ),
          'series', (
            select coalesce(
              jsonb_agg(
                jsonb_build_object(
                  'id', series.id,
                  'name', series.name,
                  'capacity', series.capacity,
                  'accepted_count', (
                    select count(*)
                    from public.tournament_teams as accepted_team
                    where accepted_team.series_id = series.id
                      and accepted_team.status = 'accepted'
                  ),
                  'remaining_slots', greatest(
                    series.capacity - public.tournament_series_reserved_count(series.id, null),
                    0
                  )
                )
                order by series.display_order, series.name
              ),
              '[]'::jsonb
            )
            from public.tournament_series as series
            where series.tournament_id = tournament.id
              and series.enabled
          )
        )
        order by tournament.starts_on desc, tournament.name
      ),
      '[]'::jsonb
    )
    from public.tournaments as tournament
    where pilotoki_private.tournament_visible_to_current_actor(tournament.id)
      and tournament.status not in ('preparation', 'configuration', 'cancelled')
  );
end;
$function$
;
CREATE OR REPLACE FUNCTION public.list_public_tournaments_for_club(target_slug text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_club_id uuid;
begin
  select club.id
  into target_club_id
  from public.clubs as club
  where club.slug = nullif(btrim(target_slug), '')
  limit 1;

  if target_club_id is null then
    return '[]'::jsonb;
  end if;

  perform public.sync_tournament_registration_states(target_club_id);

  return (
    select coalesce(
      jsonb_agg(
        jsonb_build_object(
          'id', tournament.id,
          'name', tournament.name,
          'description', tournament.description,
          'starts_on', tournament.starts_on,
          'ends_on', tournament.ends_on,
          'registration_opens_at', tournament.registration_opens_at,
          'registration_closes_at', tournament.registration_closes_at,
          'status', tournament.status,
          'team_count', (
            select count(*)
            from public.tournament_teams as team
            where team.tournament_id = tournament.id
              and team.status = 'accepted'
          ),
          'series', (
            select coalesce(
              jsonb_agg(
                jsonb_build_object(
                  'id', series.id,
                  'name', series.name,
                  'capacity', series.capacity,
                  'accepted_count', (
                    select count(*)
                    from public.tournament_teams as accepted_team
                    where accepted_team.series_id = series.id
                      and accepted_team.status = 'accepted'
                  ),
                  'remaining_slots', greatest(
                    series.capacity
                      - public.tournament_series_reserved_count(series.id, null),
                    0
                  )
                )
                order by series.display_order, series.name
              ),
              '[]'::jsonb
            )
            from public.tournament_series as series
            where series.tournament_id = tournament.id
              and series.enabled
          )
        )
        order by tournament.starts_on desc, tournament.name
      ),
      '[]'::jsonb
    )
    from public.tournaments as tournament
    where tournament.club_id = target_club_id
      and pilotoki_private.tournament_visible_to_current_actor(tournament.id)
      and tournament.status not in (
        'preparation',
        'configuration',
        'cancelled'
      )
  );
end;
$function$
;
commit;
