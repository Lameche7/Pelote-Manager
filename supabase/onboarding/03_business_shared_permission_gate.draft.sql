-- BUSINESS only; install after 01_business_shared_onboarding.draft.sql.
-- Existing clubs keep their existing module behavior. This is a first layer
-- of enforcement for new shared clubs, not a replacement for per-RPC checks.
begin;

create or replace function pilotoki_private.shared_club_module_enabled(
  target_club_id uuid, module_key text
) returns boolean language sql stable set search_path = ''
as $$
  select case
    when target_club_id is null or module_key is null
      or module_key not in ('tournaments','tournamentPlanning','registrations',
        'tournamentRefereeing','payments','communication','reservations',
        'championships','licences','tv','live','volunteers') then false
    when not exists (
      select 1 from pilotoki_private.shared_club_onboardings
      where club_id=target_club_id
    ) then true
    when exists(select 1 from pilotoki_private.shared_club_onboardings
      where club_id=target_club_id and access_paused) then false
    else coalesce((
      select modules->module_key = 'true'::jsonb
      from pilotoki_private.club_module_profiles where club_id=target_club_id
    ), false)
  end;
$$;
revoke all on function pilotoki_private.shared_club_module_enabled(uuid,text)
  from public,anon,authenticated;

create or replace function pilotoki_private.shared_club_permission_enabled(
  target_club_id uuid, permission_key text
) returns boolean language sql stable set search_path = ''
as $$
  select case
    when target_club_id is null or permission_key is null then false
    when not exists (
      select 1 from pilotoki_private.shared_club_onboardings
      where club_id=target_club_id
    ) then true
    when exists(select 1 from pilotoki_private.shared_club_onboardings
      where club_id=target_club_id and access_paused) then false
    -- Missing profiles fail closed, including for administrative shell access.
    when not exists (
      select 1 from pilotoki_private.club_module_profiles
      where club_id=target_club_id
    ) then false
    when permission_key='tournaments.manage' then
      pilotoki_private.shared_club_module_enabled(target_club_id,'tournaments')
    when permission_key='communication.manage' then
      pilotoki_private.shared_club_module_enabled(target_club_id,'communication')
    when permission_key in ('payments.read','payments.manage') then
      pilotoki_private.shared_club_module_enabled(target_club_id,'payments')
    -- These permissions are shared by multiple features. Preserve the
    -- required infrastructure/referee access; exact actions still need guards.
    when permission_key='reservations.manage' then
      pilotoki_private.shared_club_module_enabled(target_club_id,'reservations')
      or pilotoki_private.shared_club_module_enabled(target_club_id,'tournaments')
      or pilotoki_private.shared_club_module_enabled(target_club_id,'championships')
    when permission_key='championships.manage' then
      pilotoki_private.shared_club_module_enabled(target_club_id,'championships')
      or (pilotoki_private.shared_club_module_enabled(target_club_id,'tournaments')
          and pilotoki_private.shared_club_module_enabled(target_club_id,'tournamentRefereeing'))
    -- The remaining generic rights (settings, club, members, etc.) have
    -- multiple consumers. Do not equate them with a single commercial module.
    else true
  end;
$$;
revoke all on function pilotoki_private.shared_club_permission_enabled(uuid,text)
  from public,anon,authenticated;

-- Preserve existing public signatures/ACLs; both authorization paths must
-- enforce the same rule. A module can remove a right, never grant it.
create or replace function public.has_club_permission(
  target_club_id uuid, target_permission text
) returns boolean language sql stable security definer set search_path = ''
as $$
  select auth.uid() is not null
    and pilotoki_private.shared_club_permission_enabled(target_club_id,target_permission)
    and exists (
      select 1 from public.club_memberships as memberships
      join public.club_roles as roles
        on roles.id=memberships.role_id and roles.club_id=memberships.club_id
      join public.club_role_permissions as grants on grants.role_id=roles.id
      where memberships.club_id=target_club_id
        and memberships.profile_id=auth.uid()
        and grants.permission_key=target_permission
    );
$$;

create or replace function public.my_club_has_permission(
  target_club_id uuid, required_permission text
) returns boolean language sql stable security definer set search_path = ''
as $$
  select public.has_club_permission(target_club_id,required_permission);
$$;

create or replace function public.get_my_club_access()
returns table(club_id uuid,club_name text,permission_keys text[])
language sql stable security definer set search_path = ''
as $$
  select clubs.id,clubs.name,array_agg(grants.permission_key order by grants.permission_key)
  from public.club_memberships as memberships
  join public.clubs as clubs on clubs.id=memberships.club_id
  join public.club_roles as roles on roles.id=memberships.role_id and roles.club_id=clubs.id
  join public.club_role_permissions as grants on grants.role_id=roles.id
  where memberships.profile_id=auth.uid()
    and pilotoki_private.shared_club_permission_enabled(clubs.id,grants.permission_key)
  group by clubs.id,clubs.name;
$$;
-- Preserve the observed legacy ACL: anon can evaluate has_club_permission
-- and get_my_club_access (false / empty), including in public RLS predicates.
revoke all on function public.has_club_permission(uuid,text),
  public.my_club_has_permission(uuid,text), public.get_my_club_access()
  from public;
revoke all on function public.my_club_has_permission(uuid,text) from anon;
grant execute on function public.has_club_permission(uuid,text),
  public.get_my_club_access() to anon,authenticated,service_role;
grant execute on function public.my_club_has_permission(uuid,text)
  to authenticated,service_role;
commit;
