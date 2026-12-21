-- BUSINESS only, after 01. New local administrators are not global
-- legacy administrators. Fail closed on old unscoped RPCs and RLS checks.
-- This does not fix the legacy admins' existing access to other clubs.
begin;
create or replace function public.is_profile_admin()
returns boolean language sql stable security definer set search_path=''
as $gate$
  select auth.uid() is not null
    and not exists(
      select 1 from public.club_memberships m
      join pilotoki_private.shared_club_onboardings o on o.club_id=m.club_id
      where m.profile_id=auth.uid()
    )
    and exists(
      select 1 from public.club_memberships m
      join public.club_role_permissions g on g.role_id=m.role_id
      where m.profile_id=auth.uid() and g.permission_key='settings.manage'
    );
$gate$;
-- Preserve the installed public signature and ACL (including anonymous
-- predicates that return false); never grant a new browser capability.
commit;
