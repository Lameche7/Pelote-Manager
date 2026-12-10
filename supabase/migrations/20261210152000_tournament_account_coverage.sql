begin;

-- Keep the audit read-only, exclude partner-owned accounts from suggestions,
-- and rank a matching real name ahead of a mismatching shared email.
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
              and (pr.id=p.submitted_by or (other.external_identity_id is null
                and nullif(btrim(other.email),'') is not null
                and lower(btrim(other.email))=lower(btrim(pr.email))))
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

create or replace function public.admin_list_tournament_account_audit_v2(
  target_tournament_id uuid, target_club_id uuid default null
) returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  current_club uuid := pilotoki_private.require_tournament_account_audit_scope(target_tournament_id,target_club_id);
  imported jsonb;
  native jsonb;
begin
  imported := case when target_club_id is null then public.admin_list_tournament_account_audit(target_tournament_id)
    else public.admin_list_tournament_account_audit_for_club(current_club,target_tournament_id) end;

  -- Imported identities may participate in several teams. Flag a confirmed,
  -- exact-name candidate only if at least one active participation lacks access.
  select coalesce(jsonb_agg(imported_row.item || jsonb_build_object(
    'needsLink', imported_row.item->>'status' is distinct from 'recognized'
      and exists (
        select 1
        from jsonb_array_elements(coalesce(imported_row.item->'candidates','[]'::jsonb)) candidate
        join public.profiles pr on pr.id=(candidate->>'id')::uuid
        join auth.users u on u.id=pr.id
        where u.email_confirmed_at is not null
          and nullif(btrim(u.email),'') is not null
          and lower(btrim(u.email))=lower(btrim(pr.email))
          and nullif(public.normalize_member_identity(imported_row.item->>'firstName'),'') is not null
          and nullif(public.normalize_member_identity(imported_row.item->>'lastName'),'') is not null
          and public.normalize_member_identity(candidate->>'firstName')=public.normalize_member_identity(imported_row.item->>'firstName')
          and public.normalize_member_identity(candidate->>'lastName')=public.normalize_member_identity(imported_row.item->>'lastName')
          and exists (
            select 1
            from public.tournament_team_players p
            join public.tournament_teams t on t.id=p.team_id and t.tournament_id=p.tournament_id
            where p.external_identity_id=(imported_row.item->>'externalIdentityId')::uuid
              and p.tournament_id=target_tournament_id and t.status in ('pending','accepted')
              and not public.tournament_profile_is_linked_to_team(t.id,pr.id)
          )
      )
  ) order by imported_row.ordinality),'[]'::jsonb)
  into imported
  from jsonb_array_elements(coalesce(imported,'[]'::jsonb)) with ordinality as imported_row(item,ordinality);

  select coalesce(jsonb_agg(jsonb_build_object(
    'playerId',p.id, 'externalIdentityId',null, 'firstName',p.first_name, 'lastName',p.last_name,
    'sharedEmail', exists(select 1 from public.tournament_team_players peer
      where peer.team_id=p.team_id and peer.id<>p.id and nullif(btrim(p.email),'') is not null
        and lower(btrim(peer.email))=lower(btrim(p.email))),
    'needsLink', not coalesce((c.items->0->>'recognized')::boolean,false)
      and exists(select 1 from jsonb_array_elements(c.items) candidate
        where coalesce((candidate->>'exactName')::boolean,false)
          and coalesce((candidate->>'emailConfirmed')::boolean,false)
          and not coalesce((candidate->>'hasTeamAccess')::boolean,false)),
    'status',case
      when coalesce((c.items->0->>'recognized')::boolean,false) then 'recognized'
      when coalesce((c.items->0->>'strongMatch')::boolean,false)
        and not coalesce((c.items->0->>'emailConfirmed')::boolean,false)
        and jsonb_array_length(c.items)=1 then 'pending_confirmation'
      when jsonb_array_length(c.items)>0 then 'probable'
      else 'unmatched' end,
    'linkedProfile',case when coalesce((c.items->0->>'recognized')::boolean,false) then c.items->0 else null end,
    'participations',jsonb_build_array(jsonb_build_object('teamId',t.id,'seriesName',s.name,
      'role',p.role,'partnerName',coalesce(nullif(other.nickname,''),concat_ws(' ',other.first_name,other.last_name)))),
    'candidates',c.items
  ) order by public.normalize_member_identity(p.last_name),public.normalize_member_identity(p.first_name),p.id),'[]'::jsonb)
  into native
  from public.tournament_team_players p
  join public.tournament_teams t on t.id=p.team_id and t.tournament_id=p.tournament_id
  join public.tournament_series s on s.id=t.series_id and s.tournament_id=t.tournament_id
  left join lateral (select o.first_name,o.last_name,o.nickname from public.tournament_team_players o
    where o.team_id=t.id and o.id<>p.id order by o.display_order,o.id limit 1) other on true
  cross join lateral (select pilotoki_private.native_tournament_account_candidates(target_tournament_id,p.id,current_club) items) c
  where p.tournament_id=target_tournament_id and t.status in ('pending','accepted')
    and p.external_identity_id is null;
  return coalesce(imported,'[]'::jsonb) || native;
end;
$$;
revoke all on function public.admin_list_tournament_account_audit_v2(uuid,uuid) from public, anon, authenticated;
grant execute on function public.admin_list_tournament_account_audit_v2(uuid,uuid) to authenticated;


-- One RPC returns both the audit and the coverage computed from the actual
-- team access predicate, not from the number of email suggestions.
create or replace function public.admin_list_tournament_account_audit_v3(
  target_tournament_id uuid, target_club_id uuid default null
) returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  current_club uuid := pilotoki_private.require_tournament_account_audit_scope(target_tournament_id,target_club_id);
  audit jsonb;
  coverage jsonb;
begin
  audit := public.admin_list_tournament_account_audit_v2(target_tournament_id,target_club_id);
  with active_teams as materialized (
    select t.id,t.submitted_by
    from public.tournament_teams t
    join public.tournaments tour on tour.id=t.tournament_id
    where t.tournament_id=target_tournament_id and tour.club_id=current_club
      and t.status in ('pending','accepted')
  ), native_matches as (
    select (a->>'playerId')::uuid player_id,(a->'linkedProfile'->>'id')::uuid profile_id
    from jsonb_array_elements(audit) a
    where a->>'playerId' is not null and a->>'status'='recognized'
  ), player_matches as (
    select p.id,p.team_id,case when i.status='verified' then i.profile_id else n.profile_id end profile_id
    from public.tournament_team_players p
    join active_teams t on t.id=p.team_id
    left join native_matches n on n.player_id=p.id
    left join public.tournament_external_player_identities i on i.id=p.external_identity_id
    where p.tournament_id=target_tournament_id
  ), confirmed_profiles as materialized (
    select pr.id,pr.email from public.profiles pr join auth.users u on u.id=pr.id
    where u.email_confirmed_at is not null and nullif(btrim(u.email),'') is not null
      and lower(btrim(u.email))=lower(btrim(pr.email))
  ), confirmed_players as (
    select distinct p.team_id,p.profile_id
    from player_matches p join confirmed_profiles cp on cp.id=p.profile_id
    where public.tournament_profile_is_linked_to_team(p.team_id,p.profile_id)
  ), team_players as materialized (
    select p.team_id,p.member_id,p.external_identity_id,p.email
    from public.tournament_team_players p
    join active_teams t on t.id=p.team_id
  ), member_profiles as materialized (
    select cp.id,public.profile_club_member_id(cp.id,current_club) as member_id
    from confirmed_profiles cp
    where exists(select 1 from team_players p where p.member_id is not null)
  ), team_access_candidates as (
    -- Team access is independent of identifying the actual player.
    select t.id as team_id,cp.id as profile_id
    from active_teams t join confirmed_profiles cp on cp.id=t.submitted_by
    union
    select team_id,profile_id from confirmed_players
    union
    select p.team_id,cp.id
    from team_players p
    join confirmed_profiles cp on lower(btrim(cp.email))=lower(btrim(p.email))
    where p.external_identity_id is null and nullif(btrim(p.email),'') is not null
    union
    select p.team_id,mp.id
    from team_players p join member_profiles mp on mp.member_id=p.member_id
  ), covered_teams as (
    select distinct c.team_id
    from team_access_candidates c
    where public.tournament_profile_is_linked_to_team(c.team_id,c.profile_id)
  )
  select jsonb_build_object(
    'totalTeams',(select count(*) from active_teams),
    'coveredTeams',(select count(*) from covered_teams),
    'totalParticipations',(select count(*) from player_matches),
    'coveredParticipations',(select count(*) from confirmed_players),
    'needsLink',(select count(*) from jsonb_array_elements(audit) a where coalesce((a->>'needsLink')::boolean,false))
  ) into coverage;
  return jsonb_build_object('items',audit,'coverage',coverage);
end;
$$;
revoke all on function public.admin_list_tournament_account_audit_v3(uuid,uuid) from public, anon, authenticated;
grant execute on function public.admin_list_tournament_account_audit_v3(uuid,uuid) to authenticated;

commit;
