\set ON_ERROR_STOP on
-- Separate database, synthetic fixture.
create schema auth;
create function auth.role() returns text language sql stable as $$ select current_setting('request.jwt.claim.role',true) $$;
create table public.platform_admins(user_id uuid primary key,is_active boolean);
create table public.platform_clubs(
 id uuid primary key,slug text,source_registration_request_id uuid,status text,
 supabase_project_ref text,deployment_url text,vercel_project_name text,updated_at timestamptz default now(),
 constraint platform_clubs_status_check check(status in ('provisioning','trial','active','suspended','cancelled'))
);
create table public.platform_provisioning_jobs(
 id uuid primary key default gen_random_uuid(),club_id uuid references public.platform_clubs(id),status text,
 current_step text,requested_by uuid,attempt_count int default 0,worker_id text,completed_at timestamptz,updated_at timestamptz default now(),
 constraint platform_provisioning_jobs_current_step_check check(current_step in ('requested','supabase_project','database_migrations','club_bootstrap','first_admin','vercel_project','environment_variables','deployment','verification','completed')),
 constraint platform_provisioning_jobs_status_check check(status in ('pending','running','waiting_external','completed','failed','cancelled'))
);
create table public.platform_audit_log(id bigint generated always as identity primary key,actor_user_id uuid,action text,target_club_id uuid,details jsonb);
insert into public.platform_admins values ('00000000-0000-0000-0000-000000000001',true);
insert into public.platform_clubs(id,slug,source_registration_request_id,status) values
 ('00000000-0000-0000-0000-000000000031','new-club','00000000-0000-0000-0000-000000000021','provisioning'),
 ('00000000-0000-0000-0000-000000000032','legacy-club','00000000-0000-0000-0000-000000000022','provisioning'),
 ('00000000-0000-0000-0000-000000000033','unlinked',null,'provisioning');
insert into public.platform_provisioning_jobs(club_id,status,current_step,requested_by,attempt_count) values
 ('00000000-0000-0000-0000-000000000031','pending','requested','00000000-0000-0000-0000-000000000001',0),
 ('00000000-0000-0000-0000-000000000032','running','supabase_project','00000000-0000-0000-0000-000000000001',1);
\if :{?platform_candidate}
\i :platform_candidate
\else
\ir ../../supabase/onboarding/02_platform_shared_onboarding.draft.sql
\endif
set request.jwt.claim.role='service_role';
do $$
declare
 p constant jsonb := '{"tournaments":true,"tournamentPlanning":true,"registrations":false,"tournamentRefereeing":false,"payments":false,"communication":false,"reservations":false,"championships":false,"licences":false,"tv":false,"live":false,"volunteers":false}';
 actor constant uuid := '00000000-0000-0000-0000-000000000001';
 cid constant uuid := '00000000-0000-0000-0000-000000000031';
 business_id constant uuid := '00000000-0000-0000-0000-000000000099';
 r jsonb;
begin
 if has_function_privilege('authenticated','public.platform_prepare_shared_onboarding(uuid,uuid,jsonb)','execute')
   or has_function_privilege('anon','public.platform_finish_shared_onboarding(uuid,uuid,uuid,boolean)','execute') then raise exception 'Public access'; end if;
 begin
  perform public.platform_prepare_shared_onboarding(cid,'00000000-0000-0000-0000-000000000002',p);
  raise exception 'Non-admin accepted';
 exception when insufficient_privilege then null; end;
 begin
  perform public.platform_prepare_shared_onboarding('00000000-0000-0000-0000-000000000032',actor,p);
  raise exception 'Running legacy job accepted';
 exception when object_not_in_prerequisite_state then null; end;
 r:=public.platform_prepare_shared_onboarding(cid,actor,p);
 if r->>'phase'<>'prepared' or r->'modules'<>p then raise exception 'Wrong preparation'; end if;
 if (select status from public.platform_provisioning_jobs where club_id=cid)<>'waiting_external' then raise exception 'Legacy job still claimable'; end if;
 begin
  update public.platform_provisioning_jobs set status='running' where club_id=cid;
  raise exception 'Legacy worker reclaimed shared job';
 exception when object_not_in_prerequisite_state then null; end;
 begin
  update public.platform_clubs set status='suspended' where id=cid;
  raise exception 'Unsafe commercial suspension accepted';
 exception when object_not_in_prerequisite_state then null; end;
 r:=public.platform_finish_shared_onboarding(cid,actor,business_id,false);
 if r->>'phase'<>'first_admin_pending' then raise exception 'Premature readiness'; end if;
 r:=public.platform_finish_shared_onboarding(cid,actor,business_id,true);
 if r->>'phase'<>'ready' then raise exception 'Expected ready'; end if;
 if (select status from public.platform_clubs where id=cid)<>'trial'
   or (select status from public.platform_provisioning_jobs where club_id=cid)<>'completed' then raise exception 'Wrong commercial status'; end if;
 if exists(select 1 from public.platform_clubs where id=cid and (supabase_project_ref is not null or deployment_url is not null or vercel_project_name is not null)) then raise exception 'Dedicated refs written'; end if;
 begin
  insert into public.platform_provisioning_jobs(club_id,status,current_step,requested_by) values(cid,'pending','requested',actor);
  raise exception 'Second legacy job accepted';
 exception when object_not_in_prerequisite_state then null; end;
 begin
  perform public.platform_finish_shared_onboarding(cid,actor,'00000000-0000-0000-0000-000000000098',true);
  raise exception 'Mapping overwritten';
 exception when invalid_parameter_value then null; end;
 r:=public.platform_prepare_shared_onboarding(cid,actor,p);
 if r->>'phase'<>'ready' or r->>'businessClubId'<>business_id::text then raise exception 'Retry failed'; end if;
 if (select count(*) from public.platform_provisioning_jobs where club_id=cid)<>1 then raise exception 'Duplicate job'; end if;
end $$;

-- Rehearse interrupted transitions independently of the business fixture.
-- The observation is a contract double; no hosted service is invoked.
begin;
set local request.jwt.claim.role='service_role';
do $lifecycle$
declare
  actor constant uuid:='00000000-0000-0000-0000-000000000001';
  cid constant uuid:='00000000-0000-0000-0000-000000000031';
  bid constant uuid:='00000000-0000-0000-0000-000000000099';
  plan jsonb;
  ack jsonb;
  original_modules jsonb:=(select modules from public.platform_shared_onboardings where platform_club_id=cid);
begin
  if has_function_privilege('authenticated','public.platform_prepare_shared_access_transition(uuid,uuid,bigint,boolean)','execute')
    or has_function_privilege('anon','public.platform_confirm_shared_access_transition(uuid,uuid,uuid,bigint,boolean)','execute') then
    raise exception 'Lifecycle RPC exposed'; end if;
  begin
    perform public.platform_prepare_shared_access_transition(cid,'00000000-0000-0000-0000-000000000002',0,true);
    raise exception 'Non-admin transition accepted';
  exception when insufficient_privilege then null; end;
  plan:=public.platform_prepare_shared_access_transition(cid,actor,0,true);
  if plan<>jsonb_build_object('businessClubId',bid,'expectedRevision',0,'targetRevision',1,'paused',true,'pending',true)
    then raise exception 'Incorrect transition plan'; end if;
  -- Crash before/after business call: repeat the same persisted intent.
  if public.platform_prepare_shared_access_transition(cid,actor,0,true)<>plan then
    raise exception 'Interrupted prepare not idempotent'; end if;
  begin
    perform public.platform_prepare_shared_access_transition(cid,actor,0,false);
    raise exception 'Opposite transition accepted during pending';
  exception when serialization_failure then null; end;
  begin
    perform public.platform_confirm_shared_access_transition(cid,actor,bid,0,false);
    raise exception 'Unapplied business state confirmed';
  exception when serialization_failure then null; end;
  begin
    perform public.platform_confirm_shared_access_transition(cid,actor,'00000000-0000-0000-0000-000000000098',1,true);
    raise exception 'Foreign confirmation accepted';
  exception when invalid_parameter_value then null; end;
  ack:=public.platform_confirm_shared_access_transition(cid,actor,bid,1,true);
  if ack<>'{"paused":true,"revision":1,"pending":false}'::jsonb
    or public.platform_confirm_shared_access_transition(cid,actor,bid,1,true)<>ack then
    raise exception 'Acknowledgement retry failed'; end if;
  -- Commercial status remains locked, even after the access mirror is set.
  begin
    update public.platform_clubs set status='suspended' where id=cid;
    raise exception 'Commercial suspension enabled prematurely';
  exception when object_not_in_prerequisite_state then null; end;
  begin
    perform public.platform_prepare_shared_access_transition(cid,actor,0,false);
    raise exception 'Obsolete transition accepted';
  exception when serialization_failure then null; end;
  plan:=public.platform_prepare_shared_access_transition(cid,actor,1,false);
  if (plan->>'targetRevision')::bigint<>2 then raise exception 'Resume revision wrong'; end if;
  begin
    perform public.platform_confirm_shared_access_transition(cid,actor,bid,1,true);
    raise exception 'Old acknowledgement overwrote newer intent';
  exception when serialization_failure then null; end;
  ack:=public.platform_confirm_shared_access_transition(cid,actor,bid,2,false);
  if ack<>'{"paused":false,"revision":2,"pending":false}'::jsonb then raise exception 'Resume mirror incorrect'; end if;
  if (select modules from public.platform_shared_onboardings where platform_club_id=cid)<>original_modules
    or (select status from public.platform_clubs where id=cid)<>'trial'
    or (select count(*) from public.platform_audit_log where target_club_id=cid and action='club.shared_access_requested')<>2
    or (select count(*) from public.platform_audit_log where target_club_id=cid and action='club.shared_access_confirmed')<>2 then
    raise exception 'Transition altered original settings or duplicated audit'; end if;
end
$lifecycle$;
rollback;
