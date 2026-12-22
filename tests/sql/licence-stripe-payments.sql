\set ON_ERROR_STOP on
create role anon;
create role authenticated;
create role service_role bypassrls;
create schema auth;
create schema pilotoki_private;
create schema storage;
create function auth.uid() returns uuid language sql stable as $$
 select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
grant usage on schema auth to authenticated, service_role;
create type public.payment_provider as enum ('helloasso');
create type public.payment_status as enum ('pending','authorized','paid','failed','cancelled','refunded','expired');
create type public.licence_request_status as enum ('pending_documents','pending_payment','ready_for_review','document_rejected','approved','licensed','cancelled');
create type public.licence_request_type as enum ('renewal','first_application');
create table public.clubs(id uuid primary key,name text);
create table public.club_payment_policies(club_id uuid primary key,helloasso_enabled boolean not null default false);
create table public.club_stripe_connections(club_id uuid, stripe_account_id text,livemode boolean,charges_enabled boolean,verified_at timestamptz,unique(club_id,livemode));
create table public.club_seasons(id uuid primary key,club_id uuid,name text,starts_on date,ends_on date,is_active boolean);
create table public.licence_campaigns(id uuid primary key default gen_random_uuid(),club_id uuid,club_season_id uuid,is_open boolean,opens_at timestamptz,closes_at timestamptz,renewal_price_cents integer,first_application_price_cents integer,application_form_path text,instructions text,payment_mode text not null default 'test',created_by uuid,updated_by uuid,created_at timestamptz default now(),updated_at timestamptz default now(),unique(club_id,club_season_id));
create table public.licence_requests(id uuid primary key default gen_random_uuid(),club_id uuid,campaign_id uuid,club_season_id uuid,profile_id uuid,club_member_id uuid,request_type public.licence_request_type,amount_cents integer,status public.licence_request_status,document_path text,document_uploaded_at timestamptz,document_mime_type text,first_name text,last_name text,created_at timestamptz default now(),updated_at timestamptz default now());
create table public.payments(id uuid primary key default gen_random_uuid(),reservation_id uuid,licence_request_id uuid,provider public.payment_provider not null default 'helloasso',payment_context text,payer_profile_id uuid,status public.payment_status not null default 'pending',amount_cents integer,currency text,expires_at timestamptz,created_at timestamptz default now(),updated_at timestamptz default now(),paid_at timestamptz,refunded_at timestamptz,provider_checkout_intent_id text,provider_order_id text,provider_payment_id text,redirect_url text,failure_reason text,metadata jsonb not null default '{}',unique(provider,provider_checkout_intent_id),unique(provider,provider_payment_id));
create unique index payment_open on public.payments(licence_request_id) where status in ('pending','authorized');
create unique index payment_paid on public.payments(licence_request_id) where status='paid';
create table public.stripe_processed_events(stripe_event_id text primary key,stripe_account_id text,livemode boolean);
create table public.payment_events(payment_id uuid,provider public.payment_provider default 'helloasso',provider_event_key text,event_type text,payload jsonb,processed_at timestamptz,unique(provider,provider_event_key));
create table public.profiles(id uuid primary key,display_name text,email text);
create table public.club_members(id uuid primary key,club_id uuid);
create table public.reservations(id uuid primary key,resource_id uuid,user_id uuid,guest_name text,guest_email text,starts_at timestamptz,payment_plan text,status text);
create table public.reservable_resources(id uuid primary key,club_id uuid,name text);
create table storage.objects(bucket_id text,name text,metadata jsonb);
grant usage on schema storage to service_role;
grant select on storage.objects to service_role;
grant select,insert,update on all tables in schema public to service_role;
alter table public.payments enable row level security;
create function pilotoki_private.shared_club_module_enabled(uuid,text) returns boolean language sql stable as $$ select true $$;
create function pilotoki_private.legacy_helloasso_club_allowed(uuid) returns boolean language sql stable as $$ select true $$;
-- The old overload is intentionally revoked by the migration.
create function public.admin_save_licence_campaign(uuid,boolean,integer,integer,timestamptz,timestamptz,text,text) returns uuid language sql as $$ select null::uuid $$;
\ir ../../supabase/migrations/20261222221000_licence_stripe_provider.sql
\ir ../../supabase/migrations/20261222221100_licence_real_payment_methods.sql

insert into public.clubs values ('00000000-0000-0000-0000-000000000001','Stripe'),('00000000-0000-0000-0000-000000000002','HelloAsso'),('00000000-0000-0000-0000-000000000003','No provider');
insert into public.club_payment_policies values ('00000000-0000-0000-0000-000000000002',true);
insert into public.club_stripe_connections values ('00000000-0000-0000-0000-000000000001','acct_SYNTHETIC',true,true,now()),('00000000-0000-0000-0000-000000000003','acct_TEST',false,true,now());
insert into public.club_seasons values ('00000000-0000-0000-0000-000000000011','00000000-0000-0000-0000-000000000001','Stripe season','2026-09-01','2027-08-31',true),('00000000-0000-0000-0000-000000000022','00000000-0000-0000-0000-000000000002','HA season','2026-09-01','2027-08-31',true);
do $$
declare a uuid:='00000000-0000-0000-0000-000000000001'; b uuid:='00000000-0000-0000-0000-000000000002'; c uuid:='00000000-0000-0000-0000-000000000003';
 sa uuid:='00000000-0000-0000-0000-000000000011'; sb uuid:='00000000-0000-0000-0000-000000000022'; ca uuid; cb uuid;
begin
 if pilotoki_private.licence_payment_methods_for_club(a)<>'["stripe"]'::jsonb or pilotoki_private.licence_payment_methods_for_club(b)<>'["helloasso"]'::jsonb or pilotoki_private.licence_payment_methods_for_club(c)<>'[]'::jsonb then raise exception 'Wrong provider list'; end if;
 begin perform pilotoki_private.save_licence_campaign_for_club(a,sa,true,6200,6200,null,null,'template',null,'test'); raise exception 'test accepted'; exception when invalid_parameter_value then null; end;
 begin perform pilotoki_private.save_licence_campaign_for_club(a,sa,true,6200,6200,null,null,'template',null,'helloasso'); raise exception 'foreign provider accepted'; exception when insufficient_privilege then null; end;
 ca:=pilotoki_private.save_licence_campaign_for_club(a,sa,true,6200,6200,null,null,'template',null,'stripe');
 cb:=pilotoki_private.save_licence_campaign_for_club(b,sb,true,5500,5500,null,null,'template',null,'helloasso');
 if pilotoki_private.licence_settings_for_club(a)->'paymentMethods'<>'["stripe"]'::jsonb then raise exception 'Wrong admin settings'; end if;
 insert into public.licence_requests(id,club_id,campaign_id,club_season_id,profile_id,request_type,amount_cents,status)
 values ('00000000-0000-0000-0000-000000000101',a,ca,sa,'00000000-0000-0000-0000-000000000111','renewal',6200,'pending_documents'),
 ('00000000-0000-0000-0000-000000000102',a,ca,sa,'00000000-0000-0000-0000-000000000112','renewal',6200,'pending_payment'),
 ('00000000-0000-0000-0000-000000000103',b,cb,sb,'00000000-0000-0000-0000-000000000113','renewal',5500,'pending_documents');
end $$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000111',false);
set role authenticated;
do $$
declare p uuid; second_p uuid;
begin
 select payment_id into p from public.prepare_my_licence_payment('00000000-0000-0000-0000-000000000101');
 select payment_id into second_p from public.prepare_my_licence_payment('00000000-0000-0000-0000-000000000101');
 if p is distinct from second_p then raise exception 'duplicate checkout'; end if;
 begin perform public.prepare_my_licence_payment('00000000-0000-0000-0000-000000000102'); raise exception 'foreign payment accepted'; exception when no_data_found then null; end;
 begin perform public.simulate_licence_payment(p,'paid'); raise exception 'simulation allowed'; exception when insufficient_privilege then null; end;
 begin perform public.simulate_payment(p,'paid'); raise exception 'generic simulation allowed'; exception when no_data_found then null; end;
 begin perform public.get_licence_stripe_checkout('00000000-0000-0000-0000-000000000111',p); raise exception 'service endpoint exposed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$
declare p uuid; c uuid:='00000000-0000-0000-0000-000000000001'; r uuid:='00000000-0000-0000-0000-000000000101'; sa uuid:='00000000-0000-0000-0000-000000000011';
begin
 select id into p from public.payments where licence_request_id=r;
 if not exists(select 1 from public.payments where id=p and provider='stripe' and amount_cents=6200 and metadata->>'stripe_account_id'='acct_SYNTHETIC') then raise exception 'Incorrect persisted payment'; end if;
 begin perform pilotoki_private.save_licence_campaign_for_club(c,sa,false,6200,6200,null,null,'template',null,'helloasso'); raise exception 'changed provider after payment'; exception when invalid_parameter_value then null; end;
 begin perform public.register_helloasso_checkout(p,'1','https://example.test'); raise exception 'HA checkout on Stripe'; exception when no_data_found then null; end;
 begin perform public.apply_helloasso_payment_event('foreign','Payment','{}',p,'1',null,'2',6200,'paid'); raise exception 'HA event on Stripe'; exception when no_data_found then null; end;
 update public.payments set expires_at=now()-interval '1 hour' where id=p;
 if (select payment_id from public.prepare_my_licence_payment(r)) is distinct from p then raise exception 'local expiration created duplicate'; end if;
end $$;
set role service_role;
do $$
declare p uuid; x jsonb; r uuid:='00000000-0000-0000-0000-000000000101';
begin
 select id into p from public.payments where licence_request_id=r;
 x:=public.get_licence_stripe_checkout('00000000-0000-0000-0000-000000000111',p);
 if x->>'stripe_account_id'<>'acct_SYNTHETIC' or (x->>'amount_cents')::integer<>6200 then raise exception 'Wrong Stripe checkout'; end if;
 begin perform public.get_licence_stripe_checkout('00000000-0000-0000-0000-000000000112',p); raise exception 'Foreign actor allowed'; exception when insufficient_privilege then null; end;
 if not public.register_licence_stripe_checkout(p,'acct_SYNTHETIC','cs_live_SYNTHETIC') then raise exception 'Session not registered'; end if;
 begin perform public.record_licence_stripe_event('evt_BAD','acct_OTHER',true,p,'cs_live_SYNTHETIC','pi_SYNTHETIC',6200,'eur','paid'); raise exception 'wrong account accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.record_licence_stripe_event('evt_BAD','acct_SYNTHETIC',true,p,'cs_live_SYNTHETIC','pi_SYNTHETIC',6100,'eur','paid'); raise exception 'wrong amount accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.record_licence_stripe_event('evt_BAD','acct_SYNTHETIC',false,p,'cs_live_SYNTHETIC','pi_SYNTHETIC',6200,'eur','paid'); raise exception 'test event accepted'; exception when invalid_parameter_value then null; end;
 if public.record_licence_stripe_event('evt_GOOD','acct_SYNTHETIC',true,p,'cs_live_SYNTHETIC','pi_SYNTHETIC',6200,'eur','paid')<>'recorded' then raise exception 'Payment not recorded'; end if;
 if public.record_licence_stripe_event('evt_GOOD','acct_SYNTHETIC',true,p,'cs_live_SYNTHETIC','pi_SYNTHETIC',6200,'eur','paid')<>'duplicate' then raise exception 'event not idempotent'; end if;
 perform public.record_licence_stripe_event('evt_LATE','acct_SYNTHETIC',true,p,'cs_live_SYNTHETIC',null,6200,'eur','expired');
 if not exists(select 1 from public.payments where id=p and status='paid') or not exists(select 1 from public.licence_requests where id=r and status='pending_documents') then raise exception 'wrong payment or document state'; end if;
end $$;
reset role;
-- HelloAsso path still works, read/write isolated. Real charge history unchanged.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000113',false);
do $$
declare p uuid;
begin
 select payment_id into p from public.prepare_my_licence_payment('00000000-0000-0000-0000-000000000103');
 if not exists(select 1 from public.payments where id=p and provider='helloasso' and amount_cents=5500) then raise exception 'HelloAsso regression'; end if;
end $$;
