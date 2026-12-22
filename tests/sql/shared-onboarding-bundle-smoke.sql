\set ON_ERROR_STOP on
begin;
set local request.jwt.claim.role='service_role';
set local role service_role;
select set_config('fixture.bundle_club',public.business_prepare_shared_club(
 '00000000-0000-0000-0000-000000000031','00000000-0000-0000-0000-000000000021','new-club',
 '{"tournaments":true,"tournamentPlanning":true,"registrations":true,"tournamentRefereeing":false,"payments":false,"communication":false,"reservations":false,"championships":false,"licences":false,"tv":false,"live":false,"volunteers":false}'
)->>'clubId',true);
reset role;
set local role authenticated;
set local request.jwt.claim.role='authenticated';
set local request.jwt.claim.sub='00000000-0000-0000-0000-000000000012';
do $login$
declare cid uuid:=current_setting('fixture.bundle_club')::uuid;
begin
 if public.admin_current_club_id() is distinct from cid
    or not public.has_club_permission(cid,'settings.manage')
    or not public.has_club_permission(cid,'tournaments.manage')
    or public.has_club_permission(cid,'payments.manage')
    or public.has_club_permission('00000000-0000-0000-0000-000000000001','settings.manage')
    or (public.admin_get_club_modules(cid)->'volunteers') is distinct from 'false'::jsonb then
   raise exception 'Consolidated first login permissions incorrect';
 end if;
end
$login$;
reset role;
set local request.jwt.claim.role='service_role';
set local role service_role;
do $pause$
declare cid uuid:=current_setting('fixture.bundle_club')::uuid;
begin
 if public.business_set_shared_access_state('00000000-0000-0000-0000-000000000031',cid,0,true)
    <> '{"paused":true,"revision":1}'::jsonb then raise exception 'Pause failed'; end if;
end
$pause$;
reset role;
set local role authenticated;
set local request.jwt.claim.role='authenticated';
do $paused$
begin
 if exists(select 1 from public.get_my_club_access()) then raise exception 'Paused permission retained'; end if;
end
$paused$;
reset role;
set local request.jwt.claim.role='service_role';
set local role service_role;
do $resume$
declare cid uuid:=current_setting('fixture.bundle_club')::uuid;
begin
 if public.business_set_shared_access_state('00000000-0000-0000-0000-000000000031',cid,1,false)
    <> '{"paused":false,"revision":2}'::jsonb then raise exception 'Resume failed'; end if;
end
$resume$;
reset role;
rollback;
