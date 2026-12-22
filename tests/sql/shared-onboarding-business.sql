\set ON_ERROR_STOP on
-- Isolated PostgreSQL fixture, never a production database.
create role anon;
create role authenticated;
create role service_role;
create schema auth;
create schema pilotoki_private;
create function auth.role() returns text language sql stable as $$
  select current_setting('request.jwt.claim.role',true)
$$;
create table auth.users(id uuid primary key,email text,email_confirmed_at timestamptz);
create table public.profiles(id uuid primary key references auth.users(id),email text not null,role text default 'visitor');
create table public.clubs(id uuid primary key default gen_random_uuid(),name text not null,slug text not null unique);
-- Reduced settings tables with the hosted defaults relevant to bootstrapping.
create table public.club_reservation_settings(club_id uuid primary key references public.clubs(id),online_payment_enabled boolean not null default false);
create table public.championship_reservation_settings(club_id uuid primary key references public.clubs(id),enabled boolean not null default false,advance_days integer not null default 90,max_active_reservations integer not null default 20,match_payment_mode text not null default 'standard');
create table public.club_payment_policies(club_id uuid primary key references public.clubs(id),helloasso_enabled boolean not null default false,stripe_tournament_enabled boolean not null default false);
create table public.club_tv_settings(club_id uuid primary key references public.clubs(id),public_token uuid unique not null default gen_random_uuid(),is_enabled boolean not null default false,view_duration_seconds integer not null default 60);
create table public.network_club_registration_requests(id uuid primary key,club_name text,contact_email text,status text,platform_club_id uuid);
create type public.club_role_key as enum ('administrator','reservation_manager','tournament_manager','communication_manager','treasurer');
create table public.club_roles(id uuid primary key default gen_random_uuid(),club_id uuid references public.clubs(id),key public.club_role_key,name text,unique(club_id,key));
create table public.permissions(key text primary key);
create table public.club_role_permissions(role_id uuid references public.club_roles(id),permission_key text references public.permissions(key),primary key(role_id,permission_key));
create table public.club_memberships(club_id uuid references public.clubs(id),profile_id uuid references public.profiles(id),role_id uuid references public.club_roles(id),primary key(club_id,profile_id));
create table pilotoki_private.club_module_profiles(club_id uuid primary key references public.clubs(id),modules jsonb not null);
insert into public.permissions values ('admin.dashboard.read'),('settings.manage'),('tournaments.manage'),('reservations.manage');
insert into public.clubs values ('00000000-0000-0000-0000-000000000001','Lourdes fictif','lourdes'),('00000000-0000-0000-0000-000000000002','Morlaas fictif','morlaas');
insert into public.club_roles(club_id,key,name) values ('00000000-0000-0000-0000-000000000001','administrator','Administrateur');
insert into auth.users values ('00000000-0000-0000-0000-000000000011','local@example.invalid',now()),('00000000-0000-0000-0000-000000000012','new@example.invalid',now()),('00000000-0000-0000-0000-000000000013','pending@example.invalid',null);
insert into public.profiles(id,email) select id,email from auth.users;
insert into public.club_memberships select club_id,'00000000-0000-0000-0000-000000000011',id from public.club_roles;
insert into public.network_club_registration_requests values
 ('00000000-0000-0000-0000-000000000021','New club','new@example.invalid','approved','00000000-0000-0000-0000-000000000031'),
 ('00000000-0000-0000-0000-000000000022','Pending club','pending@example.invalid','approved','00000000-0000-0000-0000-000000000032'),
 ('00000000-0000-0000-0000-000000000023','Unapproved','new@example.invalid','pending','00000000-0000-0000-0000-000000000033'),
 ('00000000-0000-0000-0000-000000000024','Other admin','local@example.invalid','approved','00000000-0000-0000-0000-000000000034');
\ir ../../supabase/onboarding/01_business_shared_onboarding.draft.sql
set request.jwt.claim.role='service_role';
do $$
declare
  p constant jsonb := '{"tournaments":true,"tournamentPlanning":true,"registrations":false,"tournamentRefereeing":false,"payments":false,"communication":false,"reservations":false,"championships":false,"licences":false,"tv":false,"live":false,"volunteers":false}';
  r jsonb;
  duplicate jsonb;
  cid uuid;
begin
  if has_function_privilege('authenticated','public.business_prepare_shared_club(uuid,uuid,text,jsonb)','execute')
     or has_function_privilege('anon','public.business_prepare_shared_club(uuid,uuid,text,jsonb)','execute') then
    raise exception 'Untrusted RPC executable';
  end if;
  begin
    perform public.business_prepare_shared_club('00000000-0000-0000-0000-000000000031','00000000-0000-0000-0000-000000000021','new-club','{}');
    raise exception 'Incomplete profile accepted';
  exception when invalid_parameter_value then null; end;
  begin
    perform public.business_prepare_shared_club('00000000-0000-0000-0000-000000000033','00000000-0000-0000-0000-000000000023','unapproved',p);
    raise exception 'Unapproved request accepted';
  exception when insufficient_privilege then null; end;
  begin
    perform public.business_prepare_shared_club('00000000-0000-0000-0000-000000000031','00000000-0000-0000-0000-000000000021','lourdes',p);
    raise exception 'Existing club accepted';
  exception when unique_violation then null; end;
  r:=public.business_prepare_shared_club('00000000-0000-0000-0000-000000000031','00000000-0000-0000-0000-000000000021','new-club',p);
  cid:=(r->>'clubId')::uuid;
  if (r->>'firstAdminReady')::boolean is not true then raise exception 'Expected verified admin'; end if;
  if (select modules from pilotoki_private.club_module_profiles where club_id=cid) is distinct from p then
    raise exception 'Wrong module profile';
  end if;
  if not exists(select 1 from public.club_reservation_settings where club_id=cid and not online_payment_enabled)
    or not exists(select 1 from public.championship_reservation_settings where club_id=cid and not enabled)
    or not exists(select 1 from public.club_payment_policies where club_id=cid and not helloasso_enabled and not stripe_tournament_enabled)
    or not exists(select 1 from public.club_tv_settings where club_id=cid and not is_enabled)
    then raise exception 'Missing or unsafe initial settings'; end if;
  if (select count(*) from public.club_roles where club_id=cid)<>5 then raise exception 'Roles missing'; end if;
  if not exists(select 1 from public.club_memberships m join public.club_roles cr on cr.id=m.role_id
    where m.club_id=cid and cr.club_id=cid and cr.key='administrator' and m.profile_id='00000000-0000-0000-0000-000000000012') then
    raise exception 'Wrong local administrator';
  end if;
  if exists(select 1 from public.profiles where role<>'visitor') then raise exception 'Global privilege changed'; end if;
  duplicate:=public.business_prepare_shared_club('00000000-0000-0000-0000-000000000031','00000000-0000-0000-0000-000000000021','new-club',p);
  if duplicate<>r then raise exception 'Retry not idempotent'; end if;
  if not public.business_get_shared_onboarding_readiness('00000000-0000-0000-0000-000000000031',cid)
    or public.business_get_shared_onboarding_readiness('00000000-0000-0000-0000-000000000032',cid)
    or has_function_privilege('authenticated','public.business_get_shared_onboarding_readiness(uuid,uuid)','execute')
    or has_function_privilege('anon','public.business_get_shared_onboarding_readiness(uuid,uuid)','execute') then
    raise exception 'Readiness not scoped or private'; end if;
  begin
    perform public.business_prepare_shared_club('00000000-0000-0000-0000-000000000031','00000000-0000-0000-0000-000000000021','new-club',p||'{"tv":true}');
    raise exception 'Changed profile accepted on retry';
  exception when unique_violation then null; end;
  -- Retry after edits and revocation must not overwrite live settings or restore rights.
  update pilotoki_private.club_module_profiles set modules=p||'{"communication":true}' where club_id=cid;
  delete from public.club_memberships where club_id=cid;
  duplicate:=public.business_prepare_shared_club('00000000-0000-0000-0000-000000000031','00000000-0000-0000-0000-000000000021','new-club',p);
  if (duplicate->>'firstAdminReady')::boolean is not false
    or public.business_get_shared_onboarding_readiness('00000000-0000-0000-0000-000000000031',cid) then
    raise exception 'Revoked first admin reported ready'; end if;
  if exists(select 1 from public.club_memberships where club_id=cid)
    or (select modules from pilotoki_private.club_module_profiles where club_id=cid) is distinct from p||'{"communication":true}'::jsonb then
    raise exception 'Retry restored access or changed modules'; end if;
  r:=public.business_prepare_shared_club('00000000-0000-0000-0000-000000000032','00000000-0000-0000-0000-000000000022','pending-club',p);
  if (r->>'firstAdminReady')::boolean is not false then raise exception 'Unverified user elevated'; end if;
  update auth.users set email_confirmed_at=now() where id='00000000-0000-0000-0000-000000000013';
  duplicate:=public.business_prepare_shared_club('00000000-0000-0000-0000-000000000032','00000000-0000-0000-0000-000000000022','pending-club',p);
  if duplicate->>'clubId' <> r->>'clubId' or (duplicate->>'firstAdminReady')::boolean is not true then
    raise exception 'Safe retry after confirmation failed'; end if;
  r:=public.business_prepare_shared_club('00000000-0000-0000-0000-000000000034','00000000-0000-0000-0000-000000000024','other-admin',p);
  if (r->>'firstAdminReady')::boolean is not false then raise exception 'Other club admin reassigned'; end if;
  if (select count(*) from public.clubs where slug in ('lourdes','morlaas'))<>2
    or (select count(*) from public.club_memberships where club_id='00000000-0000-0000-0000-000000000001')<>1 then
    raise exception 'Existing club modified'; end if;
end $$;

-- Shared profiles retain all explicit module choices, unlike legacy rows.
begin;
do $profile$
declare
 cid uuid:=(select id from public.clubs where slug='new-club');
 legacy uuid:='00000000-0000-0000-0000-000000000001';
 p jsonb:=(select modules from pilotoki_private.club_module_profiles where club_id=cid);
begin
 begin
   update pilotoki_private.club_module_profiles set modules=modules-'volunteers' where club_id=cid;
   raise exception 'Shared profile lost explicit volunteer choice';
 exception when check_violation then null; end;
 begin
   delete from pilotoki_private.club_module_profiles where club_id=cid;
   raise exception 'Shared profile deleted';
 exception when check_violation then null; end;
 begin
   update pilotoki_private.club_module_profiles set club_id=legacy where club_id=cid;
   raise exception 'Shared profile moved';
 exception when check_violation then null; end;
 update pilotoki_private.club_module_profiles set modules=p||'{"volunteers":true}' where club_id=cid;
 if (select modules->'volunteers' from pilotoki_private.club_module_profiles where club_id=cid)<>'true'::jsonb then
   raise exception 'Explicit change refused';
 end if;
 insert into pilotoki_private.club_module_profiles(club_id,modules) values(legacy,p-'volunteers');
 delete from pilotoki_private.club_module_profiles where club_id=legacy;
end
$profile$;
rollback;
