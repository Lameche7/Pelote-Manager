-- PLATFORM project only. Shared clubs do not use the UNIQUE dedicated project
-- refs on platform_clubs. This mapping is authoritative for the shared path.
begin;

create table if not exists public.platform_shared_onboardings (
  platform_club_id uuid primary key references public.platform_clubs(id) on delete restrict,
  provisioning_job_id uuid not null unique references public.platform_provisioning_jobs(id),
  modules jsonb not null,
  business_club_id uuid unique,
  phase text not null default 'prepared' check (phase in ('prepared','first_admin_pending','ready')),
  business_access_paused boolean not null default false,
  business_access_revision bigint not null default 0 check(business_access_revision>=0),
  pending_access_paused boolean,
  pending_access_revision bigint,
  pending_access_actor uuid,
  pending_access_started_at timestamptz,
  constraint shared_access_pending_shape check (
    (pending_access_paused is null and pending_access_revision is null
      and pending_access_actor is null and pending_access_started_at is null)
    or (pending_access_paused is not null and pending_access_revision is not null
      and pending_access_actor is not null and pending_access_started_at is not null
      and pending_access_paused<>business_access_paused
      and pending_access_revision=business_access_revision+1)
  ),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.platform_shared_onboardings enable row level security;
revoke all on public.platform_shared_onboardings from public,anon,authenticated;
grant select on public.platform_shared_onboardings to service_role;

create or replace function public.platform_prepare_shared_onboarding(
  target_club_id uuid, actor_id uuid, requested_modules jsonb
) returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
  club public.platform_clubs%rowtype;
  entry public.platform_shared_onboardings%rowtype;
  old_job public.platform_provisioning_jobs%rowtype;
  target_job uuid;
  module_keys constant text[] := array[
    'tournaments','tournamentPlanning','registrations','tournamentRefereeing',
    'payments','communication','reservations','championships','licences','tv','live','volunteers'
  ];
begin
  if coalesce(auth.role(),'') <> 'service_role'
    or not exists(select 1 from public.platform_admins where user_id=actor_id and is_active) then
    raise exception 'Service and active super-admin required' using errcode='42501';
  end if;
  if requested_modules is null or jsonb_typeof(requested_modules)<>'object'
    or not(requested_modules ?& module_keys) or requested_modules-module_keys<>'{}'::jsonb
    or jsonb_path_exists(requested_modules, '$.* ? (@.type() != "boolean")')
    or not jsonb_path_exists(requested_modules,'$.* ? (@ == true)') then
    raise exception 'Explicit module profile required' using errcode='22023';
  end if;
  select * into club from public.platform_clubs where id=target_club_id for update;
  if not found or club.source_registration_request_id is null
    or club.status not in ('provisioning','trial') or club.supabase_project_ref is not null
    or club.deployment_url is not null or club.vercel_project_name is not null then
    raise exception 'Not an eligible shared network application' using errcode='22023';
  end if;
  select * into entry from public.platform_shared_onboardings
    where platform_club_id=target_club_id for update;
  if found then
    if entry.modules is distinct from requested_modules then
      raise exception 'Onboarding already configured' using errcode='23505';
    end if;
  else
    if club.status <> 'provisioning' then
      raise exception 'Existing club requires review' using errcode='22023';
    end if;
    -- The legacy worker locks jobs before claiming them. Only convert a never
    -- attempted request; all running/simulated/failed histories require review.
    perform 1 from public.platform_provisioning_jobs where club_id=target_club_id for update;
    if exists(select 1 from public.platform_provisioning_jobs
      where club_id=target_club_id and
        (status<>'pending' or current_step<>'requested' or attempt_count<>0 or worker_id is not null)) then
      raise exception 'Existing provisioning history requires review' using errcode='55000';
    end if;
    select * into old_job from public.platform_provisioning_jobs where club_id=target_club_id;
    if old_job.id is null then
      insert into public.platform_provisioning_jobs(club_id,status,current_step,requested_by)
      values(target_club_id,'waiting_external','club_bootstrap',actor_id) returning id into target_job;
    else
      target_job:=old_job.id;
      update public.platform_provisioning_jobs set status='waiting_external',current_step='club_bootstrap',updated_at=now()
      where id=target_job;
    end if;
    insert into public.platform_shared_onboardings(platform_club_id,provisioning_job_id,modules)
      values(target_club_id,target_job,requested_modules) returning * into entry;
    insert into public.platform_audit_log(actor_user_id,action,target_club_id,details)
      values(actor_id,'club.shared_onboarding_prepared',target_club_id,jsonb_build_object('modules',requested_modules));
  end if;
  return jsonb_build_object('requestId',club.source_registration_request_id,
    'slug',club.slug,'modules',entry.modules,'phase',entry.phase,'businessClubId',entry.business_club_id);
end;
$$;

create or replace function public.platform_finish_shared_onboarding(
  target_club_id uuid, actor_id uuid, target_business_club_id uuid, first_admin_ready boolean
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare
  club public.platform_clubs%rowtype;
  entry public.platform_shared_onboardings%rowtype;
  next_phase text;
begin
  if coalesce(auth.role(),'')<>'service_role'
    or not exists(select 1 from public.platform_admins where user_id=actor_id and is_active) then
    raise exception 'Service and active super-admin required' using errcode='42501';
  end if;
  select * into club from public.platform_clubs where id=target_club_id for update;
  if not found or club.status not in ('provisioning','trial') then
    raise exception 'Club no longer eligible' using errcode='55000';
  end if;
  select * into entry from public.platform_shared_onboardings
    where platform_club_id=target_club_id for update;
  if not found or target_business_club_id is null or first_admin_ready is null
    or (entry.business_club_id is not null and entry.business_club_id<>target_business_club_id) then
    raise exception 'Invalid shared mapping' using errcode='22023';
  end if;
  if entry.phase='ready' then return jsonb_build_object('phase','ready','businessClubId',entry.business_club_id); end if;
  next_phase:=case when first_admin_ready then 'ready' else 'first_admin_pending' end;
  update public.platform_shared_onboardings
    set business_club_id=target_business_club_id,phase=next_phase,updated_at=now()
    where platform_club_id=target_club_id;
  update public.platform_provisioning_jobs
    set status=case when first_admin_ready then 'completed' else 'waiting_external' end,
      current_step=case when first_admin_ready then 'completed' else 'first_admin' end,
      completed_at=case when first_admin_ready then now() else null end,updated_at=now()
    where id=entry.provisioning_job_id and status='waiting_external';
  if not found then raise exception 'Shared job modified unexpectedly' using errcode='55000'; end if;
  if first_admin_ready then
    update public.platform_clubs set status='trial',updated_at=now()
      where id=target_club_id and status='provisioning';
  end if;
  insert into public.platform_audit_log(actor_user_id,action,target_club_id,details)
    values(actor_id,'club.shared_onboarding_progress',target_club_id,
      jsonb_build_object('phase',next_phase,'business_club_id',target_business_club_id));
  return jsonb_build_object('phase',next_phase,'businessClubId',target_business_club_id);
end;
$$;
revoke all on function public.platform_prepare_shared_onboarding(uuid,uuid,jsonb) from public,anon,authenticated;
revoke all on function public.platform_finish_shared_onboarding(uuid,uuid,uuid,boolean) from public,anon,authenticated;
grant execute on function public.platform_prepare_shared_onboarding(uuid,uuid,jsonb) to service_role;
grant execute on function public.platform_finish_shared_onboarding(uuid,uuid,uuid,boolean) to service_role;
-- Record the intended transition before calling the business database.
-- The central commercial status is deliberately unchanged by these primitives:
-- only the access-state mirror is acknowledged. Commercial status activation
-- and the browser action remain locked until the wider access audit is done.
create or replace function public.platform_prepare_shared_access_transition(
  target_club_id uuid, actor_id uuid, expected_revision bigint, target_paused boolean
) returns jsonb language plpgsql security definer set search_path=''
as $transition$
declare
  club public.platform_clubs%rowtype;
  entry public.platform_shared_onboardings%rowtype;
begin
  if coalesce(auth.role(),'')<>'service_role'
    or not exists(select 1 from public.platform_admins where user_id=actor_id and is_active) then
    raise exception 'Service and active super-admin required' using errcode='42501';
  end if;
  if expected_revision is null or expected_revision<0 or target_paused is null then
    raise exception 'Explicit access state and revision required' using errcode='22023';
  end if;
  select * into club from public.platform_clubs where id=target_club_id for update;
  if not found or club.status not in ('trial','active','suspended') then
    raise exception 'Club not eligible for an access transition' using errcode='55000';
  end if;
  select * into entry from public.platform_shared_onboardings
    where platform_club_id=target_club_id for update;
  if not found or entry.phase<>'ready' or entry.business_club_id is null then
    raise exception 'Shared club not ready' using errcode='55000';
  end if;
  if entry.pending_access_revision is not null then
    if entry.business_access_revision<>expected_revision or entry.pending_access_paused<>target_paused then
      raise exception 'Another access transition is pending' using errcode='40001';
    end if;
    return jsonb_build_object('businessClubId',entry.business_club_id,
      'expectedRevision',entry.business_access_revision,'targetRevision',entry.pending_access_revision,
      'paused',entry.pending_access_paused,'pending',true);
  end if;
  if entry.business_access_revision<>expected_revision then
    -- The final acknowledgement may have committed but its response was lost.
    -- Only the immediately preceding matching transition can be retried.
    if entry.business_access_revision-1=expected_revision
      and entry.business_access_paused=target_paused then
      return jsonb_build_object('businessClubId',entry.business_club_id,
        'expectedRevision',entry.business_access_revision,'targetRevision',entry.business_access_revision,
        'paused',entry.business_access_paused,'pending',false);
    end if;
    raise exception 'Shared access revision changed' using errcode='40001';
  end if;
  if entry.business_access_paused=target_paused then
    return jsonb_build_object('businessClubId',entry.business_club_id,
      'expectedRevision',entry.business_access_revision,'targetRevision',entry.business_access_revision,
      'paused',entry.business_access_paused,'pending',false);
  end if;
  update public.platform_shared_onboardings
    set pending_access_paused=target_paused,pending_access_revision=expected_revision+1,
      pending_access_actor=actor_id,pending_access_started_at=now(),updated_at=now()
    where platform_club_id=target_club_id
    returning * into entry;
  insert into public.platform_audit_log(actor_user_id,action,target_club_id,details)
    values(actor_id,'club.shared_access_requested',target_club_id,
      jsonb_build_object('paused',target_paused,'revision',entry.pending_access_revision));
  return jsonb_build_object('businessClubId',entry.business_club_id,
    'expectedRevision',entry.business_access_revision,'targetRevision',entry.pending_access_revision,
    'paused',entry.pending_access_paused,'pending',true);
end
$transition$;

-- Called only by the trusted coordinator AFTER reading back the exact state
-- from the business RPC. A pending intent is not proof of suspension.
create or replace function public.platform_confirm_shared_access_transition(
  target_club_id uuid, actor_id uuid, target_business_club_id uuid,
  observed_revision bigint, observed_paused boolean
) returns jsonb language plpgsql security definer set search_path=''
as $transition$
declare
  club public.platform_clubs%rowtype;
  entry public.platform_shared_onboardings%rowtype;
begin
  if coalesce(auth.role(),'')<>'service_role'
    or not exists(select 1 from public.platform_admins where user_id=actor_id and is_active) then
    raise exception 'Service and active super-admin required' using errcode='42501';
  end if;
  if observed_revision is null or observed_revision<0 or observed_paused is null
    or target_business_club_id is null then
    raise exception 'Explicit observation required' using errcode='22023';
  end if;
  select * into club from public.platform_clubs where id=target_club_id for update;
  if not found or club.status not in ('trial','active','suspended') then
    raise exception 'Club not eligible' using errcode='55000';
  end if;
  select * into entry from public.platform_shared_onboardings
    where platform_club_id=target_club_id for update;
  if not found or entry.phase<>'ready' or entry.business_club_id is distinct from target_business_club_id then
    raise exception 'Shared mapping mismatch' using errcode='22023';
  end if;
  if entry.pending_access_revision is null then
    if entry.business_access_revision=observed_revision and entry.business_access_paused=observed_paused then
      return jsonb_build_object('paused',observed_paused,'revision',observed_revision,'pending',false);
    end if;
    raise exception 'No matching access transition' using errcode='40001';
  end if;
  if entry.pending_access_revision<>observed_revision or entry.pending_access_paused<>observed_paused then
    raise exception 'Business state not yet confirmed' using errcode='40001';
  end if;
  update public.platform_shared_onboardings
    set business_access_paused=observed_paused,business_access_revision=observed_revision,
      pending_access_paused=null,pending_access_revision=null,
      pending_access_actor=null,pending_access_started_at=null,updated_at=now()
    where platform_club_id=target_club_id;
  insert into public.platform_audit_log(actor_user_id,action,target_club_id,details)
    values(actor_id,'club.shared_access_confirmed',target_club_id,
      jsonb_build_object('paused',observed_paused,'revision',observed_revision,
        'requested_by',entry.pending_access_actor));
  return jsonb_build_object('paused',observed_paused,'revision',observed_revision,'pending',false);
end
$transition$;
revoke all on function public.platform_prepare_shared_access_transition(uuid,uuid,bigint,boolean),
  public.platform_confirm_shared_access_transition(uuid,uuid,uuid,bigint,boolean)
  from public,anon,authenticated;
grant execute on function public.platform_prepare_shared_access_transition(uuid,uuid,bigint,boolean),
  public.platform_confirm_shared_access_transition(uuid,uuid,uuid,bigint,boolean)
  to service_role;

-- The legacy dedicated-project queue and commercial suspension are not
-- allowed to modify shared onboarding records. Shared suspension needs an
-- explicit business-access lifecycle, not just a commercial status change.
create or replace function public.guard_shared_onboarding_legacy_job()
returns trigger language plpgsql security definer set search_path=''
as $$
declare shared_job uuid;
begin
  select provisioning_job_id into shared_job from public.platform_shared_onboardings
    where platform_club_id=new.club_id;
  if found and (new.id<>shared_job or new.status not in ('waiting_external','completed')) then
    raise exception 'Shared onboarding cannot be claimed by the dedicated worker' using errcode='55000';
  end if;
  return new;
end;
$$;
revoke all on function public.guard_shared_onboarding_legacy_job() from public,anon,authenticated;
drop trigger if exists guard_shared_onboarding_legacy_job on public.platform_provisioning_jobs;
create trigger guard_shared_onboarding_legacy_job before insert or update
on public.platform_provisioning_jobs for each row execute function public.guard_shared_onboarding_legacy_job();

create or replace function public.guard_shared_onboarding_legacy_status()
returns trigger language plpgsql security definer set search_path=''
as $$
declare shared_phase text;
begin
  select phase into shared_phase from public.platform_shared_onboardings
    where platform_club_id=old.id;
  if found and (
    new.supabase_project_ref is distinct from old.supabase_project_ref or
    new.vercel_project_name is distinct from old.vercel_project_name or
    new.deployment_url is distinct from old.deployment_url or
    (new.status is distinct from old.status and not (
      old.status='provisioning' and new.status='trial' and shared_phase='ready'
    ))
  ) then raise exception 'Use the shared club lifecycle' using errcode='55000'; end if;
  return new;
end;
$$;
revoke all on function public.guard_shared_onboarding_legacy_status() from public,anon,authenticated;
drop trigger if exists guard_shared_onboarding_legacy_status on public.platform_clubs;
create trigger guard_shared_onboarding_legacy_status before update
on public.platform_clubs for each row execute function public.guard_shared_onboarding_legacy_status();

commit;
