begin;

-- Keep the player's legal/contact identity intact. A nickname is tournament
-- presentation only and never participates in account or duplicate matching.
alter table public.tournament_team_players
  add column if not exists nickname text not null default '';
alter table public.tournament_team_players
  add constraint tournament_team_players_nickname_check
  check (nickname = btrim(nickname) and char_length(nickname) <= 40
    and nickname !~ '[[:cntrl:]]');

-- Use the same normalized name matcher for surname-first, first-name-first,
-- accents, spaces, apostrophes and hyphens. No LIKE wildcards from user input.
create or replace function pilotoki_private.tournament_partner_candidates(
  target_tournament_id uuid
)
returns table (
  candidate_id uuid, member_id uuid, profile_id uuid,
  first_name text, last_name text, club_name text,
  has_email boolean, has_phone boolean, is_network_account boolean
)
language sql stable security definer set search_path = ''
as $$
  with target as (
    select t.id, t.club_id, t.audience
    from public.tournaments t
    where t.id = target_tournament_id and auth.uid() is not null
      and public.tournament_registration_is_open(t.id)
      and pilotoki_private.tournament_visible_to_current_actor(t.id)
  ), actor as (
    select p.id, p.member_id, p.sport_player_id
    from public.profiles p where p.id = auth.uid()
  ), local_members as (
    select m.id, m.first_name, m.last_name, c.name,
      nullif(btrim(m.email), '') is not null as has_email,
      nullif(btrim(m.phone), '') is not null as has_phone
    from target t
    join public.club_members m on m.club_id = t.club_id and m.is_active
    join public.clubs c on c.id = m.club_id
    cross join actor a
    where m.id is distinct from a.member_id
      and (a.sport_player_id is null or m.sport_player_id is distinct from a.sport_player_id)
      and (t.audience <> 'internal' or pilotoki_private.tournament_member_is_licensed(m.id, t.club_id))
  ), network_accounts as (
    select p.id,
      coalesce(nullif(btrim(m.first_name), ''), nullif(btrim(p.first_name), '')) as first_name,
      coalesce(nullif(btrim(m.last_name), ''), nullif(btrim(p.last_name), '')) as last_name,
      coalesce(c.name, '') as club_name
    from target t
    cross join actor a
    join public.profiles p on p.id <> a.id
      and (a.sport_player_id is null or p.sport_player_id is distinct from a.sport_player_id)
    join auth.users u on u.id = p.id and u.email_confirmed_at is not null
      and nullif(btrim(u.email), '') is not null
      and lower(btrim(u.email)) = lower(btrim(p.email))
    left join lateral (
      select cm.id, cm.club_id, cm.first_name, cm.last_name
      from public.club_members cm
      where cm.is_active and (cm.id = p.member_id
        or (p.sport_player_id is not null and cm.sport_player_id = p.sport_player_id))
      order by (cm.id = p.member_id) desc, cm.updated_at desc, cm.id
      limit 1
    ) m on true
    left join public.clubs c on c.id = m.club_id
    where t.audience = 'external'
      -- Prefer the local licence instead of returning the same person twice.
      and public.profile_club_member_id(p.id, t.club_id) is null
  )
  select m.id, m.id, null::uuid, m.first_name, m.last_name, m.name,
    m.has_email, m.has_phone, false
  from local_members m
  union all
  select p.id, null::uuid, p.id, p.first_name, p.last_name, p.club_name,
    false, false, true
  from network_accounts p
  where p.first_name is not null and p.last_name is not null
$$;
revoke all on function pilotoki_private.tournament_partner_candidates(uuid) from public, anon, authenticated;

create or replace function public.search_tournament_partner_candidates(
  target_tournament_id uuid, search_text text
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  normalized_search text := public.normalize_member_identity(coalesce(search_text, ''));
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode = '42501'; end if;
  if char_length(normalized_search) < 2 or char_length(normalized_search) > 100 then
    return '[]'::jsonb;
  end if;
  if not public.tournament_registration_is_open(target_tournament_id)
    or not pilotoki_private.tournament_visible_to_current_actor(target_tournament_id) then
    return '[]'::jsonb;
  end if;
  if not exists (
    select 1 from public.tournament_teams t
    where t.tournament_id = target_tournament_id and t.submitted_by = auth.uid()
      and t.status <> 'withdrawn'
  ) then
    perform pilotoki_private.require_tournament_registration_access(target_tournament_id);
  end if;
  return coalesce((
    select jsonb_agg(to_jsonb(candidate) order by candidate.rank, candidate.last_name, candidate.first_name, candidate.candidate_id)
    from (
      select c.*,
        case
          when strpos(public.normalize_member_identity(concat_ws(' ', c.last_name, c.first_name)), normalized_search) = 1
            or strpos(public.normalize_member_identity(concat_ws(' ', c.first_name, c.last_name)), normalized_search) = 1
          then 0 else 1 end as rank
      from pilotoki_private.tournament_partner_candidates(target_tournament_id) c
      where strpos(public.normalize_member_identity(concat_ws(' ', c.first_name, c.last_name)), normalized_search) > 0
         or strpos(public.normalize_member_identity(concat_ws(' ', c.last_name, c.first_name)), normalized_search) > 0
      order by rank, c.last_name, c.first_name, c.candidate_id
      limit 15
    ) candidate
  ), '[]'::jsonb);
end;
$$;
revoke all on function public.search_tournament_partner_candidates(uuid,text) from public, anon, authenticated;
grant execute on function public.search_tournament_partner_candidates(uuid,text) to authenticated;

-- Public presentation helper: no name substitution in source columns.
create or replace function public.tournament_team_public_label(target_team_id uuid)
returns text
language sql stable security definer set search_path = ''
as $$
  select coalesce(nullif(string_agg(
    coalesce(nullif(btrim(player.nickname), ''), nullif(btrim(concat_ws(' ', player.first_name, player.last_name)), '')),
    ' / ' order by player.display_order
  ), ''), 'Équipe')
  from public.tournament_team_players player
  where player.team_id = target_team_id
$$;

create or replace function public.tournament_players_with_clubs(target_team_id uuid, base_players jsonb)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(
    player_item.value || jsonb_build_object(
      'club_name', coalesce(stored_player.club_name, ''),
      'nickname', coalesce(stored_player.nickname, '')
    ) order by player_item.ordinality
  ), '[]'::jsonb)
  from jsonb_array_elements(coalesce(base_players, '[]'::jsonb))
    with ordinality as player_item(value, ordinality)
  left join public.tournament_team_players stored_player
    on stored_player.team_id = target_team_id
   and stored_player.role::text = player_item.value->>'role'
$$;

commit;
