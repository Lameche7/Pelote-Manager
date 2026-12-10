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
      -- Confirmed accounts can exist before a player joins a Pilotoki club.
      -- Restrict discovery to open external tournaments and return no contacts.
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
  search_parts text[];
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
  select coalesce(array_agg(part), '{}'::text[]) into search_parts
  from (
    select public.normalize_member_identity(token) as part
    from regexp_split_to_table(btrim(coalesce(search_text, '')), '[[:space:]]+') token
  ) tokens
  where part <> '';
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
         or (cardinality(search_parts) > 1 and not exists (
           select 1 from unnest(search_parts) part
           where strpos(public.normalize_member_identity(c.first_name), part) = 0
             and strpos(public.normalize_member_identity(c.last_name), part) = 0
         ))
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


-- Only a selected, discoverable network player with a matching confirmed
-- account email can be linked. The email is typed by the registering player;
-- neither search nor error responses disclose it.
create or replace function pilotoki_private.tournament_network_partner(
  target_tournament_id uuid, target_profile_id uuid, supplied_email text
)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select to_jsonb(c)
  from pilotoki_private.tournament_partner_candidates(target_tournament_id) c
  join auth.users u on u.id = c.profile_id
    and u.email_confirmed_at is not null
    and nullif(btrim(supplied_email), '') is not null
    and lower(btrim(u.email)) = lower(btrim(supplied_email))
  where c.profile_id = target_profile_id and c.is_network_account
$$;
revoke all on function pilotoki_private.tournament_network_partner(uuid,uuid,text) from public, anon, authenticated;

-- Network identity conflicts must be checked before the existing registration
-- transaction. Return dates only, never the partner's contact details.
create or replace function pilotoki_private.tournament_network_partner_busy_dates(
  target_tournament_id uuid, target_profile_id uuid
)
returns table(play_date date)
language sql stable security definer set search_path = ''
as $$
  with target as (
    select t.id, t.starts_on, t.ends_on from public.tournaments t
    where t.id = target_tournament_id
  ), partner as (
    select p.id, p.member_id, p.sport_player_id, p.email
    from public.profiles p where p.id = target_profile_id
  )
  select distinct plan.play_date
  from public.tournament_match_planning plan
  join public.tournament_matches m on m.id = plan.match_id
  cross join target t
  cross join partner p
  where m.tournament_id <> t.id
    and plan.play_date between t.starts_on and t.ends_on
    and exists (
      select 1 from public.tournament_team_players player
      left join public.club_members cm on cm.id = player.member_id
      left join public.tournament_external_player_identities identity
        on identity.id = player.external_identity_id and identity.status = 'verified'
      left join public.profiles linked on linked.id = identity.profile_id
      where player.team_id in (m.team_a_id, m.team_b_id)
        and (
          identity.profile_id = p.id
          or (p.member_id is not null and cm.id = p.member_id)
          or (p.sport_player_id is not null and p.sport_player_id = coalesce(cm.sport_player_id, linked.sport_player_id))
          or (player.external_identity_id is null and player.member_id is null
            and nullif(btrim(p.email), '') is not null
            and lower(btrim(player.email)) = lower(btrim(p.email)))
        )
    )
  order by plan.play_date
$$;
revoke all on function pilotoki_private.tournament_network_partner_busy_dates(uuid,uuid) from public, anon, authenticated;

create or replace function public.tournament_registration_busy_dates_v2(
  target_tournament_id uuid, target_partner_member_id uuid,
  target_partner_profile_id uuid, partner_email text
)
returns table(play_date date)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if auth.uid() is null or not public.tournament_registration_is_open(target_tournament_id)
    or not pilotoki_private.tournament_visible_to_current_actor(target_tournament_id)
  then return; end if;
  -- Protected tournaments must not reveal a selected account's busy dates
  -- until the actor has entered the access code (or owns a registration).
  if not exists (
    select 1 from public.tournament_teams t
    where t.tournament_id = target_tournament_id and t.submitted_by = auth.uid()
      and t.status <> 'withdrawn'
  ) then
    perform pilotoki_private.require_tournament_registration_access(target_tournament_id);
  end if;
  return query select d.play_date
    from public.tournament_registration_busy_dates(target_tournament_id, target_partner_member_id) d;
  if target_partner_profile_id is not null and pilotoki_private.tournament_network_partner(
    target_tournament_id, target_partner_profile_id, partner_email
  ) is not null then
    return query select d.play_date
      from pilotoki_private.tournament_network_partner_busy_dates(target_tournament_id, target_partner_profile_id) d;
  end if;
end;
$$;
revoke all on function public.tournament_registration_busy_dates_v2(uuid,uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.tournament_registration_busy_dates_v2(uuid,uuid,uuid,text) to authenticated;

-- Extend the current transaction rather than duplicating capacity, payment,
-- rules acceptance, availability and registration state handling.
create or replace function public.save_my_tournament_registration_v5(
  target_tournament_id uuid, payload jsonb
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  saved_team_id uuid;
  selected_profile_id uuid := nullif(payload->>'partner_profile_id', '')::uuid;
  partner_identity jsonb;
  external_id uuid;
  submitter_nickname text := btrim(coalesce(payload->>'submitter_nickname', ''));
  partner_nickname text := btrim(coalesce(payload->>'partner_nickname', ''));
  submitter_role text := payload->>'submitter_role';
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode = '42501'; end if;
  if jsonb_typeof(payload) is distinct from 'object'
    or char_length(submitter_nickname) > 40 or char_length(partner_nickname) > 40
    or submitter_nickname ~ '[[:cntrl:]]' or partner_nickname ~ '[[:cntrl:]]'
  then raise exception 'Tournament nickname is invalid' using errcode = '22023'; end if;
  if selected_profile_id is not null then
    if not exists (
      select 1 from public.tournament_teams t
      where t.tournament_id = target_tournament_id and t.submitted_by = auth.uid()
        and t.status <> 'withdrawn'
    ) then
      perform pilotoki_private.require_tournament_registration_access(target_tournament_id);
    end if;
    if nullif(payload->>'partner_member_id','') is not null then
      raise exception 'Tournament partner is invalid' using errcode = '22023';
    end if;
    partner_identity := pilotoki_private.tournament_network_partner(
      target_tournament_id, selected_profile_id, payload->>'partner_email'
    );
    if partner_identity is null then
      raise exception 'Tournament partner account could not be confirmed' using errcode = '22023';
    end if;
    -- Serialize account links so two parallel registrations cannot represent
    -- the same account twice in the same series.
    perform pg_advisory_xact_lock(hashtextextended('tournament-registration-account:' || selected_profile_id::text, 0));
    if exists (
      select 1 from public.tournament_teams t
      where t.tournament_id = target_tournament_id
        and t.series_id = nullif(payload->>'series_id','')::uuid
        and t.status in ('pending','accepted')
        and t.submitted_by is distinct from auth.uid()
        and public.tournament_profile_is_linked_to_team(t.id, selected_profile_id)
    ) then
      raise exception 'A player can only belong to one active team per tournament' using errcode = '23505';
    end if;
    payload := payload || jsonb_build_object(
      'partner_first_name', partner_identity->>'first_name',
      'partner_last_name', partner_identity->>'last_name',
      'partner_club_name', coalesce(nullif(partner_identity->>'club_name',''), payload->>'partner_club_name')
    );
    if exists (
      select 1 from jsonb_array_elements(coalesce(payload->'availability_slots','[]'::jsonb)) slot
      join pilotoki_private.tournament_network_partner_busy_dates(target_tournament_id, selected_profile_id) busy
        on busy.play_date = (slot->>'date')::date
    ) then raise exception 'Tournament cross-event busy date' using errcode = '22023'; end if;
  end if;

  saved_team_id := public.save_my_tournament_registration_v4(target_tournament_id, payload);

  if selected_profile_id is not null then
    -- The existing account association model is reused. Do not copy any
    -- cross-club member_id or contact data from another club's licence.
    select i.id into external_id
    from public.tournament_external_player_identities i
    where i.source = 'pilotoki_registration' and i.profile_id = selected_profile_id
      and i.status = 'verified'
      and i.first_name_normalized = public.normalize_member_identity(partner_identity->>'first_name')
      and i.last_name_normalized = public.normalize_member_identity(partner_identity->>'last_name')
    order by i.created_at, i.id limit 1;
    if external_id is null then
      insert into public.tournament_external_player_identities (
        source, first_name, last_name, first_name_normalized, last_name_normalized,
        profile_id, status, verification_method, verified_at
      ) values (
        'pilotoki_registration', partner_identity->>'first_name', partner_identity->>'last_name',
        public.normalize_member_identity(partner_identity->>'first_name'),
        public.normalize_member_identity(partner_identity->>'last_name'),
        selected_profile_id, 'verified', 'registration_email_match', now()
      ) returning id into external_id;
    end if;
    update public.tournament_team_players player
    set external_identity_id = external_id
    where player.team_id = saved_team_id and player.role::text <> submitter_role
      and player.member_id is null;
    if not found then raise exception 'Tournament partner is invalid' using errcode = '22023'; end if;
    -- Repeat the conflict check after writing, in the same transaction.
    if exists (
      select 1 from public.tournament_team_availability_slots a
      join pilotoki_private.tournament_network_partner_busy_dates(target_tournament_id, selected_profile_id) busy
        on busy.play_date = a.play_date
      where a.team_id = saved_team_id
    ) then raise exception 'Tournament cross-event busy date' using errcode = '22023'; end if;
  end if;

  update public.tournament_team_players player
  set nickname = case when player.role::text = submitter_role
    then submitter_nickname else partner_nickname end
  where player.team_id = saved_team_id;
  return saved_team_id;
end;
$$;
revoke all on function public.save_my_tournament_registration_v5(uuid,jsonb) from public, anon, authenticated;
grant execute on function public.save_my_tournament_registration_v5(uuid,jsonb) to authenticated;

-- Only the submitter's private registration payload carries the selected
-- account identifier; public player lists contain no profile IDs.
create or replace function public.get_my_tournament_registration_v4(target_tournament_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  registration jsonb;
begin
  registration := public.get_my_tournament_registration_v3(target_tournament_id);
  if registration is null then return null; end if;
  return registration || jsonb_build_object('players', (
    select coalesce(jsonb_agg(item.value || jsonb_build_object(
      'profile_id', identity.profile_id
    ) order by item.ordinality), '[]'::jsonb)
    from jsonb_array_elements(registration->'players') with ordinality item(value, ordinality)
    left join public.tournament_team_players player on player.team_id = (registration->>'id')::uuid
      and player.role::text = item.value->>'role'
    left join public.tournament_external_player_identities identity on identity.id = player.external_identity_id
      and identity.source = 'pilotoki_registration' and identity.status = 'verified'
  ));
end;
$$;
revoke all on function public.get_my_tournament_registration_v4(uuid) from public, anon, authenticated;
grant execute on function public.get_my_tournament_registration_v4(uuid) to authenticated;

commit;
