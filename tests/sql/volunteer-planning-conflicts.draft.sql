-- Read current published sport calendar; return only categories (no opponents,
-- foreign clubs, match identifiers or private schedule details). These helpers
-- are private and are called only by already-authorized planning RPCs.
create function volunteer_private.published_tournament_windows()
returns table(match_id uuid,club_id uuid,tournament_id uuid,resource_id uuid,starts_at timestamptz,ends_at timestamptz,team_a_id uuid,team_b_id uuid)
language sql stable security invoker set search_path='' as $$
  select distinct m.id,t.club_id,t.id,r.id,e.starts_at,e.ends_at,m.team_a_id,m.team_b_id
  from public.tournament_matches m join public.tournaments t on t.id=m.tournament_id
  join public.tournament_match_events l on l.match_id=m.id
  join public.events e on e.id=l.event_id and e.club_id=t.club_id
  join public.event_resources er on er.event_id=e.id
  join public.reservable_resources r on r.id=er.resource_id and r.club_id=t.club_id
  join public.calendar_occupations o on o.id=er.calendar_occupation_id and o.resource_id=r.id and o.starts_at=e.starts_at and o.ends_at=e.ends_at
  where t.status not in ('archived','cancelled') and e.publication_status='published' and e.archived_at is null and o.cancelled_at is null;
$$;

create function volunteer_private.busy_sources(target_profile_id uuid,window_start timestamptz,window_end timestamptz,ignore_event_id uuid,ignore_referee_shift_id uuid default null)
returns text[] language sql stable security invoker set search_path='' as $$
  with actor as (
    select p.id,p.member_id,p.sport_player_id,u.email from public.profiles p left join auth.users u on u.id=p.id and u.email_confirmed_at is not null where p.id=target_profile_id
  ), player_tournament as (
    select 1 from actor a
    join public.tournament_team_players p on true
    join public.tournament_teams team on team.id=p.team_id and team.status in ('pending','accepted')
    join volunteer_private.published_tournament_windows() w on w.tournament_id=team.tournament_id and team.id in (w.team_a_id,w.team_b_id)
    left join public.club_members cm on cm.id=p.member_id and cm.club_id=w.club_id
    left join public.tournament_external_player_identities ext on ext.id=p.external_identity_id
    where w.starts_at<window_end and w.ends_at>window_start and (
      (cm.id is not null and (cm.id=a.member_id or (a.sport_player_id is not null and a.sport_player_id=cm.sport_player_id)))
      or (ext.status='verified' and ext.profile_id=a.id)
      or (p.external_identity_id is null and nullif(btrim(a.email),'') is not null and lower(btrim(p.email))=lower(btrim(a.email)))
    ) limit 1
  ), player_championship as (
    select 1 from actor a
    join public.championship_players p on ((p.profile_id=a.id and p.link_status in ('claimed','verified')) or (p.sport_player_id is not null and p.sport_player_id=a.sport_player_id))
    join public.championship_team_players tp on tp.player_id=p.id
    join public.championship_matches m on tp.team_id in (m.team1_id,m.team2_id)
    join public.championship_divisions d on d.id=m.division_id
    join public.championships c on c.id=d.championship_id and c.status='active'
    cross join lateral public.championship_match_effective_schedule(m.id) s
    where m.status not in ('cancelled','forfeit') and m.score_raw is null and m.score_team1 is null and m.score_team2 is null and s.starts_at is not null
      and (case when s.source='import_date_only' then date_trunc('day',s.starts_at at time zone 'Europe/Paris') at time zone 'Europe/Paris' else s.starts_at end)<window_end
      and (case when s.source='import_date_only' then (date_trunc('day',s.starts_at at time zone 'Europe/Paris')+interval '1 day') at time zone 'Europe/Paris' else s.ends_at end)>window_start
    limit 1
  ), referee as (
    select 1 from public.referee_slot_assignments r where r.referee_profile_id=target_profile_id and r.starts_at<window_end and r.ends_at>window_start and not exists(select 1 from volunteer_private.referee_links l where l.official_id=r.id and l.shift_id=ignore_referee_shift_id and volunteer_private.owns_referee(l,r)) and (
      exists(select 1 from volunteer_private.published_tournament_windows() w join public.tournaments t on t.id=w.tournament_id and t.refereeing_enabled where w.club_id=r.club_id and w.resource_id=r.resource_id and w.starts_at=r.starts_at and w.ends_at=r.ends_at)
      or exists(select 1 from public.reservations rv join public.reservable_resources rs on rs.id=rv.resource_id and rs.club_id=r.club_id join public.championship_matches m on m.id=rv.championship_match_id and m.status not in ('cancelled','forfeit') where rv.resource_id=r.resource_id and rv.starts_at=r.starts_at and rv.ends_at=r.ends_at and rv.status in ('pending','confirmed'))
    ) limit 1
  ), other_mission as (
    select 1 from volunteer_private.assignments a join volunteer_private.shifts s on s.id=a.shift_id and s.club_id=a.club_id where a.profile_id=target_profile_id and s.event_id is distinct from ignore_event_id and s.starts_at<window_end and s.ends_at>window_start and volunteer_private.valid_assignment(a,s) limit 1
  )
  select array_remove(array[
    case when exists(select 1 from player_tournament) then 'tournament' end,
    case when exists(select 1 from player_championship) then 'championship' end,
    case when exists(select 1 from referee) then 'refereeing' end,
    case when exists(select 1 from other_mission) then 'volunteer' end
  ],null);
$$;
revoke all on function volunteer_private.published_tournament_windows(),volunteer_private.busy_sources(uuid,timestamptz,timestamptz,uuid,uuid) from public,anon,authenticated;

-- Only current positive responders are examined. Their nominal answer remains
-- unchanged; conflicts are returned independently and can disappear on a report.
create or replace function volunteer_private.admin_availability(target_club_id uuid,target_event_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c volunteer_private.availability_campaigns;
begin
  perform volunteer_private.require_admin(target_club_id);
  if not exists(select 1 from volunteer_private.events where club_id=target_club_id and id=target_event_id and tournament_id is not null) then raise exception 'Tournoi non autorisé' using errcode='42501'; end if;
  select * into c from volunteer_private.availability_campaigns where club_id=target_club_id and event_id=target_event_id;
  return jsonb_build_object('campaign',case when c.event_id is null then null else jsonb_build_object('closes_at',c.closes_at,'open',volunteer_private.campaign_open(c)) end,
    'sessions',coalesce((select jsonb_agg(to_jsonb(s) order by s.starts_at) from volunteer_private.tournament_sessions(target_club_id,target_event_id) s where s.starts_at>now()),'[]'::jsonb),
    'responses',coalesce((select jsonb_agg(jsonb_build_object('profile_id',r.profile_id,'starts_at',r.starts_at,'ends_at',r.ends_at,'available',r.available,'conflicts',case when r.available then volunteer_private.busy_sources(r.profile_id,r.starts_at,r.ends_at,target_event_id) else array[]::text[] end)) from volunteer_private.availability_responses r join volunteer_private.tournament_sessions(target_club_id,target_event_id) s on s.starts_at=r.starts_at and s.ends_at=r.ends_at where r.club_id=target_club_id and r.event_id=target_event_id and s.starts_at>now() and volunteer_private.response_valid(r)),'[]'::jsonb));
end;
$$;
