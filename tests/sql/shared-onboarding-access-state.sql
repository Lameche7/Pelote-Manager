\set ON_ERROR_STOP on
-- Reduced business fixture; exercises actual versioned state RPCs.
begin;
select set_config('fixture.pause_club',(select id::text from public.clubs where slug='new-club'),true);
select set_config('fixture.pause_modules',(select modules::text from pilotoki_private.club_module_profiles
 where club_id=current_setting('fixture.pause_club')::uuid),true);
set local request.jwt.claim.role='service_role';
do $acl$
begin
  if has_function_privilege('authenticated','public.business_set_shared_access_state(uuid,uuid,bigint,boolean)','execute')
    or has_function_privilege('anon','public.business_get_shared_access_state(uuid,uuid)','execute')
    or not has_function_privilege('service_role','public.business_set_shared_access_state(uuid,uuid,bigint,boolean)','execute')
    then raise exception 'Shared access control exposed or missing'; end if;
end
$acl$;
set local role service_role;
do $pause$
declare platform_id constant uuid:='00000000-0000-0000-0000-000000000031';
 cid uuid:=current_setting('fixture.pause_club')::uuid;
 state jsonb;
begin
  state:=public.business_get_shared_access_state(platform_id,cid);
  if state<> '{"paused":false,"revision":0}'::jsonb then raise exception 'Wrong initial access state'; end if;
  begin
    perform public.business_set_shared_access_state('00000000-0000-0000-0000-000000000032',cid,0,true);
    raise exception 'Wrong club mapping accepted';
  exception when no_data_found then null; end;
  state:=public.business_set_shared_access_state(platform_id,cid,0,true);
  if state<> '{"paused":true,"revision":1}'::jsonb
    or public.business_set_shared_access_state(platform_id,cid,0,true)<>state then
    raise exception 'Pause retry failed'; end if;
end
$pause$;
reset role;
set local role authenticated;
set local request.jwt.claim.role='authenticated';
set local request.jwt.claim.sub='00000000-0000-0000-0000-000000000012';
do $paused$
declare cid uuid:=current_setting('fixture.pause_club')::uuid;
begin
  if public.has_club_permission(cid,'settings.manage')
    or public.my_club_has_permission(cid,'tournaments.manage')
    or exists(select 1 from public.get_my_club_access())
    or public.can_manage_club_tv_media(cid) then
    raise exception 'Paused club retained administrative access'; end if;
end
$paused$;
set local request.jwt.claim.sub='00000000-0000-0000-0000-000000000011';
do $legacy$
begin
  if not public.has_club_permission('00000000-0000-0000-0000-000000000001','settings.manage') then
    raise exception 'Pause affected legacy club'; end if;
end
$legacy$;
reset role;
do $module$
declare cid uuid:=current_setting('fixture.pause_club')::uuid;
begin
  if exists(select 1 from unnest(array['tournaments','tournamentPlanning','registrations','tournamentRefereeing','payments','communication','reservations','championships','licences','tv','live','volunteers']) k
      where pilotoki_private.shared_club_module_enabled(cid,k)) then
    raise exception 'Paused module still enabled'; end if;
  if (select modules from pilotoki_private.club_module_profiles where club_id=cid)<>current_setting('fixture.pause_modules')::jsonb then
    raise exception 'Pause changed module configuration'; end if;
  if not exists(select 1 from public.club_memberships where club_id=cid and profile_id='00000000-0000-0000-0000-000000000012') then
    raise exception 'Pause deleted administrative membership'; end if;
end
$module$;
set local request.jwt.claim.role='service_role';
set local role service_role;
do $resume$
declare platform_id constant uuid:='00000000-0000-0000-0000-000000000031';
 cid uuid:=current_setting('fixture.pause_club')::uuid;
 state jsonb;
begin
  state:=public.business_set_shared_access_state(platform_id,cid,1,false);
  if state<> '{"paused":false,"revision":2}'::jsonb then raise exception 'Resume failed'; end if;
  begin
    perform public.business_set_shared_access_state(platform_id,cid,0,true);
    raise exception 'Old pause replay accepted';
  exception when serialization_failure then null; end;
  state:=public.business_set_shared_access_state(platform_id,cid,2,true);
  if state<> '{"paused":true,"revision":3}'::jsonb then raise exception 'Second pause failed'; end if;
  begin
    perform public.business_set_shared_access_state(platform_id,cid,1,false);
    raise exception 'Old resume replay accepted';
  exception when serialization_failure then null; end;
end
$resume$;
reset role;
delete from public.club_memberships where club_id=current_setting('fixture.pause_club')::uuid;
set local role service_role;
do $revoked$
begin
  begin
    perform public.business_set_shared_access_state('00000000-0000-0000-0000-000000000031',current_setting('fixture.pause_club')::uuid,3,false);
    raise exception 'Resume with revoked admin accepted';
  exception when object_not_in_prerequisite_state then null; end;
  if public.business_get_shared_access_state('00000000-0000-0000-0000-000000000031',current_setting('fixture.pause_club')::uuid)<> '{"paused":true,"revision":3}'::jsonb then
    raise exception 'Failed resume changed state'; end if;
end
$revoked$;
reset role;
rollback;
