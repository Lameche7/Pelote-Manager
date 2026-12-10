begin;

-- Exclude a distinct partner's exact name even when their duplicate account
-- was neither the submitter nor the email recorded on their own player row.
create or replace function pilotoki_private.native_tournament_account_candidates(
  target_tournament_id uuid, target_player_id uuid, target_club_id uuid
) returns jsonb
language sql stable security definer set search_path = ''
as $$
  with player as (
    select p.*, t.submitted_by
    from public.tournament_team_players p
    join public.tournament_teams t on t.id=p.team_id and t.tournament_id=p.tournament_id
    join public.tournaments tour on tour.id=t.tournament_id
    where p.id=target_player_id and p.tournament_id=target_tournament_id
      and tour.club_id=target_club_id and p.external_identity_id is null
      and t.status in ('pending','accepted')
  ), evidence as (
    select pr.id, pr.email, pr.display_name, p.team_id,
      coalesce(nullif(btrim(pr.first_name),''), cm.first_name,'') as first_name,
      coalesce(nullif(btrim(pr.last_name),''), cm.last_name,'') as last_name,
      (u.email_confirmed_at is not null
        and nullif(btrim(u.email),'') is not null
        and lower(btrim(u.email))=lower(btrim(pr.email))) as confirmed,
      (nullif(btrim(p.email),'') is not null
        and lower(btrim(p.email))=lower(btrim(pr.email))) as email_match,
      (public.normalize_member_identity(coalesce(nullif(btrim(pr.first_name),''),cm.first_name,''))=public.normalize_member_identity(p.first_name)
        and public.normalize_member_identity(coalesce(nullif(btrim(pr.last_name),''),cm.last_name,''))=public.normalize_member_identity(p.last_name)) as name_match,
      (p.member_id is not null and cm.id=p.member_id) as member_match,
      (pr.id=p.submitted_by) as submitter_match
    from player p
    cross join public.profiles pr
    join auth.users u on u.id=pr.id
    -- Most external registrations have no local member_id and the account
    -- already contains both names. Avoid a per-profile licence lookup then.
    left join public.club_members cm on cm.id=case
      when p.member_id is not null or nullif(btrim(pr.first_name),'') is null
        or nullif(btrim(pr.last_name),'') is null
      then public.profile_club_member_id(pr.id,target_club_id)
      else null end
    where ((nullif(btrim(p.email),'') is not null and lower(btrim(p.email))=lower(btrim(pr.email)))
      or (public.normalize_member_identity(coalesce(nullif(btrim(pr.first_name),''),cm.first_name,''))=public.normalize_member_identity(p.first_name)
        and public.normalize_member_identity(coalesce(nullif(btrim(pr.last_name),''),cm.last_name,''))=public.normalize_member_identity(p.last_name))
      or (p.member_id is not null and cm.id=p.member_id))
      -- Never suggest a profile already identified as the other player.
      and not exists (
        select 1 from public.tournament_team_players other
        left join public.tournament_external_player_identities oi on oi.id=other.external_identity_id
        where other.team_id=p.team_id and other.id<>p.id
          and (
            (oi.status='verified' and oi.profile_id=pr.id)
            or (other.member_id is not null and other.member_id=public.profile_club_member_id(pr.id,target_club_id))
            or (
              public.normalize_member_identity(other.first_name)=public.normalize_member_identity(coalesce(nullif(btrim(pr.first_name),''),cm.first_name,''))
              and public.normalize_member_identity(other.last_name)=public.normalize_member_identity(coalesce(nullif(btrim(pr.last_name),''),cm.last_name,''))
              and not (
                public.normalize_member_identity(p.first_name)=public.normalize_member_identity(other.first_name)
                and public.normalize_member_identity(p.last_name)=public.normalize_member_identity(other.last_name)
              )
            )
          )
      )
  ), candidates as (
    select *, public.tournament_profile_is_linked_to_team(team_id,id) as team_access,
      coalesce(member_match,false) or (coalesce(name_match,false)
      and (coalesce(email_match,false) or coalesce(submitter_match,false))) as strong_match
    from evidence
  ), ranked as (
    select *, count(*) filter(where strong_match and confirmed and team_access) over () as strong_confirmed_count
    from candidates
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', id, 'email', email, 'firstName', first_name, 'lastName', last_name,
    'displayName', display_name, 'emailConfirmed', coalesce(confirmed,false),
    'exactName', coalesce(name_match,false),
    'matchReason', case when email_match then 'email' else 'name' end,
    'strongMatch', strong_match,
    'hasTeamAccess', coalesce(team_access,false),
    'recognized', strong_match and confirmed and team_access and strong_confirmed_count=1,
    'matchRank', case when strong_match and confirmed and team_access then 0 when strong_match then 1
      when name_match and confirmed then 2 when name_match then 3 when email_match then 4 else 5 end
  ) order by case when strong_match and confirmed and team_access then 0 when strong_match then 1 when name_match and confirmed then 2 when name_match then 3 when email_match then 4 else 5 end, last_name, first_name,id), '[]'::jsonb)
  from (select * from ranked order by
    case when strong_match and confirmed and team_access then 0 when strong_match then 1 when name_match and confirmed then 2 when name_match then 3 when email_match then 4 else 5 end,
    last_name,first_name,id limit 25) selected
$$;
revoke all on function pilotoki_private.native_tournament_account_candidates(uuid,uuid,uuid) from public, anon, authenticated;

commit;
