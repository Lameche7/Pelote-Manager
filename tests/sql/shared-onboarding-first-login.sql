\set ON_ERROR_STOP on
-- Reinstall the actual hosted first-login RPC bodies, not the earlier
-- contract doubles. Run against disposable fixtures after all module gates.
CREATE OR REPLACE FUNCTION public.admin_current_club_id()
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  club_ids uuid[];
begin
  select array_agg(memberships.club_id order by memberships.club_id)
  into club_ids
  from public.club_memberships as memberships
  where memberships.profile_id = auth.uid();

  if coalesce(array_length(club_ids, 1), 0) = 0 then
    raise exception 'No club membership' using errcode = '42501';
  end if;
  if array_length(club_ids, 1) > 1 then
    raise exception 'Club selection required' using errcode = 'P0003';
  end if;
  return club_ids[1];
end;
$function$;
CREATE OR REPLACE FUNCTION public.admin_get_club_modules(target_club_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if auth.uid() is null or target_club_id is null
     or not coalesce(public.has_club_permission(target_club_id, 'admin.dashboard.read'), false) then
    raise exception 'Club module access denied' using errcode = '42501';
  end if;
  return (select modules from pilotoki_private.club_module_profiles where club_id = target_club_id);
end;
$function$;
CREATE OR REPLACE FUNCTION public.is_profile_admin()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (
    select 1
    from public.club_memberships as memberships
    join public.club_role_permissions as grants
      on grants.role_id = memberships.role_id
    where memberships.profile_id = auth.uid()
      and grants.permission_key = 'settings.manage'
  );
$function$;
revoke all on function public.admin_get_club_modules(uuid) from public,anon;
grant execute on function public.admin_get_club_modules(uuid) to authenticated,service_role;
revoke all on function public.admin_current_club_id(),public.is_profile_admin() from public;
grant execute on function public.admin_current_club_id(),public.is_profile_admin() to anon,authenticated,service_role;
\ir ../../supabase/onboarding/10_business_shared_legacy_admin_gate.draft.sql

-- Model one of the observed unscoped RLS rules using the real predicate.
create table public.fixture_legacy_admin_data(club_id uuid not null references public.clubs(id));
alter table public.fixture_legacy_admin_data enable row level security;
create policy legacy_admin_read on public.fixture_legacy_admin_data for select to authenticated using(public.is_profile_admin());
grant select on public.fixture_legacy_admin_data to authenticated;
begin;
insert into auth.users values ('00000000-0000-0000-0000-000000000015','first-login@example.invalid',now());
insert into public.profiles(id,email) values ('00000000-0000-0000-0000-000000000015','first-login@example.invalid');
insert into public.network_club_registration_requests values
  ('00000000-0000-0000-0000-000000000025','First login club','first-login@example.invalid','approved','00000000-0000-0000-0000-000000000035');
insert into public.fixture_legacy_admin_data select id from public.clubs where slug in ('lourdes','morlaas');
select set_config('fixture.new_profile','{"tournaments":true,"tournamentPlanning":true,"registrations":false,"tournamentRefereeing":false,"payments":false,"communication":false,"reservations":false,"championships":false,"licences":false,"tv":false,"live":false,"volunteers":false}',true);
set local role service_role;
set local request.jwt.claim.role='service_role';
select set_config('fixture.new_club_id',public.business_prepare_shared_club(
 '00000000-0000-0000-0000-000000000035','00000000-0000-0000-0000-000000000025','first-login-club',
 current_setting('fixture.new_profile')::jsonb)->>'clubId',true);
reset role;
do $bootstrap$
declare cid uuid:=current_setting('fixture.new_club_id')::uuid;
begin
  if not exists(select 1 from public.club_tv_settings where club_id=cid and not is_enabled)
    or not exists(select 1 from public.club_payment_policies where club_id=cid and not helloasso_enabled and not stripe_tournament_enabled)
    or not exists(select 1 from public.club_memberships where club_id=cid and profile_id='00000000-0000-0000-0000-000000000015')
    then raise exception 'First login prerequisites absent'; end if;
  if exists(select 1 from public.reservable_resources where club_id=cid)
    then raise exception 'Facilities were copied'; end if;
end
$bootstrap$;
set local role authenticated;
set local request.jwt.claim.role='authenticated';
set local request.jwt.claim.sub='00000000-0000-0000-0000-000000000015';
do $login$
declare
 cid uuid:=current_setting('fixture.new_club_id')::uuid;
 legacy uuid:='00000000-0000-0000-0000-000000000001';
begin
  if public.admin_current_club_id() is distinct from cid
    or public.admin_get_club_modules(cid) is distinct from current_setting('fixture.new_profile')::jsonb
    or (select count(*) from public.get_my_club_access())<>1
    or not public.has_club_permission(cid,'settings.manage')
    or not public.has_club_permission(cid,'tournaments.manage')
    or public.has_club_permission(cid,'payments.manage')
    or public.has_club_permission(legacy,'settings.manage')
    then raise exception 'First login permissions incorrect'; end if;
  if public.is_profile_admin() or exists(select 1 from public.fixture_legacy_admin_data)
    then raise exception 'New local admin inherited global legacy access'; end if;
  begin
    perform public.admin_get_club_modules(legacy);
    raise exception 'Foreign club profile exposed';
  exception when insufficient_privilege then null; end;
end
$login$;
set local request.jwt.claim.sub='00000000-0000-0000-0000-000000000011';
do $legacy$
begin
  if not public.is_profile_admin() or (select count(*) from public.fixture_legacy_admin_data)<>2
    then raise exception 'Legacy administrator behavior changed'; end if;
end
$legacy$;
reset role;
rollback;
