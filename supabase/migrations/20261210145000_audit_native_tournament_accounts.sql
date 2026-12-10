begin;

-- Keep the existing imported-identity audit intact. Native registrations
-- already grant access through their submitter, licence or matching email.
-- Auditing them must never manufacture identities or change permissions.
create or replace function pilotoki_private.require_tournament_account_audit_scope(
  target_tournament_id uuid, requested_club_id uuid
) returns uuid
language plpgsql stable security definer set search_path = ''
as $$
declare
  current_club uuid := coalesce(requested_club_id, public.admin_current_club_id());
begin
  if auth.uid() is null or current_club is null or not coalesce(
    case when requested_club_id is null
      then public.has_club_permission(current_club, 'tournaments.manage')
      else public.can_administer_club(current_club, 'tournaments.manage')
        or pilotoki_private.has_active_platform_lease(auth.uid(), current_club)
    end, false)
  then raise exception 'Forbidden' using errcode = '42501'; end if;
  if not exists (select 1 from public.tournaments t
    where t.id=target_tournament_id and t.club_id=current_club)
  then raise exception 'Tournament not found' using errcode='P0002'; end if;
  return current_club;
end;
$$;
revoke all on function pilotoki_private.require_tournament_account_audit_scope(uuid,uuid) from public, anon, authenticated;

-- Candidates are limited to evidence from this specific player row, never a
-- searchable directory of the entire network. Contact data stays admin-only.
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
    select pr.id, pr.email, pr.display_name,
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
    where (nullif(btrim(p.email),'') is not null and lower(btrim(p.email))=lower(btrim(pr.email)))
      or (public.normalize_member_identity(coalesce(nullif(btrim(pr.first_name),''),cm.first_name,''))=public.normalize_member_identity(p.first_name)
        and public.normalize_member_identity(coalesce(nullif(btrim(pr.last_name),''),cm.last_name,''))=public.normalize_member_identity(p.last_name))
      or (p.member_id is not null and cm.id=p.member_id)
  ), candidates as (
    select *, coalesce(member_match,false) or (coalesce(name_match,false)
      and (coalesce(email_match,false) or coalesce(submitter_match,false))) as strong_match
    from evidence
  ), ranked as (
    select *, count(*) filter(where strong_match and confirmed) over () as strong_confirmed_count
    from candidates
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', id, 'email', email, 'firstName', first_name, 'lastName', last_name,
    'displayName', display_name, 'emailConfirmed', coalesce(confirmed,false),
    'exactName', coalesce(name_match,false),
    'matchReason', case when email_match then 'email' else 'name' end,
    'strongMatch', strong_match,
    'recognized', strong_match and confirmed and strong_confirmed_count=1,
    'matchRank', case when strong_match and confirmed then 0 when strong_match then 1
      when email_match then 2 else 3 end
  ) order by case when strong_match and confirmed then 0 when strong_match then 1 when email_match then 2 else 3 end, last_name, first_name,id), '[]'::jsonb)
  from (select * from ranked order by
    case when strong_match and confirmed then 0 when strong_match then 1 when email_match then 2 else 3 end,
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
  select coalesce(jsonb_agg(jsonb_build_object(
    'playerId',p.id, 'externalIdentityId',null, 'firstName',p.first_name, 'lastName',p.last_name,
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

create or replace function public.admin_search_native_tournament_account_candidates(
  target_tournament_id uuid, target_player_id uuid, target_club_id uuid default null,
  search_term text default ''
) returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  current_club uuid := pilotoki_private.require_tournament_account_audit_scope(target_tournament_id,target_club_id);
  query_text text := lower(btrim(coalesce(search_term,'')));
begin
  return coalesce((select jsonb_agg(c.value order by c.ordinality)
    from jsonb_array_elements(pilotoki_private.native_tournament_account_candidates(target_tournament_id,target_player_id,current_club))
      with ordinality c(value,ordinality)
    where query_text='' or strpos(lower(concat_ws(' ',c.value->>'firstName',c.value->>'lastName',c.value->>'email',c.value->>'displayName')),query_text)>0
  ),'[]'::jsonb);
end;
$$;
revoke all on function public.admin_search_native_tournament_account_candidates(uuid,uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.admin_search_native_tournament_account_candidates(uuid,uuid,uuid,text) to authenticated;

-- A manual link affects only the exact participation chosen by the admin.
-- Never attach an unconfirmed account, overwrite a prior identity, or link a
-- second player in the same series. Existing contact/name/club/payment data
-- are preserved. Normal account recognition requires no database write.
create or replace function public.admin_link_native_tournament_account(
  target_tournament_id uuid, target_player_id uuid, target_profile_id uuid,
  target_club_id uuid default null
) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  current_club uuid := pilotoki_private.require_tournament_account_audit_scope(target_tournament_id,target_club_id);
  player_row public.tournament_team_players%rowtype;
  team_row public.tournament_teams%rowtype;
  new_identity_id uuid;
begin
  perform pg_advisory_xact_lock(hashtextextended('tournament-registration-account:'||target_profile_id::text,0));
  -- Same lock order as registration edits: team, then its player row.
  select t.* into team_row from public.tournament_teams t
    join public.tournament_team_players p on p.team_id=t.id and p.tournament_id=t.tournament_id
    where p.id=target_player_id and t.tournament_id=target_tournament_id
      and t.status in ('pending','accepted') for update of t;
  if team_row.id is null then raise exception 'Participation not found' using errcode='P0002'; end if;
  select p.* into player_row from public.tournament_team_players p
    where p.id=target_player_id and p.team_id=team_row.id and p.tournament_id=target_tournament_id
    for update;
  if player_row.id is null or player_row.external_identity_id is not null
  then raise exception 'Participation not found or already linked' using errcode='P0002'; end if;
  if player_row.member_id is not null and
    public.profile_club_member_id(target_profile_id,current_club) is distinct from player_row.member_id
  then raise exception 'Account does not match the existing licence' using errcode='22023'; end if;
  if not exists (select 1 from jsonb_array_elements(
    pilotoki_private.native_tournament_account_candidates(target_tournament_id,target_player_id,current_club)
  ) c where c->>'id'=target_profile_id::text and coalesce((c->>'emailConfirmed')::boolean,false))
  then raise exception 'Account does not match confirmed participant evidence' using errcode='22023'; end if;
  if exists (
    select 1 from public.tournament_team_players other
    join public.tournament_teams t on t.id=other.team_id and t.tournament_id=other.tournament_id
    left join public.tournament_external_player_identities identity on identity.id=other.external_identity_id
    join public.profiles pr on pr.id=target_profile_id
    where other.tournament_id=target_tournament_id and other.id<>player_row.id
      and t.series_id=team_row.series_id and t.status in ('pending','accepted')
      and (
        (identity.status='verified' and identity.profile_id=pr.id)
        or (other.member_id is not null and other.member_id=public.profile_club_member_id(pr.id,current_club))
        or (other.external_identity_id is null and nullif(btrim(other.email),'') is not null
          and lower(btrim(other.email))=lower(btrim(pr.email)))
        or (t.submitted_by=pr.id and (t.id<>team_row.id or (
          public.normalize_member_identity(other.first_name)=public.normalize_member_identity(pr.first_name)
          and public.normalize_member_identity(other.last_name)=public.normalize_member_identity(pr.last_name)
        )))
      )
  ) then raise exception 'Account already represents another player in this tournament series' using errcode='23505'; end if;
  insert into public.tournament_external_player_identities (
    source,first_name,last_name,first_name_normalized,last_name_normalized,profile_id,status,
    verification_method,verified_at,verified_by
  ) values (
    'pilotoki_registration',player_row.first_name,player_row.last_name,
    public.normalize_member_identity(player_row.first_name),public.normalize_member_identity(player_row.last_name),
    target_profile_id,'verified','admin_manual',now(),auth.uid()
  ) returning id into new_identity_id;
  update public.tournament_team_players set external_identity_id=new_identity_id where id=player_row.id;
  insert into public.tournament_audit_log(tournament_id,action,payload,created_by)
  values(target_tournament_id,'external_identity_admin_linked',jsonb_build_object(
    'externalIdentityId',new_identity_id,'profileId',target_profile_id,'playerId',player_row.id),auth.uid());
  return jsonb_build_object('linked',true,'profileId',target_profile_id,'externalIdentityId',new_identity_id);
end;
$$;
revoke all on function public.admin_link_native_tournament_account(uuid,uuid,uuid,uuid) from public, anon, authenticated;
grant execute on function public.admin_link_native_tournament_account(uuid,uuid,uuid,uuid) to authenticated;

-- A manual association may use a different account email from the original
-- contact address. Do not preselect it as an email-confirmed network search
-- result on registration edits. The existing child-save RPC preserves its
-- verified identity when the player's real name and contact are unchanged.
CREATE OR REPLACE FUNCTION public.get_my_tournament_registration_v4(target_tournament_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
      and identity.verification_method = 'registration_email_match'
  ));
end;
$function$;

revoke all on function public.get_my_tournament_registration_v4(uuid) from public, anon, authenticated;
grant execute on function public.get_my_tournament_registration_v4(uuid) to authenticated;

commit;
