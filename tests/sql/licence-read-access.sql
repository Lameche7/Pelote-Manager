\set ON_ERROR_STOP on
create role anon;
create role authenticated;
create schema auth;
create schema pilotoki_private;
create table auth.users(id uuid primary key,email text,email_confirmed_at timestamptz);
create function auth.uid() returns uuid language sql stable as $$
 select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
grant usage on schema auth to authenticated,anon;
create table public.clubs(id uuid primary key,name text);
create table public.profiles(id uuid primary key,first_name text,last_name text);
create table public.club_roles(id uuid primary key,club_id uuid,key text);
create table public.club_memberships(club_id uuid,profile_id uuid,role_id uuid);
create table pilotoki_private.club_module_profiles(club_id uuid primary key,modules jsonb);
create table public.club_seasons(id uuid primary key,club_id uuid,name text,starts_on date);
create table public.licence_campaigns(club_id uuid,club_season_id uuid);
create table public.club_members(id uuid primary key,club_id uuid,licence_number text,first_name text,last_name text);
create table public.club_member_seasons(club_id uuid,club_season_id uuid,club_member_id uuid,is_licensed boolean);
create table public.licence_requests(
 id uuid primary key,club_id uuid,club_season_id uuid,club_member_id uuid,
 first_name text,last_name text,request_type text,status text,
 document_path text,document_uploaded_at timestamptz,created_at timestamptz default now()
);
create table public.payments(
 licence_request_id uuid,payment_context text,status text,provider text,refunded_at timestamptz,
 metadata jsonb,provider_checkout_intent_id text
);
-- Existing guard contracts; the access functions under test are the real SQL.
create function pilotoki_private.shared_club_module_enabled(uuid,text)
returns boolean language sql stable as $$ select $2='licences' $$;
create function pilotoki_private.platform_licences_allowed(uuid)
returns boolean language sql stable as $$ select false $$;
create function public.has_club_permission(uuid,text)
returns boolean language sql stable as $$
 select $2 in ('members.manage','settings.manage') and exists (
   select 1 from public.club_memberships m where m.club_id=$1 and m.profile_id=auth.uid()
 )
$$;

insert into public.clubs values
 ('10000000-0000-0000-0000-000000000001','Club A'),
 ('10000000-0000-0000-0000-000000000002','Club B');
insert into auth.users values
 ('20000000-0000-0000-0000-000000000001','admin@example.test',now()),
 ('20000000-0000-0000-0000-000000000002','reader@example.test',now()),
 ('20000000-0000-0000-0000-000000000003','manager@example.test',now()),
 ('20000000-0000-0000-0000-000000000004','unconfirmed@example.test',null);
insert into public.profiles select id,'Prénom',split_part(email,'@',1) from auth.users;
insert into public.club_roles values
 ('30000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','administrator'),
 ('30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001','treasurer');
insert into public.club_memberships values
 ('10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001','30000000-0000-0000-0000-000000000001'),
 ('10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000003','30000000-0000-0000-0000-000000000002');
insert into pilotoki_private.club_module_profiles values
 ('10000000-0000-0000-0000-000000000001','{"licences":true}'),
 ('10000000-0000-0000-0000-000000000002','{"licences":true}');
insert into public.club_seasons values
 ('40000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','2027','2027-01-01'),
 ('40000000-0000-0000-0000-000000000003','10000000-0000-0000-0000-000000000001','2026','2026-01-01'),
 ('40000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000002','2027','2027-01-01');
insert into public.licence_campaigns select club_id,id from public.club_seasons;
insert into public.club_members
select ('50000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid,
 '10000000-0000-0000-0000-000000000001'::uuid,'F'||i,'Prénom','Dossier '||i
 from generate_series(1,10) i where i<>2 and i<>8;
insert into public.club_member_seasons
select club_id,'40000000-0000-0000-0000-000000000003',id,true
from public.club_members where licence_number<>'F10';
insert into public.club_member_seasons
select club_id,'40000000-0000-0000-0000-000000000001',id,true
from public.club_members where licence_number in ('F1','F10');
insert into public.licence_requests
select ('60000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid,
 case when i=8 then '10000000-0000-0000-0000-000000000002'::uuid
      else '10000000-0000-0000-0000-000000000001'::uuid end,
 case when i=8 then '40000000-0000-0000-0000-000000000002'::uuid
      else '40000000-0000-0000-0000-000000000001'::uuid end,
 case when i=2 then null else ('50000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid end,
 'Prénom','Dossier '||i,
 case when i=2 then 'first_application' else 'renewal' end,
 case when i=3 then 'document_rejected' when i=6 then 'cancelled' else 'pending_documents' end,
 case when i=2 then null else 'secret/document' end,
 case when i=2 then null else now() end,now()
from generate_series(1,8) i;
insert into public.payments
select id,'licence',
 case when last_name='Dossier 4' then 'pending' else 'paid' end,
 'stripe',case when last_name='Dossier 7' then now() else null end,
 case when last_name='Dossier 5' then '{"simulated":true}'::jsonb else '{}'::jsonb end,
 'checkout-fixture'
from public.licence_requests;
-- Duplicate provider events must not duplicate displayed dossier.
insert into public.payments values
 ('60000000-0000-0000-0000-000000000001','licence','paid','helloasso',null,'{}','checkout-duplicate');

\ir ../../supabase/migrations/20261230111031_add_licence_read_followup.sql
-- Extra account-picker fixture, independent of production accounts.
create schema extensions;
create extension unaccent with schema extensions;
alter table public.profiles add column display_name text;
alter table public.licence_requests add column profile_id uuid;
create function public.profile_club_member_id(profile_id uuid, club_id uuid)
returns uuid language sql stable as $$
 select case when profile_id='20000000-0000-0000-0000-000000000002'::uuid
   and club_id='10000000-0000-0000-0000-000000000001'::uuid
   then '50000000-0000-0000-0000-000000000001'::uuid end
$$;
insert into auth.users values
 ('20000000-0000-0000-0000-000000000005','outside@example.test',now()),
 ('20000000-0000-0000-0000-000000000006','new@example.test',now());
insert into public.profiles(id,first_name,last_name) values
 ('20000000-0000-0000-0000-000000000005','Externe','Autre club'),
 ('20000000-0000-0000-0000-000000000006','Nouvelle','Demande');
update public.profiles set first_name='Élodie',last_name='Test' where id='20000000-0000-0000-0000-000000000002';
update public.licence_requests set profile_id='20000000-0000-0000-0000-000000000006'
 where id='60000000-0000-0000-0000-000000000002';
\ir ../../supabase/migrations/20261230142542_add_licence_reader_name_search.sql
\ir ../../supabase/migrations/20261230143953_add_licence_reader_admin_preview.sql

-- Model the existing platform lease guard without granting a club role.
create table pilotoki_private.fixture_preview_leases(profile_id uuid,club_id uuid);
create or replace function pilotoki_private.platform_licences_allowed(uuid)
returns boolean language sql stable as $$
 select exists (select 1 from pilotoki_private.fixture_preview_leases l
 where l.profile_id=auth.uid() and l.club_id=$1)
$$;

set role authenticated;
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',false);
do $$
declare c uuid:='10000000-0000-0000-0000-000000000001';
        p uuid:='20000000-0000-0000-0000-000000000002';
begin
 if public.admin_find_licence_reader(c,'READER@example.test')->>'profileId' is distinct from p::text then
   raise exception 'Exact email lookup failed';
 end if;
 if public.admin_find_licence_reader(c,'unconfirmed@example.test') is not null then
   raise exception 'Unconfirmed account';
 end if;
 if public.admin_find_licence_reader(c,'reader') is not null then
   raise exception 'Partial search leaked identity';
 end if;
 if not public.admin_search_licence_readers(c,'elodie') @> jsonb_build_array(jsonb_build_object('profileId',p)) then
   raise exception 'Accent-insensitive account search failed';
 end if;
 if not public.admin_search_licence_readers(c,'test elodie') @> jsonb_build_array(jsonb_build_object('profileId',p)) then
   raise exception 'Reversed name search failed';
 end if;
 if not public.admin_search_licence_readers(c,'Dossier 1') @> jsonb_build_array(jsonb_build_object('profileId',p)) then
   raise exception 'Club member name search failed';
 end if;
 if not public.admin_search_licence_readers(c,'nouvelle') @> '[{"profileId":"20000000-0000-0000-0000-000000000006"}]' then
   raise exception 'First applicant missing';
 end if;
 if public.admin_search_licence_readers(c,'externe')<>'[]'::jsonb then raise exception 'External names leaked'; end if;
 if public.admin_search_licence_readers(c,'out@')<>'[]'::jsonb then raise exception 'Partial external email leaked'; end if;
 if not public.admin_search_licence_readers(c,'outside@example.test') @> '[{"profileId":"20000000-0000-0000-0000-000000000005"}]' then
   raise exception 'External exact email fallback broken';
 end if;
 if public.admin_search_licence_readers(c,'unconfirmed@example.test')<>'[]'::jsonb then
   raise exception 'Unconfirmed account found';
 end if;
 if public.admin_search_licence_readers(c,'')<>'[]'::jsonb then raise exception 'Empty search exposed accounts'; end if;
 begin
   perform public.admin_search_licence_readers('10000000-0000-0000-0000-000000000002','test');
   raise exception 'Cross-club search accepted';
 exception when insufficient_privilege then null; end;
 -- Preview works before any reader is enabled and does not create access.
 if public.my_licence_read_access()<>'[]'::jsonb then raise exception 'Unexpected reader access'; end if;
 if jsonb_array_length(public.admin_list_licence_readers(c))<>0 then raise exception 'Unexpected grant'; end if;
 perform set_config('test.licence_preview_rows',
   public.admin_preview_licence_read_list(c,'40000000-0000-0000-0000-000000000001')::text,false);
 if jsonb_array_length(current_setting('test.licence_preview_rows')::jsonb)<>9 then raise exception 'Empty admin preview'; end if;
 if public.my_licence_read_access()<>'[]'::jsonb or jsonb_array_length(public.admin_list_licence_readers(c))<>0 then
   raise exception 'Preview created reader permission';
 end if;
 begin
   perform public.my_licence_read_list(c,'40000000-0000-0000-0000-000000000001');
   raise exception 'Preview widened delegated endpoint';
 exception when insufficient_privilege then null; end;
 begin
   perform public.admin_preview_licence_read_list(c,'40000000-0000-0000-0000-000000000002');
   raise exception 'Preview accepted cross-club season';
 exception when insufficient_privilege then null; end;
 begin
   perform public.admin_preview_licence_read_list('10000000-0000-0000-0000-000000000002','40000000-0000-0000-0000-000000000002');
   raise exception 'Preview accepted unrelated club';
 exception when insufficient_privilege then null; end;
 begin
   perform licence_read_private.followup_rows(c,'40000000-0000-0000-0000-000000000001');
   raise exception 'Private projection callable directly';
 exception when insufficient_privilege then null; end;
 perform public.admin_set_licence_reader(c,p,true);
 if jsonb_array_length(public.admin_list_licence_readers(c))<>1 then
   raise exception 'Grant not visible to admin';
 end if;
 begin
   perform public.admin_set_licence_reader('10000000-0000-0000-0000-000000000002',p,true);
   raise exception 'Cross-club grant accepted';
 exception when insufficient_privilege then null; end;
end $$;

select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000003',false);
do $$
begin
 begin
   perform public.admin_list_licence_readers('10000000-0000-0000-0000-000000000001');
   raise exception 'Non administrator can manage';
 exception when insufficient_privilege then null; end;
 begin
   perform public.admin_preview_licence_read_list('10000000-0000-0000-0000-000000000001','40000000-0000-0000-0000-000000000001');
   raise exception 'Non admin can preview';
 exception when insufficient_privilege then null; end;
end $$;

select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000002',false);
do $$
declare c uuid:='10000000-0000-0000-0000-000000000001';
        s uuid:='40000000-0000-0000-0000-000000000001';
        d jsonb;
begin
 if jsonb_array_length(public.my_licence_read_access())<>1 then raise exception 'Access missing'; end if;
 begin
   perform public.admin_search_licence_readers(c,'test');
   raise exception 'Reader can search accounts';
 exception when insufficient_privilege then null; end;
 d:=public.my_licence_read_list(c,s);
 if d<>current_setting('test.licence_preview_rows')::jsonb then raise exception 'Preview differs from reader view'; end if;
 begin
   perform public.admin_preview_licence_read_list(c,s);
   raise exception 'Reader can use admin-only preview';
 exception when insufficient_privilege then null; end;
 if jsonb_array_length(d)<>9 then raise exception 'Cohort invalid: %',d; end if;
 if not d @> '[{"lastName":"Dossier 1","paid":true,"documentStatus":"received","registered":true},
   {"lastName":"Dossier 2","paid":true,"documentStatus":"missing","type":"first_application"},
   {"lastName":"Dossier 3","paid":true,"documentStatus":"rejected"},
   {"lastName":"Dossier 4","paid":false,"documentStatus":"received"},
   {"lastName":"Dossier 5","paid":false},
   {"lastName":"Dossier 6","started":false},
   {"lastName":"Dossier 7","paid":false},
   {"lastName":"Dossier 9","started":false,"registered":false,"type":"renewal"},
   {"lastName":"Dossier 10","started":false,"registered":true}]' then
   raise exception 'Follow-up classification invalid: %',d;
 end if;
 if exists (select 1 from jsonb_array_elements(d) row
   cross join lateral jsonb_object_keys(row) field
   where field not in ('firstName','lastName','licenceNumber','type','documentStatus','paid','started','registered'))
 then raise exception 'Unexpected data'; end if;
 begin
   perform public.my_licence_read_list(c,'40000000-0000-0000-0000-000000000002');
   raise exception 'Season scope failure';
 exception when insufficient_privilege then null; end;
 begin
   perform public.my_licence_read_list('10000000-0000-0000-0000-000000000002','40000000-0000-0000-0000-000000000002');
   raise exception 'Club scope failure';
 exception when insufficient_privilege then null; end;
 begin
   perform public.admin_set_licence_reader(c,'20000000-0000-0000-0000-000000000003',true);
   raise exception 'Reader can grant';
 exception when insufficient_privilege then null; end;
 begin
   perform 1 from licence_read_private.grants;
   raise exception 'Direct table read';
 exception when insufficient_privilege then null; end;
 begin
   perform 1 from public.licence_requests;
   raise exception 'Direct dossier read';
 exception when insufficient_privilege then null; end;
end $$;

reset role;
insert into pilotoki_private.fixture_preview_leases values
 ('20000000-0000-0000-0000-000000000005','10000000-0000-0000-0000-000000000001');
set role authenticated;
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000005',false);
do $$
begin
 if public.admin_preview_licence_read_list('10000000-0000-0000-0000-000000000001','40000000-0000-0000-0000-000000000001')<>current_setting('test.licence_preview_rows')::jsonb then
   raise exception 'Platform lease preview differs';
 end if;
 if public.my_licence_read_access()<>'[]'::jsonb then raise exception 'Platform preview granted reader access'; end if;
 begin
   perform public.admin_preview_licence_read_list('10000000-0000-0000-0000-000000000002','40000000-0000-0000-0000-000000000002');
   raise exception 'Platform lease crossed club boundary';
 exception when insufficient_privilege then null; end;
end $$;
reset role;
delete from pilotoki_private.fixture_preview_leases;
set role authenticated;
do $$
begin
 begin
   perform public.admin_preview_licence_read_list('10000000-0000-0000-0000-000000000001','40000000-0000-0000-0000-000000000001');
   raise exception 'Expired platform lease accepted';
 exception when insufficient_privilege then null; end;
end $$;
reset role;
update pilotoki_private.club_module_profiles set modules='{"licences":false}' where club_id='10000000-0000-0000-0000-000000000001';
set role authenticated;
do $$
begin
 perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',false);
 begin
   perform public.admin_preview_licence_read_list('10000000-0000-0000-0000-000000000001','40000000-0000-0000-0000-000000000001');
   raise exception 'Disabled module preview accepted';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000002',false);
 if public.my_licence_read_access()<>'[]'::jsonb then raise exception 'Disabled module leaked'; end if;
 begin
   perform public.my_licence_read_list('10000000-0000-0000-0000-000000000001','40000000-0000-0000-0000-000000000001');
   raise exception 'Disabled module read accepted';
 exception when insufficient_privilege then null; end;
end $$;
reset role;
update pilotoki_private.club_module_profiles set modules='{"licences":true}' where club_id='10000000-0000-0000-0000-000000000001';
set role authenticated;
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',false);
select public.admin_set_licence_reader('10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000002',false);
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000002',false);
do $$
begin
 if public.my_licence_read_access()<>'[]'::jsonb then raise exception 'Revoked grant listed'; end if;
 begin
   perform public.my_licence_read_list('10000000-0000-0000-0000-000000000001','40000000-0000-0000-0000-000000000001');
   raise exception 'Revoked read accepted';
 exception when insufficient_privilege then null; end;
end $$;
reset role;
set role anon;
do $$
begin
 begin
   perform public.my_licence_read_access();
   raise exception 'Anonymous calls accepted';
 exception when insufficient_privilege then null; end;
 begin
   perform public.admin_preview_licence_read_list('10000000-0000-0000-0000-000000000001','40000000-0000-0000-0000-000000000001');
   raise exception 'Anonymous preview accepted';
 exception when insufficient_privilege then null; end;
end $$;
reset role;
