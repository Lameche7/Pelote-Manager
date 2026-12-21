\set ON_ERROR_STOP on
-- Run after shared-onboarding-business.sql in the same disposable database.
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
-- Restore the synthetic admin intentionally revoked in the earlier fixture.
insert into public.permissions values ('communication.manage'),('payments.read'),
  ('payments.manage'),('championships.manage') on conflict do nothing;
insert into public.club_role_permissions(role_id,permission_key)
select r.id,p.key from public.club_roles r cross join public.permissions p
where r.key='administrator' on conflict do nothing;
insert into public.club_memberships(club_id,profile_id,role_id)
select club_id,'00000000-0000-0000-0000-000000000012',id
from public.club_roles where key='administrator'
  and club_id=(select id from public.clubs where slug='new-club');
\ir ../../supabase/onboarding/03_business_shared_permission_gate.draft.sql

do $$
declare
  cid uuid := (select id from public.clubs where slug='new-club');
  legacy uuid := '00000000-0000-0000-0000-000000000001';
  admin uuid := '00000000-0000-0000-0000-000000000012';
  original jsonb := (select modules from pilotoki_private.club_module_profiles
    where club_id=(select id from public.clubs where slug='new-club'));
begin
  if has_function_privilege('authenticated','pilotoki_private.shared_club_module_enabled(uuid,text)','execute')
    or has_function_privilege('anon','public.my_club_has_permission(uuid,text)','execute') then
    raise exception 'Unexpected public grant';
  end if;
  perform set_config('request.jwt.claim.sub',admin::text,true);
  if not public.has_club_permission(cid,'tournaments.manage')
    or not public.my_club_has_permission(cid,'tournaments.manage') then
    raise exception 'Enabled tournament access refused';
  end if;
  if public.has_club_permission(cid,'payments.manage')
    or public.my_club_has_permission(cid,'payments.read')
    or public.has_club_permission(cid,'championships.manage')
    or public.has_club_permission(legacy,'tournaments.manage') then
    raise exception 'Disabled feature or foreign club allowed';
  end if;
  if not public.has_club_permission(cid,'reservations.manage') then
    raise exception 'Shared installation hours permission lost';
  end if;
  if exists(select 1 from public.get_my_club_access() a
     where 'payments.manage'=any(a.permission_keys)) then
    raise exception 'Disabled permission advertised';
  end if;
  update pilotoki_private.club_module_profiles
    set modules=original||'{"tournaments":false,"communication":false,"payments":true}'
    where club_id=cid;
  if public.has_club_permission(cid,'tournaments.manage')
    or public.my_club_has_permission(cid,'communication.manage')
    or public.has_club_permission(cid,'reservations.manage')
    or not public.has_club_permission(cid,'payments.manage') then
    raise exception 'Updated profile not enforced';
  end if;
  -- An enabled module cannot grant missing role permissions.
  delete from public.club_role_permissions where permission_key='payments.manage'
    and role_id=(select id from public.club_roles where club_id=cid and key='administrator');
  if public.my_club_has_permission(cid,'payments.manage') then
    raise exception 'Module granted an unassigned permission';
  end if;
  update pilotoki_private.club_module_profiles
    set modules=original||'{"tournamentRefereeing":true}' where club_id=cid;
  if not public.has_club_permission(cid,'championships.manage') then
    raise exception 'Tournament refereeing shared permission lost';
  end if;
  -- Explicit deletion is now refused. As the disposable database owner,
  -- simulate corruption despite that safeguard, then restore it immediately.
  begin
    delete from pilotoki_private.club_module_profiles where club_id=cid;
    raise exception 'Profile deletion was not protected';
  exception when check_violation then null; end;
  alter table pilotoki_private.club_module_profiles disable trigger guard_shared_module_profile;
  delete from pilotoki_private.club_module_profiles where club_id=cid;
  alter table pilotoki_private.club_module_profiles enable trigger guard_shared_module_profile;
  if public.has_club_permission(cid,'admin.dashboard.read')
    or exists(select 1 from public.get_my_club_access()) then
    raise exception 'Missing profile opened access';
  end if;
  insert into pilotoki_private.club_module_profiles values(cid,original);
  -- An existing club keeps its established rights even with no profile.
  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000011',true);
  if not public.has_club_permission(legacy,'payments.manage')
    or public.has_club_permission(cid,'tournaments.manage') then
    raise exception 'Existing club regression or cross-club access';
  end if;
  -- A role belonging to a different club is not a valid permission grant.
  insert into public.club_memberships values(cid,
    '00000000-0000-0000-0000-000000000011',
    (select id from public.club_roles where club_id=legacy and key='administrator'));
  if public.has_club_permission(cid,'tournaments.manage') then
    raise exception 'Foreign role granted access';
  end if;
  delete from public.club_memberships where club_id=cid
    and profile_id='00000000-0000-0000-0000-000000000011';
  perform set_config('request.jwt.claim.sub','',true);
  if public.has_club_permission(cid,'tournaments.manage') then
    raise exception 'Unauthenticated access';
  end if;
end $$;

-- Exercise the public API as the authenticated database role, not just postgres.
set role authenticated;
set request.jwt.claim.sub='00000000-0000-0000-0000-000000000012';
do $$
begin
  if (select count(*) from public.get_my_club_access())<>1 then
    raise exception 'Authenticated permission query failed';
  end if;
end $$;
reset role;

-- Anonymous RLS callers retain the old false/empty behavior.
set role anon;
set request.jwt.claim.sub='';
do $$
begin
  if public.has_club_permission('00000000-0000-0000-0000-000000000001','tournaments.manage')
    or exists(select 1 from public.get_my_club_access()) then
    raise exception 'Anonymous rights granted';
  end if;
end $$;
reset role;
