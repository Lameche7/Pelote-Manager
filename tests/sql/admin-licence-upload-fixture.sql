-- Synthetic database only; never execute on production.
create role authenticated nologin;
create role anon nologin;
create schema auth;
create schema storage;
create function auth.uid() returns uuid language sql stable as $$
 select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
create function storage.foldername(name text) returns text[] language sql immutable as $$
 select (string_to_array(name,'/'))[1:cardinality(string_to_array(name,'/'))-1]
$$;
create type public.licence_request_status as enum ('pending_documents','pending_payment','ready_for_review','document_rejected','approved','licensed','cancelled');
create table public.licence_requests (
 id uuid primary key, profile_id uuid not null, club_id uuid not null,
 status public.licence_request_status not null, document_path text,
 document_original_name text, document_mime_type text, document_uploaded_at timestamptz,
 rejection_reason text, reviewed_at timestamptz, reviewed_by uuid, updated_at timestamptz
);
create table public.payments (licence_request_id uuid, status text);
create table public.fixture_permissions (profile_id uuid, club_id uuid);
create function public.has_club_permission(target_club_id uuid,target_permission text)
returns boolean language sql stable security definer set search_path='' as $$
 select target_permission='members.manage' and exists (
 select 1 from public.fixture_permissions p where p.club_id=target_club_id and p.profile_id=auth.uid())
$$;
create table storage.objects (bucket_id text, name text, owner_id text, metadata jsonb, primary key(bucket_id,name));
alter table storage.objects enable row level security;
alter table public.licence_requests enable row level security;
grant usage on schema auth,storage to authenticated,anon;
grant select on public.licence_requests to authenticated;
grant select,insert,update,delete on storage.objects to authenticated;
create policy fixture_request_read on public.licence_requests for select to authenticated
using (profile_id=auth.uid() or public.has_club_permission(club_id,'members.manage'));
create policy licence_documents_player_insert on storage.objects for insert to authenticated
with check (bucket_id='licence-documents' and (storage.foldername(name))[2]=auth.uid()::text);
create policy fixture_player_read on storage.objects for select to authenticated
using ((storage.foldername(name))[2]=auth.uid()::text);
create policy fixture_player_update on storage.objects for update to authenticated
using ((storage.foldername(name))[2]=auth.uid()::text)
with check ((storage.foldername(name))[2]=auth.uid()::text);
create policy fixture_player_delete on storage.objects for delete to authenticated
using ((storage.foldername(name))[2]=auth.uid()::text);
insert into public.fixture_permissions values ('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000010');
insert into public.licence_requests(id,profile_id,club_id,status,document_path) values
('00000000-0000-0000-0000-000000000100','00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000010','pending_payment','old-document'),
('00000000-0000-0000-0000-000000000200','00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000020','pending_documents',null),
('00000000-0000-0000-0000-000000000300','00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000010','approved','approved-document');
insert into public.payments values ('00000000-0000-0000-0000-000000000100','paid');
