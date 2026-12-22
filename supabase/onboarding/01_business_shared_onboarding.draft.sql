-- BUSINESS project only. Reviewed separately from the platform schema.
-- No data is created by installing this draft. Execution is service-role only.
begin;

-- Legacy 11-key profiles remain valid; new onboarding requires all 12.
alter table pilotoki_private.club_module_profiles
  drop constraint if exists club_module_profile_shape;
alter table pilotoki_private.club_module_profiles
  add constraint club_module_profile_shape check (
    jsonb_typeof(modules)='object'
    and modules ?& array['tournaments','tournamentPlanning','registrations',
      'tournamentRefereeing','payments','communication','reservations',
      'championships','licences','tv','live']
    and modules-array['tournaments','tournamentPlanning','registrations',
      'tournamentRefereeing','payments','communication','reservations',
      'championships','licences','tv','live','volunteers']='{}'::jsonb
    and not jsonb_path_exists(modules,'$.* ? (@.type() != "boolean")')
  );

create table if not exists pilotoki_private.shared_club_onboardings (
  platform_club_id uuid primary key,
  registration_request_id uuid not null unique,
  club_id uuid not null unique references public.clubs(id) on delete restrict,
  initial_modules jsonb not null,
  first_admin_id uuid references public.profiles(id) on delete restrict,
  access_paused boolean not null default false,
  access_revision bigint not null default 0 check(access_revision>=0),
  access_changed_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);
alter table pilotoki_private.shared_club_onboardings enable row level security;
revoke all on pilotoki_private.shared_club_onboardings from public, anon, authenticated;

-- Legacy profiles may still have 11 keys. For a shared club, however,
-- deleting the profile or its volunteer choice must never restore legacy
-- defaults. Keep the explicit selection, even when all modules are false.
create or replace function pilotoki_private.guard_shared_module_profile()
returns trigger language plpgsql security definer set search_path=''
as $profile$
begin
  if tg_op in ('UPDATE','DELETE') then
    if exists(select 1 from pilotoki_private.shared_club_onboardings
      where club_id=old.club_id) then
      if tg_op='DELETE' then
        raise exception 'Shared club module profile cannot be deleted' using errcode='23514';
      end if;
      if new.club_id is distinct from old.club_id then
        raise exception 'Shared club module profile cannot be moved' using errcode='23514';
      end if;
    end if;
  end if;
  if tg_op='DELETE' then return old; end if;
  if exists(select 1 from pilotoki_private.shared_club_onboardings
    where club_id=new.club_id)
    and (jsonb_typeof(new.modules->'volunteers') is distinct from 'boolean') then
    raise exception 'Explicit volunteers module required for shared club' using errcode='23514';
  end if;
  return new;
end
$profile$;
revoke all on function pilotoki_private.guard_shared_module_profile()
  from public,anon,authenticated,service_role;
drop trigger if exists guard_shared_module_profile on pilotoki_private.club_module_profiles;
create trigger guard_shared_module_profile before insert or update or delete
on pilotoki_private.club_module_profiles for each row
execute function pilotoki_private.guard_shared_module_profile();

-- Read-only current readiness. The historical first_admin_id alone is not
-- evidence of a current grant. This RPC cannot assign or restore a role.
create or replace function public.business_get_shared_onboarding_readiness(
  target_platform_club_id uuid, target_business_club_id uuid
) returns boolean language plpgsql stable security definer set search_path=''
as $ready$
begin
  if coalesce(auth.role(),'')<>'service_role' then
    raise exception 'Service role required' using errcode='42501';
  end if;
  return exists(
    select 1 from pilotoki_private.shared_club_onboardings o
    join public.club_memberships m on m.club_id=o.club_id and m.profile_id=o.first_admin_id
    join public.club_roles r on r.id=m.role_id and r.club_id=o.club_id and r.key='administrator'
    join auth.users u on u.id=m.profile_id and u.email_confirmed_at is not null
    join pilotoki_private.club_module_profiles mp on mp.club_id=o.club_id
    where o.platform_club_id=target_platform_club_id and o.club_id=target_business_club_id
      and exists(select 1 from public.club_role_permissions g
        where g.role_id=r.id and g.permission_key='settings.manage')
      and not exists(select 1 from public.club_memberships other
        where other.profile_id=m.profile_id and other.club_id<>o.club_id)
  );
end
$ready$;
revoke all on function public.business_get_shared_onboarding_readiness(uuid,uuid) from public,anon,authenticated;
grant execute on function public.business_get_shared_onboarding_readiness(uuid,uuid) to service_role;

-- Business-side pause primitive only. Do not expose a commercial action
-- until the platform coordinates and reconciles this state. No destructive
-- changes: grants, profiles, modules, payment records and schedules remain.
create or replace function public.business_get_shared_access_state(
  target_platform_club_id uuid,target_business_club_id uuid
) returns jsonb language plpgsql stable security definer set search_path=''
as $state$
declare entry pilotoki_private.shared_club_onboardings%rowtype;
begin
  if coalesce(auth.role(),'')<>'service_role' then
    raise exception 'Service role required' using errcode='42501';
  end if;
  select * into entry from pilotoki_private.shared_club_onboardings
    where platform_club_id=target_platform_club_id and club_id=target_business_club_id;
  if not found then raise exception 'Shared mapping not found' using errcode='P0002'; end if;
  return jsonb_build_object('paused',entry.access_paused,'revision',entry.access_revision);
end
$state$;
revoke all on function public.business_get_shared_access_state(uuid,uuid) from public,anon,authenticated;
grant execute on function public.business_get_shared_access_state(uuid,uuid) to service_role;

-- Service-only advisory preflight for the super-admin UI. The actual
-- mutation still checks under a lock, so this cannot authorize a transition.
create or replace function public.business_get_shared_pause_blocker_count(
  target_platform_club_id uuid,target_business_club_id uuid
) returns integer language plpgsql stable security definer set search_path=''
as $blockers$
begin
  if coalesce(auth.role(),'')<>'service_role' then
    raise exception 'Service role required' using errcode='42501';
  end if;
  if not exists(select 1 from pilotoki_private.shared_club_onboardings
    where platform_club_id=target_platform_club_id and club_id=target_business_club_id) then
    raise exception 'Shared mapping not found' using errcode='P0002';
  end if;
  return (select count(*) from public.tournament_stripe_payment_attempts
    where club_id=target_business_club_id and status in ('creating','open','processing'))
    +(select count(*) from public.tournament_stripe_diagnostic_attempts
    where club_id=target_business_club_id and status in ('creating','open','processing'));
end
$blockers$;
revoke all on function public.business_get_shared_pause_blocker_count(uuid,uuid) from public,anon,authenticated;
grant execute on function public.business_get_shared_pause_blocker_count(uuid,uuid) to service_role;

create or replace function public.business_set_shared_access_state(
  target_platform_club_id uuid,target_business_club_id uuid,
  expected_revision bigint,target_paused boolean
) returns jsonb language plpgsql security definer set search_path=''
as $state$
declare entry pilotoki_private.shared_club_onboardings%rowtype;
begin
  if coalesce(auth.role(),'')<>'service_role' then
    raise exception 'Service role required' using errcode='42501';
  end if;
  if expected_revision is null or expected_revision<0 or target_paused is null then
    raise exception 'Explicit access state and revision required' using errcode='22023';
  end if;
  select * into entry from pilotoki_private.shared_club_onboardings
    where platform_club_id=target_platform_club_id and club_id=target_business_club_id
    for update;
  if not found then raise exception 'Shared mapping not found' using errcode='P0002'; end if;
  if entry.access_revision<>expected_revision then
    if entry.access_revision-1=expected_revision and entry.access_paused=target_paused then
      return jsonb_build_object('paused',entry.access_paused,'revision',entry.access_revision);
    end if;
    raise exception 'Shared access revision changed' using errcode='40001';
  end if;
  if entry.access_paused=target_paused then
    return jsonb_build_object('paused',entry.access_paused,'revision',entry.access_revision);
  end if;
  -- Attempt creation takes a share lock on the mapping row locked above.
  -- Never treat an uncertain provider session as expired locally.
  if target_paused and (
    exists(select 1 from public.tournament_stripe_payment_attempts
      where club_id=target_business_club_id and status in ('creating','open','processing'))
    or exists(select 1 from public.tournament_stripe_diagnostic_attempts
      where club_id=target_business_club_id and status in ('creating','open','processing'))
  ) then
    raise exception 'Sessions Stripe à régulariser avant la suspension' using errcode='55000';
  end if;
  if not target_paused and not public.business_get_shared_onboarding_readiness(
    target_platform_club_id,target_business_club_id) then
    raise exception 'Administrator verification required before resuming' using errcode='55000';
  end if;
  update pilotoki_private.shared_club_onboardings
    set access_paused=target_paused,access_revision=access_revision+1,access_changed_at=now()
    where platform_club_id=target_platform_club_id
    returning * into entry;
  return jsonb_build_object('paused',entry.access_paused,'revision',entry.access_revision);
end
$state$;
revoke all on function public.business_set_shared_access_state(uuid,uuid,bigint,boolean) from public,anon,authenticated;
grant execute on function public.business_set_shared_access_state(uuid,uuid,bigint,boolean) to service_role;

create or replace function public.business_prepare_shared_club(
  target_platform_club_id uuid,
  target_request_id uuid,
  target_slug text,
  requested_modules jsonb
) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  request_row public.network_club_registration_requests%rowtype;
  entry pilotoki_private.shared_club_onboardings%rowtype;
  new_club_id uuid;
  admin_id uuid;
  admin_role_id uuid;
  module_keys constant text[] := array[
    'tournaments','tournamentPlanning','registrations','tournamentRefereeing',
    'payments','communication','reservations','championships','licences','tv','live','volunteers'
  ];
begin
  if coalesce(auth.role(),'') <> 'service_role' then
    raise exception 'Service role required' using errcode = '42501';
  end if;
  if target_platform_club_id is null or target_request_id is null
     or target_slug is null or target_slug !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
     or length(target_slug) > 80
     or requested_modules is null
     or jsonb_typeof(requested_modules) <> 'object'
     or not (requested_modules ?& module_keys)
     or requested_modules - module_keys <> '{}'::jsonb
     or jsonb_path_exists(requested_modules, '$.* ? (@.type() != "boolean")')
     or not jsonb_path_exists(requested_modules, '$.* ? (@ == true)') then
    raise exception 'Invalid explicit module profile or identifiers' using errcode = '22023';
  end if;
  -- Serializes retries even before the mapping exists. The request lock and
  -- UNIQUE constraints also protect against two platform ids for one request.
  perform pg_advisory_xact_lock(hashtextextended(target_platform_club_id::text, 0));
  select * into request_row from public.network_club_registration_requests
    where id = target_request_id for update;
  if not found or request_row.status <> 'approved'
     or request_row.platform_club_id is distinct from target_platform_club_id then
    raise exception 'Approved network application required' using errcode = '42501';
  end if;

  select * into entry from pilotoki_private.shared_club_onboardings
    where platform_club_id = target_platform_club_id for update;
  if found then
    if entry.registration_request_id <> target_request_id
       or entry.initial_modules is distinct from requested_modules then
      raise exception 'Onboarding already configured; use the existing club editor' using errcode = '23505';
    end if;
    new_club_id := entry.club_id;
  else
    -- Serialize concurrent applications with the same normalized name,
    -- even when their platform ids differ.
    perform pg_advisory_xact_lock(hashtextextended(lower(btrim(request_row.club_name)), 1));
    -- Do not attach to an existing club by slug or name, or clone its data.
    if exists (select 1 from public.clubs
      where slug = target_slug or lower(btrim(name)) = lower(btrim(request_row.club_name))) then
      raise exception 'Existing club requires manual review' using errcode = '23505';
    end if;
    insert into public.clubs(name, slug)
    values (btrim(request_row.club_name), target_slug)
    returning id into new_club_id;

    -- Initialize settings using the hosted schema defaults, not another club's
    -- configuration. No payment provider, TV broadcast, facilities or season
    -- is activated automatically. Existing insert triggers are idempotent.
    insert into public.club_reservation_settings(club_id,online_payment_enabled)
      values(new_club_id,false) on conflict(club_id) do nothing;
    insert into public.championship_reservation_settings(club_id,enabled,advance_days,max_active_reservations,match_payment_mode)
      values(new_club_id,false,90,20,'standard') on conflict(club_id) do nothing;
    insert into public.club_payment_policies(club_id,helloasso_enabled,stripe_tournament_enabled)
      values(new_club_id,false,false) on conflict(club_id) do nothing;
    insert into public.club_tv_settings(club_id,is_enabled)
      values(new_club_id,false) on conflict(club_id) do nothing;

    insert into pilotoki_private.club_module_profiles(club_id, modules)
    values (new_club_id, requested_modules);

    -- Same canonical role templates as the multiclub schema. No memberships
    -- or permissions from Lourdes or Morlaas are copied.
    insert into public.club_roles(club_id, key, name)
    values
      (new_club_id,'administrator','Administrateur'),
      (new_club_id,'reservation_manager','Responsable Réservations'),
      (new_club_id,'tournament_manager','Responsable Tournois'),
      (new_club_id,'communication_manager','Responsable Communication'),
      (new_club_id,'treasurer','Trésorier');

    insert into public.club_role_permissions(role_id, permission_key)
    select r.id, p.key from public.club_roles r cross join public.permissions p
    where r.club_id = new_club_id and (
      r.key = 'administrator' or
      (r.key = 'reservation_manager' and p.key in ('admin.dashboard.read','reservations.manage')) or
      (r.key = 'tournament_manager' and p.key in ('admin.dashboard.read','tournaments.manage')) or
      (r.key = 'communication_manager' and p.key in ('admin.dashboard.read','communication.manage')) or
      (r.key = 'treasurer' and p.key in ('admin.dashboard.read','statistics.read','payments.read','payments.manage','pricing.manage'))
    );

    insert into pilotoki_private.shared_club_onboardings(
      platform_club_id,registration_request_id,club_id,initial_modules
    ) values (target_platform_club_id,target_request_id,new_club_id,requested_modules)
    returning * into entry;
  end if;

  -- A retry must never restore a membership revoked after first onboarding.
  if entry.first_admin_id is not null then
    return jsonb_build_object('clubId',new_club_id,'firstAdminReady',
      public.business_get_shared_onboarding_readiness(target_platform_club_id,new_club_id));
  end if;

  -- Only a confirmed existing Auth identity matching the approved application
  -- may become the first local administrator. Never set global profiles.role.
  -- A normalized match must be unambiguous (including case/space variants).
  if (select count(*) from auth.users u join public.profiles p on p.id=u.id
      where lower(btrim(u.email))=lower(btrim(request_row.contact_email))
        and lower(btrim(p.email))=lower(btrim(request_row.contact_email))
        and u.email_confirmed_at is not null)<>1 then
    return jsonb_build_object('clubId',new_club_id,'firstAdminReady',false);
  end if;
  select p.id into strict admin_id
    from auth.users u join public.profiles p on p.id = u.id
    where lower(btrim(u.email)) = lower(btrim(request_row.contact_email))
      and lower(btrim(p.email)) = lower(btrim(request_row.contact_email))
      and u.email_confirmed_at is not null
    for update of p;
  if admin_id is null then
    return jsonb_build_object('clubId',new_club_id,'firstAdminReady',false);
  end if;
  -- Keep the one-club operational administration invariant; never reassign
  -- someone from another club, including someone there in a delegated role.
  if exists (select 1 from public.club_memberships
    where profile_id = admin_id and club_id <> new_club_id) then
    return jsonb_build_object('clubId',new_club_id,'firstAdminReady',false);
  end if;

  select id into strict admin_role_id from public.club_roles
    where club_id = new_club_id and key = 'administrator';
  if exists(select 1 from public.club_memberships where club_id = new_club_id
      and (profile_id <> admin_id or role_id <> admin_role_id)) then
    raise exception 'Club already has an administration; manual review required' using errcode = '23505';
  end if;
  insert into public.club_memberships(club_id,profile_id,role_id)
    values (new_club_id,admin_id,admin_role_id)
    on conflict (club_id,profile_id) do nothing;
  update pilotoki_private.shared_club_onboardings
    set first_admin_id = admin_id where platform_club_id = target_platform_club_id;
  return jsonb_build_object('clubId',new_club_id,'firstAdminReady',true);
end;
$$;
revoke all on function public.business_prepare_shared_club(uuid,uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.business_prepare_shared_club(uuid,uuid,text,jsonb) to service_role;
commit;
