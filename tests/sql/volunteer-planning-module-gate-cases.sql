\set ON_ERROR_STOP on
-- Runs only in the isolated volunteer CI database, after existing tests.
create schema if not exists pilotoki_private;
create table if not exists pilotoki_private.club_module_profiles(
  club_id uuid primary key references public.clubs(id),modules jsonb not null);
create table if not exists pilotoki_private.shared_club_onboardings(
  club_id uuid primary key references public.clubs(id));
\ir ../../supabase/onboarding/04_business_shared_volunteer_gate.draft.sql
begin;
-- Same fixture identities used by volunteer-access-cases.sql.
insert into pilotoki_private.shared_club_onboardings(club_id)
values('00000000-0000-0000-0000-000000000001');
insert into pilotoki_private.club_module_profiles(club_id,modules)
values('00000000-0000-0000-0000-000000000001','{"volunteers":false}')
on conflict(club_id) do update set modules=excluded.modules;
set local role authenticated;
do $$
declare
  a constant uuid:='00000000-0000-0000-0000-000000000001';
  b constant uuid:='00000000-0000-0000-0000-000000000002';
begin
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
  begin
    perform public.admin_volunteer_workspace(a);
    raise exception 'Disabled admin workspace exposed';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000002',true);
  perform public.admin_volunteer_workspace(b);
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000003',true);
  if public.my_volunteer_access() @> jsonb_build_array(jsonb_build_object('club_id',a)) then
    raise exception 'Disabled personal grant exposed'; end if;
  if public.my_volunteer_availability() @> jsonb_build_array(jsonb_build_object('club_id',a)) then
    raise exception 'Disabled campaign exposed'; end if;
  begin
    perform public.save_my_volunteer_availability(a,'50000000-0000-0000-0000-000000000001','[]');
    raise exception 'Disabled availability accepted';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
update pilotoki_private.club_module_profiles set modules='{"volunteers":true}'
where club_id='00000000-0000-0000-0000-000000000001';
set local role authenticated;
do $$
begin
  perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
  perform public.admin_volunteer_workspace('00000000-0000-0000-0000-000000000001');
end $$;
reset role;
rollback;

-- Replay the actual notification scenarios with the new guard installed.
\set module_gate 1
\ir volunteer-planning-notifications-cases.sql
\unset module_gate
