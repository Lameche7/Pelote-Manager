\set ON_ERROR_STOP on
create role anon;
create role authenticated;
create role service_role bypassrls;
create schema auth;
create schema storage;
create schema pilotoki_private;
create schema licence_read_private;
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
grant usage on schema auth,storage to authenticated;
create type public.licence_request_status as enum ('pending_documents','pending_payment','ready_for_review','document_rejected','approved','licensed','cancelled');
create type public.licence_request_type as enum ('renewal','first_application');
create type public.payment_provider as enum ('helloasso','stripe');
create type public.payment_status as enum ('pending','authorized','paid','failed','cancelled','refunded','expired');
create type user_role as enum ('visitor');
create type membership_status as enum ('pending');
create table public.clubs(id uuid primary key,name text);
create table public.club_seasons(id uuid primary key,club_id uuid,name text,starts_on date,ends_on date,is_active boolean);
create table public.club_members(id uuid not null default gen_random_uuid(),
 licence_number text not null,
 last_name text not null,
 first_name text not null,
 birth_date date not null,
 email text,
 phone text,
 gender text not null,
 is_active boolean not null default true,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 club_id uuid not null,
 licence_number_normalized text not null,
 last_name_normalized text not null,
 first_name_normalized text not null,
 sport_player_id uuid, primary key(id));
create table public.profiles(id uuid not null,
 email text not null,
 first_name text,
 last_name text,
 display_name text,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 role user_role not null default 'visitor'::user_role,
 membership_status membership_status not null default 'pending'::membership_status,
 membership_valid_until date,
 membership_validated_at timestamptz,
 membership_validated_by uuid,
 member_id uuid,
 sport_player_id uuid, primary key(id));
create table public.club_member_seasons(id uuid not null default gen_random_uuid(),
 club_member_id uuid not null,
 club_id uuid not null,
 club_season_id uuid not null,
 ranking text,
 category text not null,
 is_licensed boolean not null default true,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 created_by uuid,
 updated_by uuid, primary key(id), unique(club_member_id,club_season_id));
create table public.licence_campaigns(id uuid not null default gen_random_uuid(),
 club_id uuid not null,
 club_season_id uuid not null,
 is_open boolean not null default false,
 opens_at timestamptz,
 closes_at timestamptz,
 renewal_price_cents integer not null default 0,
 first_application_price_cents integer not null default 0,
 application_form_path text,
 instructions text,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 created_by uuid,
 updated_by uuid,
 payment_mode text not null, primary key(id), unique(club_id,club_season_id));
create table public.licence_requests(id uuid not null default gen_random_uuid(),
 campaign_id uuid not null,
 club_id uuid not null,
 club_season_id uuid not null,
 profile_id uuid not null,
 club_member_id uuid,
 request_type licence_request_type not null,
 status licence_request_status not null default 'pending_documents'::licence_request_status,
 amount_cents integer not null,
 first_name text not null,
 last_name text not null,
 birth_date date,
 gender text,
 email text not null,
 phone text,
 document_path text,
 document_original_name text,
 document_mime_type text,
 document_uploaded_at timestamptz,
 rejection_reason text,
 reviewed_at timestamptz,
 reviewed_by uuid,
 licensed_at timestamptz,
 licensed_by uuid,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(), primary key(id), unique(campaign_id,profile_id));
create table public.payments(id uuid not null default gen_random_uuid(),
 reservation_id uuid,
 provider payment_provider not null default 'helloasso'::payment_provider,
 status payment_status not null default 'pending'::payment_status,
 amount_cents integer not null,
 currency text not null default 'EUR'::text,
 provider_checkout_intent_id text,
 provider_order_id text,
 provider_payment_id text,
 redirect_url text,
 metadata jsonb not null default '{}'::jsonb,
 failure_reason text,
 paid_at timestamptz,
 refunded_at timestamptz,
 expires_at timestamptz not null default (now() + '00:45:00'::interval),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 payer_profile_id uuid,
 licence_request_id uuid,
 payment_context text not null default 'reservation'::text, primary key(id));
create unique index payment_open on public.payments(licence_request_id) where status in ('pending','authorized');
create unique index payment_paid on public.payments(licence_request_id) where status='paid';
create table public.payment_events(payment_id uuid,provider public.payment_provider default 'helloasso',provider_event_key text,event_type text,payload jsonb,processed_at timestamptz,unique(provider,provider_event_key));
create table storage.objects(bucket_id text,name text,owner_id text,metadata jsonb);
create table pilotoki_private.club_module_profiles(club_id uuid primary key,modules jsonb);
create function pilotoki_private.shared_club_module_enabled(uuid,text) returns boolean language sql stable as $$ select true $$;
create function pilotoki_private.platform_licences_allowed(uuid) returns boolean language sql stable as $$ select auth.uid()='00000000-0000-0000-0000-000000000009' and $1='00000000-0000-0000-0000-000000000010' $$;
create function public.has_club_permission(uuid,text) returns boolean language sql stable as $$ select auth.uid()='00000000-0000-0000-0000-000000000001' and $1='00000000-0000-0000-0000-000000000010' and $2='members.manage' $$;
create function public.normalize_member_identity(text) returns text language sql immutable as $$ select lower($1) $$;
create function pilotoki_private.licence_payment_methods_for_club(uuid) returns jsonb language sql stable as $$ select '["stripe","helloasso"]'::jsonb $$;
CREATE OR REPLACE FUNCTION public.profile_club_member_id(target_profile_id uuid, target_club_id uuid)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select member.id
  from public.profiles as profile
  join public.club_members as member
    on member.club_id = target_club_id
   and member.is_active
   and (
     (profile.sport_player_id is not null and member.sport_player_id = profile.sport_player_id)
     or member.id = profile.member_id
   )
  where profile.id = target_profile_id
  order by
    case when profile.sport_player_id is not null
      and member.sport_player_id = profile.sport_player_id then 0 else 1 end,
    member.updated_at desc,
    member.id
  limit 1;
$function$
;
alter table public.licence_requests enable row level security;
create policy request_read on public.licence_requests for select to authenticated using (profile_id=auth.uid() or public.has_club_permission(club_id,'members.manage'));
grant select on public.licence_requests to authenticated;
alter table storage.objects enable row level security;
grant select,insert on storage.objects to authenticated;
create policy local_admin_read on storage.objects for select to authenticated using (exists(select 1 from public.licence_requests r where r.document_path=name and public.has_club_permission(r.club_id,'members.manage')));
\ir ../../supabase/migrations/20261230151846_licence_manual_payment_provider.sql
\ir ../../supabase/migrations/20261230151859_licence_manual_administration.sql
create policy platform_insert on storage.objects for insert to authenticated with check (public.platform_can_access_licence_object(name,'insert'));
CREATE OR REPLACE FUNCTION public.admin_attach_licence_document(target_request_id uuid, target_path text, original_name text, mime_type text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare resolved_club_id uuid;
begin
  select r.club_id into resolved_club_id from public.licence_requests r where r.id=target_request_id;
  if auth.uid() is null or resolved_club_id is null or not coalesce(public.has_club_permission(resolved_club_id,'members.manage'),false) then
    raise exception 'Forbidden' using errcode='42501';
  end if;
  perform pilotoki_private.attach_licence_document_for_club(resolved_club_id, target_request_id, target_path, original_name, mime_type);
end $function$
;
create function public.test_summary(uuid) returns jsonb language sql security definer as $$ select pilotoki_private.licence_campaign_summary_for_club($1) $$;
create function public.test_reader(uuid,uuid) returns jsonb language sql security definer as $$ select licence_read_private.followup_rows($1,$2) $$;
insert into public.clubs values ('00000000-0000-0000-0000-000000000010','A'),('00000000-0000-0000-0000-000000000020','B');
insert into public.club_seasons values ('00000000-0000-0000-0000-000000000011','00000000-0000-0000-0000-000000000010','A','2026-09-01','2027-08-31',true),('00000000-0000-0000-0000-000000000021','00000000-0000-0000-0000-000000000020','B','2026-09-01','2027-08-31',true);
insert into public.licence_campaigns(id,club_id,club_season_id,is_open,renewal_price_cents,first_application_price_cents,payment_mode) values
 ('00000000-0000-0000-0000-000000000013','00000000-0000-0000-0000-000000000010','00000000-0000-0000-0000-000000000011',true,6200,6200,'stripe'),
 ('00000000-0000-0000-0000-000000000023','00000000-0000-0000-0000-000000000020','00000000-0000-0000-0000-000000000021',true,6200,6200,'stripe');
insert into public.profiles(id,email) values ('00000000-0000-0000-0000-000000000001','admin@example.test'),('00000000-0000-0000-0000-000000000009','lease@example.test'),('00000000-0000-0000-0000-000000000002','reader@example.test');
insert into public.club_members(id,club_id,licence_number,last_name,first_name,birth_date,gender,licence_number_normalized,last_name_normalized,first_name_normalized)
 values ('00000000-0000-0000-0000-000000000012','00000000-0000-0000-0000-000000000010','A12','Test','Sans compte','1990-01-01','male','a12','test','sans compte'),
 ('00000000-0000-0000-0000-000000000014','00000000-0000-0000-0000-000000000010','A14','Test','En ligne','1990-01-01','female','a14','test','en ligne'),
 ('00000000-0000-0000-0000-000000000022','00000000-0000-0000-0000-000000000020','B22','Test','Autre club','1990-01-01','female','b22','test','autre club');
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
set role authenticated;
do $$
declare a uuid:='00000000-0000-0000-0000-000000000010'; b uuid:='00000000-0000-0000-0000-000000000020'; sa uuid:='00000000-0000-0000-0000-000000000011'; m uuid:='00000000-0000-0000-0000-000000000012'; foreign_m uuid:='00000000-0000-0000-0000-000000000022'; r uuid; path text;
begin
 if jsonb_array_length(public.admin_search_licence_renewal_candidates(a,sa,'test'))<>2 then raise exception 'incorrect search'; end if;
 begin perform public.admin_create_licence_renewal(a,sa,foreign_m); raise exception 'foreign member accepted'; exception when no_data_found then null; end;
 r:=public.admin_create_licence_renewal(a,sa,m);
 if r<>public.admin_create_licence_renewal(a,sa,m) then raise exception 'duplicate dossier'; end if;
 if not exists(select 1 from public.licence_requests where id=r and profile_id is null and admin_created_by=auth.uid()) then raise exception 'fake account or no audit'; end if;
 perform public.admin_set_licence_manual_payment(a,r,'record','cheque',current_date,null);
 perform public.admin_set_licence_manual_payment(a,r,'record','cheque',current_date,null);
 if (public.test_summary(a)->0->>'receivedCents')::int<>6200 then raise exception 'bad summary'; end if;
 if (public.test_reader(a,sa)->0->>'paid')::boolean is distinct from true then raise exception 'manual not in reader'; end if;
 path:=format('requests/%s/%s/admin-11111111-1111-4111-8111-111111111111',m,r);
 insert into storage.objects values ('licence-documents',path,auth.uid()::text,'{"mimetype":"application/pdf"}');
 perform public.admin_attach_licence_document(r,path,'certificate.pdf','application/pdf');
 if not exists(select 1 from public.licence_requests where id=r and status='ready_for_review') then raise exception 'not ready'; end if;
 perform public.admin_set_licence_manual_payment(a,r,'cancel',null,null,'Correction');
 if not exists(select 1 from public.licence_requests where id=r and status='pending_payment') then raise exception 'bad cancellation'; end if;
 if (public.test_summary(a)->0->>'receivedCents')::int<>0 then raise exception 'cancelled amount counted'; end if;
 perform public.admin_set_licence_manual_payment(a,r,'record','transfer',current_date,'Reçu');
 if not exists(select 1 from public.licence_requests where id=r and status='ready_for_review') then raise exception 'payment after document failed'; end if;
 perform set_config('test.request',r::text,false);
end $$;
reset role;
do $$ begin
 if (select count(*) from public.payments where status='paid' and provider='manual')<>1 then raise exception 'duplicate paid'; end if;
 if exists(select 1 from public.payments where provider='manual' and (provider_checkout_intent_id is not null or provider_payment_id is not null)) then raise exception 'fake provider ID'; end if;
end $$;
-- A later account linked to exactly the member claims the original dossier.
insert into public.profiles(id,email,member_id) values ('00000000-0000-0000-0000-000000000003','player@example.test','00000000-0000-0000-0000-000000000012');
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
set role authenticated;
do $$ declare r uuid:=current_setting('test.request')::uuid; a uuid:='00000000-0000-0000-0000-000000000010';
begin
 if public.claim_my_licence_renewal(a)<>r or public.start_my_licence_request_for_club(a,'{}')<>r then raise exception 'claim or start duplicate'; end if;
 if (select count(*) from storage.objects where name like '%'||r::text||'%')<>1 then raise exception 'claimed player cannot access document'; end if;
 begin perform public.admin_set_licence_manual_payment(a,r,'cancel',null,null,'test'); raise exception 'player modified payment'; exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
do $$ declare r uuid:=current_setting('test.request')::uuid; a uuid:='00000000-0000-0000-0000-000000000010'; sa uuid:='00000000-0000-0000-0000-000000000011'; m uuid:='00000000-0000-0000-0000-000000000012';
begin
 if public.claim_my_licence_renewal(a) is not null then raise exception 'reader claimed another dossier'; end if;
 begin perform public.admin_search_licence_renewal_candidates(a,sa,'test'); raise exception 'reader searches'; exception when insufficient_privilege then null; end;
 begin perform public.admin_create_licence_renewal(a,sa,m); raise exception 'reader creates'; exception when insufficient_privilege then null; end;
 begin perform public.admin_set_licence_manual_payment(a,r,'record','cash',current_date,null); raise exception 'reader modifies'; exception when insufficient_privilege then null; end;
 if exists(select 1 from storage.objects) then raise exception 'reader sees document'; end if;
end $$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000009',false);
do $$ declare a uuid:='00000000-0000-0000-0000-000000000010'; b uuid:='00000000-0000-0000-0000-000000000020'; sa uuid:='00000000-0000-0000-0000-000000000011'; m uuid:='00000000-0000-0000-0000-000000000014'; r uuid;
begin
 r:=public.admin_create_licence_renewal(a,sa,m);
 if not public.platform_can_access_licence_object(format('requests/%s/%s/admin-11111111-1111-4111-8111-111111111111',m,r),'insert') then raise exception 'lease upload denied'; end if;
 begin perform public.admin_set_licence_manual_payment(b,r,'record','cash',current_date,null); raise exception 'foreign club'; exception when insufficient_privilege then null; end;
 perform set_config('test.online',r::text,false);
end $$;
reset role;
insert into public.payments(licence_request_id,provider,status,payment_context,amount_cents) values(current_setting('test.online')::uuid,'stripe','pending','licence',6200);
set role authenticated;
do $$ begin
 begin perform public.admin_set_licence_manual_payment('00000000-0000-0000-0000-000000000010',current_setting('test.online')::uuid,'record','cash',current_date,null); raise exception 'active online payment accepted' using errcode='22023'; exception when raise_exception then null; end;
end $$;
reset role;
update public.payments set status='paid',paid_at=now(),provider_checkout_intent_id='cs_live_test' where licence_request_id=current_setting('test.online')::uuid;
set role authenticated;
do $$ begin
 begin perform public.admin_set_licence_manual_payment('00000000-0000-0000-0000-000000000010',current_setting('test.online')::uuid,'record','cash',current_date,null); raise exception 'existing online payment accepted' using errcode='22023'; exception when raise_exception then null; end;
 begin perform public.admin_set_licence_manual_payment('00000000-0000-0000-0000-000000000010',current_setting('test.online')::uuid,'cancel',null,null,'test'); raise exception 'online payment cancelled'; exception when invalid_parameter_value then null; end;
end $$;
reset role;
do $$ begin
 if (select count(*) from public.payments where provider='stripe' and status='paid')<>1 then raise exception 'real payment modified'; end if;
 if has_function_privilege('anon','public.admin_set_licence_manual_payment(uuid,uuid,text,text,date,text)','execute') then raise exception 'anon execute granted'; end if;
end $$;

-- Read-only administrative roster adds members without fabricating requests.
grant usage on schema licence_read_private to authenticated;
\ir ../../supabase/migrations/20261230162851_licence_complete_admin_roster.sql
insert into public.club_seasons values ('00000000-0000-0000-0000-000000000015','00000000-0000-0000-0000-000000000010','Previous','2025-09-01','2026-08-31',false);
insert into public.club_members(id,club_id,licence_number,last_name,first_name,birth_date,gender,licence_number_normalized,last_name_normalized,first_name_normalized,is_active) values
 ('00000000-0000-0000-0000-000000000016','00000000-0000-0000-0000-000000000010','A16','Aucun','Dossier','1990-01-01','male','a16','aucun','dossier',true),
 ('00000000-0000-0000-0000-000000000017','00000000-0000-0000-0000-000000000010','A17','Licence','Active','1990-01-01','male','a17','licence','active',false),
 ('00000000-0000-0000-0000-000000000018','00000000-0000-0000-0000-000000000010','A18','Ancien','Licencie','1990-01-01','male','a18','ancien','licencie',false),
 ('00000000-0000-0000-0000-000000000019','00000000-0000-0000-0000-000000000010','A19','Archive','Hors saison','1990-01-01','male','a19','archive','hors saison',false);
insert into public.club_member_seasons(club_member_id,club_id,club_season_id,category,is_licensed) values
 ('00000000-0000-0000-0000-000000000017','00000000-0000-0000-0000-000000000010','00000000-0000-0000-0000-000000000011','senior',true),
 ('00000000-0000-0000-0000-000000000018','00000000-0000-0000-0000-000000000010','00000000-0000-0000-0000-000000000015','senior',true);
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
set role authenticated;
do $$
declare a uuid:='00000000-0000-0000-0000-000000000010'; sa uuid:='00000000-0000-0000-0000-000000000011'; b uuid:='00000000-0000-0000-0000-000000000020'; sb uuid:='00000000-0000-0000-0000-000000000021'; rows jsonb; member_id uuid:='00000000-0000-0000-0000-000000000016';
begin
 rows:=public.admin_list_members_without_licence_request(a,sa);
 if jsonb_array_length(rows)<>3 then raise exception 'expected three missing dossiers: %',rows; end if;
 if not rows @> '[{"licenceNumber":"A16","registered":false,"isActive":true},{"licenceNumber":"A17","registered":true,"isActive":false},{"licenceNumber":"A18","registered":false,"isActive":false}]'::jsonb then raise exception 'wrong roster content'; end if;
 if jsonb_array_length(public.admin_list_members_without_licence_request(a,'00000000-0000-0000-0000-000000000015'))<>4 then raise exception 'wrong historical season or active members'; end if;
 if rows::text ~ 'A12|A14|A19|B22|email|profileId|document' then raise exception 'duplicate or extra fields exposed'; end if;
 begin perform public.admin_list_members_without_licence_request(b,sb); raise exception 'foreign club read'; exception when insufficient_privilege then null; end;
 begin perform public.admin_list_members_without_licence_request(a,sb); raise exception 'foreign season read'; exception when no_data_found then null; end;
 perform public.admin_create_licence_renewal(a,sa,member_id);
 rows:=public.admin_list_members_without_licence_request(a,sa);
 if jsonb_array_length(rows)<>2 or rows::text like '%A16%' then raise exception 'created member still in missing roster'; end if;
end $$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000009',false);
do $$ begin
 if jsonb_array_length(public.admin_list_members_without_licence_request('00000000-0000-0000-0000-000000000010','00000000-0000-0000-0000-000000000011'))<>2 then raise exception 'superadmin lease denied'; end if;
end $$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
do $$ begin
 begin perform public.admin_list_members_without_licence_request('00000000-0000-0000-0000-000000000010','00000000-0000-0000-0000-000000000011'); raise exception 'reader gained privileged roster'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
 if has_function_privilege('anon','public.admin_list_members_without_licence_request(uuid,uuid)','execute') then raise exception 'anonymous roster exposed'; end if;
 if (select count(*) from public.licence_requests)<>3 then raise exception 'roster read changed dossiers'; end if;
end $$;

-- Expired HelloAsso attempts must not prevent a verified manual receipt.
\ir ../../supabase/migrations/20261230175111_licence_manual_expired_helloasso.sql
do $$
declare a uuid:='00000000-0000-0000-0000-000000000010'; sa uuid:='00000000-0000-0000-0000-000000000011'; c uuid:='00000000-0000-0000-0000-000000000013'; kind text; m uuid; r uuid; p uuid;
begin
 foreach kind in array array['expired','active','authorized','stripe','order','event','paymentid','paidtime','refundedtime','paid'] loop
  insert into public.club_members(club_id,licence_number,last_name,first_name,birth_date,gender,licence_number_normalized,last_name_normalized,first_name_normalized)
   values(a,'expiry-'||kind,'Expiry',kind,'1990-01-01','male','expiry-'||kind,'expiry',kind) returning id into m;
  insert into public.licence_requests(campaign_id,club_id,club_season_id,club_member_id,request_type,amount_cents,status,first_name,last_name,email)
   values(c,a,sa,m,'renewal',6200,'pending_documents',kind,'Expiry','') returning id into r;
  insert into public.payments(licence_request_id,provider,status,payment_context,amount_cents,expires_at,provider_checkout_intent_id,provider_order_id,provider_payment_id,paid_at,refunded_at)
   values(r,case when kind='stripe' then 'stripe'::public.payment_provider else 'helloasso'::public.payment_provider end,
    case when kind='authorized' then 'authorized'::public.payment_status when kind='paid' then 'paid'::public.payment_status else 'pending'::public.payment_status end,
    'licence',6200,case when kind='active' then now()+interval '20 minutes' else now()-interval '7 days' end,
    'checkout-'||kind,case when kind='order' then 'order-1' end,case when kind='paymentid' then 'payment-1' end,
    case when kind in ('paidtime','paid') then now()-interval '7 days' end,case when kind='refundedtime' then now()-interval '7 days' end) returning id into p;
  if kind='event' then
    insert into public.payment_events(payment_id,provider_event_key,event_type,payload) values(p,'event-1','Order','{}');
  end if;
  perform set_config('test.expiry_'||kind,r::text,false);
 end loop;
end $$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
set role authenticated;
do $$
declare a uuid:='00000000-0000-0000-0000-000000000010'; kind text; r uuid:=current_setting('test.expiry_expired')::uuid;
begin
 perform public.admin_set_licence_manual_payment(a,r,'record','cheque',current_date,null);
 perform public.admin_set_licence_manual_payment(a,r,'record','cheque',current_date,null);
 if not exists(select 1 from public.licence_requests where id=r and status='pending_documents') then raise exception 'incorrect request state'; end if;
 foreach kind in array array['active','authorized','stripe','order','event','paymentid','paidtime','refundedtime','paid'] loop
  begin
   perform public.admin_set_licence_manual_payment(a,current_setting('test.expiry_'||kind)::uuid,'record','cheque',current_date,null);
   raise exception 'unsafe manual receipt accepted: %',kind using errcode='22023';
  exception when raise_exception then null;
  end;
 end loop;
end $$;
reset role;
do $$
declare r uuid:=current_setting('test.expiry_expired')::uuid; kind text;
begin
 if not exists(select 1 from public.payments where licence_request_id=r and provider='helloasso' and status='expired' and provider_checkout_intent_id='checkout-expired' and metadata->>'manual_expired_by'='00000000-0000-0000-0000-000000000001') then raise exception 'expired attempt not preserved with audit'; end if;
 if (select count(*) from public.payments where licence_request_id=r and provider='manual' and status='paid' and amount_cents=6200)<>1 then raise exception 'manual receipt missing or duplicate'; end if;
 foreach kind in array array['active','authorized','stripe','order','event','paymentid','paidtime','refundedtime','paid'] loop
  if (select count(*) from public.payments where licence_request_id=current_setting('test.expiry_'||kind)::uuid)<>1 or not exists(select 1 from public.payments where licence_request_id=current_setting('test.expiry_'||kind)::uuid and status=case when kind='authorized' then 'authorized'::public.payment_status when kind='paid' then 'paid'::public.payment_status else 'pending'::public.payment_status end) then raise exception 'protected payment changed: %',kind; end if;
 end loop;
end $$;

-- Unlinked existing members cannot start and pay for a duplicate first licence.
\ir ../../supabase/migrations/20261230180308_licence_existing_member_first_application_guard.sql
update public.licence_campaigns set application_form_path='templates/test/application-form.pdf';
insert into public.club_members(club_id,licence_number,last_name,first_name,birth_date,gender,licence_number_normalized,last_name_normalized,first_name_normalized,email,is_active)
values
 ('00000000-0000-0000-0000-000000000010','MATCH1','Existing','Member','1990-02-01','male','match1','existing','member','existing@example.test',true),
 ('00000000-0000-0000-0000-000000000010','MATCH2','Historic','Member','1980-02-01','male','match2','historic','member','old@example.test',false),
 ('00000000-0000-0000-0000-000000000020','MATCH3','Other','Club','1990-02-01','male','match3','other','club','other@example.test',true);
insert into public.profiles(id,email,first_name,last_name) values
 ('00000000-0000-0000-0000-000000000101','existing@example.test','Member','Existing'),
 ('00000000-0000-0000-0000-000000000102','different@example.test','Member','Existing'),
 ('00000000-0000-0000-0000-000000000103','old@example.test','Member','Historic'),
 ('00000000-0000-0000-0000-000000000104','new@example.test','New','Applicant'),
 ('00000000-0000-0000-0000-000000000105','other@example.test','Club','Other'),
 ('00000000-0000-0000-0000-000000000106','homonym@example.test','Member','Existing');
set role authenticated;
do $$
declare a uuid:='00000000-0000-0000-0000-000000000010'; b uuid:='00000000-0000-0000-0000-000000000020'; actor uuid; r uuid; msg text; birth text; club uuid; last_value text; first_value text;
begin
 -- Exact normalized names and birth date protect even a different account email.
 foreach actor in array array['00000000-0000-0000-0000-000000000101'::uuid,'00000000-0000-0000-0000-000000000102'::uuid,'00000000-0000-0000-0000-000000000103'::uuid] loop
  perform set_config('request.jwt.claim.sub',actor::text,false);
  begin
   perform public.start_my_licence_request_for_club(a,jsonb_build_object('firstName','MEMBER','lastName',case when actor::text like '%103' then 'HISTORIC' else 'EXISTING' end,'birthDate',case when actor::text like '%103' then '1980-02-01' else '1990-02-01' end,'gender','male'));
   raise exception 'duplicate first application allowed' using errcode='22023';
  exception when raise_exception then
   get stacked diagnostics msg=message_text;
   if msg not like '%Rattacher ma licence%' then raise exception 'unexpected error: %',msg using errcode='22023'; end if;
  end;
  if exists(select 1 from public.licence_requests where profile_id=actor) then raise exception 'blocked application persisted'; end if;
 end loop;
 -- Genuine new applicant, same identity at a different club, and homonym with
 -- a different birth date: the first application remains available.
 foreach actor in array array['00000000-0000-0000-0000-000000000104'::uuid,'00000000-0000-0000-0000-000000000105'::uuid,'00000000-0000-0000-0000-000000000106'::uuid] loop
  perform set_config('request.jwt.claim.sub',actor::text,false);
  first_value:=case when actor::text like '%104' then 'New' when actor::text like '%105' then 'Club' else 'Member' end;
  last_value:=case when actor::text like '%104' then 'Applicant' when actor::text like '%105' then 'Other' else 'Existing' end;
  birth:=case when actor::text like '%106' then '1991-02-01' else '1990-02-01' end;
  r:=public.start_my_licence_request_for_club(a,jsonb_build_object('firstName',first_value,'lastName',last_value,'birthDate',birth,'gender','male'));
  if not exists(select 1 from public.licence_requests where id=r and profile_id=actor and request_type='first_application' and club_member_id is null) then raise exception 'genuine first application blocked'; end if;
  if r<>public.start_my_licence_request_for_club(a,'{}') then raise exception 'first application retry changed dossier'; end if;
 end loop;
 -- A matching identity in B is blocked in B as well (guard is club-scoped, not club-specific).
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000105',false);
 begin
  perform public.start_my_licence_request_for_club(b,'{"firstName":"Club","lastName":"Other","birthDate":"1990-02-01","gender":"male"}');
  raise exception 'club B duplicate allowed' using errcode='22023';
 exception when raise_exception then
  get stacked diagnostics msg=message_text;
  if msg not like '%Rattacher ma licence%' then raise exception 'unexpected error: %',msg using errcode='22023'; end if;
 end;
end $$;
reset role;
-- No account is automatically linked just from submitted personal details.
do $$ begin
 if exists(select 1 from public.profiles where id::text like '00000000-0000-0000-0000-00000000010%' and (member_id is not null or sport_player_id is not null)) then raise exception 'identity check granted account link'; end if;
 if has_function_privilege('anon','public.start_my_licence_request_for_club(uuid,jsonb)','execute') then raise exception 'anonymous start permission'; end if;
end $$;
-- Once the existing verified account-link workflow has resolved the identity,
-- the same applicant starts a renewal of the original member record.
update public.profiles set member_id=(select id from public.club_members where licence_number='MATCH1') where id='00000000-0000-0000-0000-000000000101';
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000101',false);
set role authenticated;
do $$ declare r uuid;
begin
 r:=public.start_my_licence_request_for_club('00000000-0000-0000-0000-000000000010','{}');
 if not exists(select 1 from public.licence_requests where id=r and request_type='renewal' and club_member_id is not null) then raise exception 'legitimate renewal blocked'; end if;
 if r<>public.start_my_licence_request_for_club('00000000-0000-0000-0000-000000000010','{}') then raise exception 'renewal retry duplicated dossier'; end if;
end $$;
reset role;
