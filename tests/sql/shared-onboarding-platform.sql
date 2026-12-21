\set ON_ERROR_STOP on
-- Separate database, synthetic fixture.
create schema auth;
create function auth.role() returns text language sql stable as $$ select current_setting('request.jwt.claim.role',true) $$;
create table public.platform_admins(user_id uuid primary key,is_active boolean);
create table public.platform_clubs(
 id uuid primary key,slug text,source_registration_request_id uuid,status text,
 supabase_project_ref text,deployment_url text,vercel_project_name text,updated_at timestamptz default now()
);
create table public.platform_provisioning_jobs(
 id uuid primary key default gen_random_uuid(),club_id uuid references public.platform_clubs(id),status text,
 current_step text,requested_by uuid,attempt_count int default 0,worker_id text,completed_at timestamptz,updated_at timestamptz default now()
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
\ir ../../supabase/onboarding/02_platform_shared_onboarding.draft.sql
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
