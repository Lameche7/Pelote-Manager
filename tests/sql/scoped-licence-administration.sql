\set ON_ERROR_STOP on
-- Disposable synthetic data, never against production.
\ir admin-licence-upload-fixture.sql
create role service_role;
create schema pilotoki_private;
create table pilotoki_private.platform_admin_leases(business_user_id uuid,club_id uuid,revoked_at timestamptz,expires_at timestamptz);
create table pilotoki_private.club_module_profiles(club_id uuid primary key,modules jsonb);
create table pilotoki_private.shared_club_onboardings(club_id uuid primary key,access_paused boolean not null default false);
CREATE OR REPLACE FUNCTION pilotoki_private.has_active_platform_lease(user_id uuid, target_club_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select user_id is not null and target_club_id is not null and exists (
    select 1 from pilotoki_private.platform_admin_leases lease
    where lease.business_user_id = user_id
      and lease.club_id = target_club_id
      and lease.revoked_at is null
      and lease.expires_at > now()
  );
$function$;
CREATE OR REPLACE FUNCTION pilotoki_private.shared_club_module_enabled(target_club_id uuid, module_key text)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select case
    when target_club_id is null or module_key is null
      or module_key not in ('tournaments','tournamentPlanning','registrations',
        'tournamentRefereeing','payments','communication','reservations',
        'championships','licences','tv','live','volunteers') then false
    when not exists (
      select 1 from pilotoki_private.shared_club_onboardings
      where club_id=target_club_id
    ) then true
    when exists(select 1 from pilotoki_private.shared_club_onboardings
      where club_id=target_club_id and access_paused) then false
    else coalesce((
      select modules->module_key = 'true'::jsonb
      from pilotoki_private.club_module_profiles where club_id=target_club_id
    ), false)
  end;
$function$;
create function pilotoki_private.require_legacy_helloasso_club(uuid) returns void language plpgsql as $$ begin raise exception 'Connexion HelloAsso propre au club nécessaire' using errcode='42501'; end $$;
create function public.admin_current_club_id() returns uuid language plpgsql stable as $$ begin
  if auth.uid()='00000000-0000-0000-0000-000000000001' then return '00000000-0000-0000-0000-000000000010'::uuid; end if;
  raise exception 'No club membership' using errcode='42501';
end $$;
create table public.club_seasons(id uuid primary key,club_id uuid not null,name text,starts_on date,ends_on date,is_active boolean);
create table public.licence_campaigns(id uuid primary key default gen_random_uuid(),club_id uuid,club_season_id uuid,is_open boolean,opens_at timestamptz,closes_at timestamptz,renewal_price_cents integer,first_application_price_cents integer,application_form_path text,instructions text,payment_mode text,created_by uuid,updated_by uuid,updated_at timestamptz default now(),unique(club_id,club_season_id));
create table public.club_members(id uuid primary key default gen_random_uuid(),club_id uuid,licence_number text,licence_number_normalized text,last_name text,first_name text,birth_date date,gender text,email text,phone text,is_active boolean);
create table public.clubs(id uuid primary key,name text);
insert into public.clubs values ('00000000-0000-0000-0000-000000000010','A'),('00000000-0000-0000-0000-000000000020','B');
alter table public.club_members add column last_name_normalized text default 'synthetic',add column first_name_normalized text default 'test',add column updated_at timestamptz default now();
create function public.normalize_member_identity(text) returns text language sql immutable as $$ select lower($1) $$;
create function public.club_member_profile_id(uuid) returns uuid language sql stable as $$ select null::uuid $$;
create table public.club_member_seasons(club_member_id uuid,club_id uuid,club_season_id uuid,ranking text,category text,is_licensed boolean,created_by uuid,updated_by uuid,updated_at timestamptz default now(),unique(club_member_id,club_season_id));
create table public.club_member_audit_log(club_member_id uuid,club_id uuid,club_season_id uuid,author_id uuid,action text,after_values jsonb,reason text);
create table public.profiles(id uuid primary key,member_id uuid,updated_at timestamptz default now());
create function public.member_category(date,date) returns text language sql immutable as $$ select 'senior'::text $$;
create function public.normalize_member_licence(text) returns text language sql immutable as $$ select lower($1) $$;
alter table public.licence_requests
 add column campaign_id uuid, add column club_season_id uuid, add column club_member_id uuid,
 add column request_type text default 'renewal', add column amount_cents integer default 6200, add column first_name text default 'Test',add column last_name text default 'Synthetic',
 add column birth_date date default '1990-01-01',add column gender text default 'female',add column email text default 'test@example.test',add column phone text,
 add column created_at timestamptz default now(),add column licensed_at timestamptz,add column licensed_by uuid;
alter table public.payments add column amount_cents integer default 6200,add column payment_context text default 'licence',add column metadata jsonb default '{}',add column provider_checkout_intent_id bigint default 1000,add column created_at timestamptz default now(),add column paid_at timestamptz default now();
insert into public.club_seasons values
 ('00000000-0000-0000-0000-000000000011','00000000-0000-0000-0000-000000000010','Saison A','2026-09-01','2027-08-31',true),
 ('00000000-0000-0000-0000-000000000021','00000000-0000-0000-0000-000000000020','Saison B','2026-09-01','2027-08-31',true);
insert into public.club_members(id,club_id,licence_number,birth_date) values
 ('00000000-0000-0000-0000-000000000012','00000000-0000-0000-0000-000000000010','TEST-A','1990-01-01'),
 ('00000000-0000-0000-0000-000000000022','00000000-0000-0000-0000-000000000020','TEST-B','1990-01-01');
update public.licence_requests set club_season_id=case when club_id='00000000-0000-0000-0000-000000000010' then '00000000-0000-0000-0000-000000000011'::uuid else '00000000-0000-0000-0000-000000000021'::uuid end,
 club_member_id=case when club_id='00000000-0000-0000-0000-000000000010' then '00000000-0000-0000-0000-000000000012'::uuid else '00000000-0000-0000-0000-000000000022'::uuid end;
insert into pilotoki_private.club_module_profiles values ('00000000-0000-0000-0000-000000000010','{"licences":true}'),('00000000-0000-0000-0000-000000000020','{"licences":true}');
insert into pilotoki_private.shared_club_onboardings values ('00000000-0000-0000-0000-000000000010',false),('00000000-0000-0000-0000-000000000020',false);
insert into pilotoki_private.platform_admin_leases values ('00000000-0000-0000-0000-000000000009','00000000-0000-0000-0000-000000000010',null,now()+interval '1 hour');
\ir ../../supabase/migrations/20261202120000_admin_licence_document_upload.sql
\ir ../../supabase/migrations/20261222210000_scoped_licence_administration.sql

-- Existing local admin path is still usable.
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
do $$ begin
 if public.admin_get_licence_settings()->>'clubId' <> '00000000-0000-0000-0000-000000000010' then raise exception 'local settings failed'; end if;
 if jsonb_array_length(public.admin_list_licence_requests())<>2 then raise exception 'local list failed'; end if;
end $$;

-- Scoped actor has no local rights. Every invocation uses the explicit club.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000009',false);
do $$
declare a constant uuid := '00000000-0000-0000-0000-000000000010'; b constant uuid := '00000000-0000-0000-0000-000000000020';
 sa constant uuid := '00000000-0000-0000-0000-000000000011'; sb constant uuid := '00000000-0000-0000-0000-000000000021';
 ra constant uuid := '00000000-0000-0000-0000-000000000100'; rb constant uuid := '00000000-0000-0000-0000-000000000200';
 result jsonb;
begin
 result:=public.platform_admin_get_licence_settings(a);
 if result->>'clubId'<>a::text or jsonb_array_length(result->'seasons')<>1 then raise exception 'wrong settings'; end if;
 if jsonb_array_length(public.platform_admin_list_licence_requests(a))<>2 then raise exception 'wrong list'; end if;
 if (select count(*) from public.platform_admin_list_club_members(a,'{}'))<>1 or exists(select 1 from public.platform_admin_list_club_members(a,'{}') where club_id<>a) then raise exception 'wrong members list'; end if;
 begin perform public.platform_admin_list_club_members(b,'{}'); raise exception 'foreign members exposed'; exception when insufficient_privilege then null; end;
 result:=public.platform_admin_get_licence_campaign_summary(a);
 if jsonb_array_length(result)<>1 or (result->0->>'receivedCents')::integer<>6200 then raise exception 'wrong summary: %',result; end if;
 begin perform public.admin_get_licence_settings(); raise exception 'local access leaked'; exception when insufficient_privilege then null; end;
 begin perform public.platform_admin_get_licence_settings(b); raise exception 'foreign settings exposed'; exception when insufficient_privilege then null; end;
 begin perform public.platform_admin_list_licence_requests(b); raise exception 'foreign dossiers exposed'; exception when insufficient_privilege then null; end;
 begin perform public.platform_admin_get_licence_campaign_summary(b); raise exception 'foreign summary exposed'; exception when insufficient_privilege then null; end;
 begin perform public.platform_admin_save_licence_campaign(a,sb,false,6200,6200,null,null,null,null,'test'); raise exception 'foreign season accepted'; exception when no_data_found then null; end;
 begin perform public.platform_admin_save_licence_campaign(a,sa,false,6200,6200,null,null,format('templates/%s/%s/application-form.pdf',b,sb),null,'test'); raise exception 'foreign template accepted'; exception when invalid_parameter_value then null; end;
 perform public.platform_admin_save_licence_campaign(a,sa,false,6200,6200,null,null,format('templates/%s/%s/application-form.pdf',a,sa),null,'test');
 begin perform public.platform_admin_save_licence_campaign(a,sa,true,6200,6200,null,null,format('templates/%s/%s/application-form.pdf',a,sa),null,'helloasso'); raise exception 'legacy provider gate bypassed'; exception when insufficient_privilege then null; end;
 begin perform public.platform_admin_review_licence_request(a,rb,'reject','test',null); raise exception 'foreign review accepted'; exception when insufficient_privilege then null; end;
 begin perform public.platform_admin_attach_licence_document(a,rb,'wrong','x.pdf','application/pdf'); raise exception 'foreign attachment accepted'; exception when insufficient_privilege then null; end;
end $$;

-- File operations use the actual Storage RLS, not just a mocked UI.
insert into storage.objects values ('licence-documents','templates/00000000-0000-0000-0000-000000000010/00000000-0000-0000-0000-000000000011/application-form.pdf',auth.uid()::text,'{"mimetype":"application/pdf"}');
insert into storage.objects values ('licence-documents','requests/00000000-0000-0000-0000-000000000002/00000000-0000-0000-0000-000000000100/admin-22222222-2222-4222-8222-222222222222',auth.uid()::text,'{"mimetype":"application/pdf"}');
do $$ begin
 begin
  insert into storage.objects values ('licence-documents','templates/00000000-0000-0000-0000-000000000020/00000000-0000-0000-0000-000000000021/application-form.pdf',auth.uid()::text,'{"mimetype":"application/pdf"}');
  raise exception 'foreign template upload accepted';
 exception when insufficient_privilege then null; end;
 begin
  insert into storage.objects values ('licence-documents','requests/00000000-0000-0000-0000-000000000002/00000000-0000-0000-0000-000000000200/admin-33333333-3333-4333-8333-333333333333',auth.uid()::text,'{"mimetype":"application/pdf"}');
  raise exception 'foreign attachment upload accepted';
 exception when insufficient_privilege then null; end;
end $$;
select public.platform_admin_attach_licence_document('00000000-0000-0000-0000-000000000010','00000000-0000-0000-0000-000000000100','requests/00000000-0000-0000-0000-000000000002/00000000-0000-0000-0000-000000000100/admin-22222222-2222-4222-8222-222222222222','replacement.pdf','application/pdf');
do $$ begin
 if (select count(*) from storage.objects where name like '%/admin-22222222-2222-4222-8222-222222222222')<>1 then raise exception 'attached document unavailable'; end if;
end $$;
select public.platform_admin_review_licence_request('00000000-0000-0000-0000-000000000010','00000000-0000-0000-0000-000000000100','approve',null,null);
select public.platform_admin_review_licence_request('00000000-0000-0000-0000-000000000010','00000000-0000-0000-0000-000000000100','mark_licensed',null,null);
reset role;
do $$ begin
 if not exists(select 1 from public.licence_requests where id='00000000-0000-0000-0000-000000000100' and status='licensed') then raise exception 'review failed'; end if;
 if (select count(*) from public.payments where status='paid')<>1 then raise exception 'payment changed'; end if;
 if exists(select 1 from public.licence_campaigns where club_id='00000000-0000-0000-0000-000000000020') then raise exception 'foreign campaign mutated'; end if;
 if has_function_privilege('authenticated','pilotoki_private.licence_settings_for_club(uuid)','execute') or has_function_privilege('anon','public.platform_admin_get_licence_settings(uuid)','execute') then raise exception 'private or anonymous routine exposed'; end if;
end $$;
-- Expiration and module deactivation revoke the extra access.
update pilotoki_private.club_module_profiles set modules='{"licences":false}' where club_id='00000000-0000-0000-0000-000000000010';
set role authenticated;
do $$ begin
 begin perform public.platform_admin_list_licence_requests('00000000-0000-0000-0000-000000000010'); raise exception 'disabled module accepted'; exception when insufficient_privilege then null; end;
 if exists(select 1 from storage.objects where name like '%/admin-22222222-2222-4222-8222-222222222222') then raise exception 'disabled module exposed document'; end if;
end $$;
reset role;
update pilotoki_private.club_module_profiles set modules='{"licences":true}' where club_id='00000000-0000-0000-0000-000000000010';
update pilotoki_private.platform_admin_leases set expires_at=now()-interval '1 second';
set role authenticated;
do $$ begin
 begin perform public.platform_admin_get_licence_settings('00000000-0000-0000-0000-000000000010'); raise exception 'expired lease accepted'; exception when insufficient_privilege then null; end;
 if exists(select 1 from storage.objects where name like '%/admin-22222222-2222-4222-8222-222222222222') then raise exception 'expired lease exposed document'; end if;
end $$;
reset role;
select 'Scoped licence security passed' as result;

