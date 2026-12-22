\set ON_ERROR_STOP on
-- Reduced metadata tables and the actual hosted policy expressions.
-- Tests RLS decisions, not the Storage HTTP API or public CDN.
create schema if not exists storage;
create function storage.foldername(name text) returns text[]
language sql immutable as $body$select (string_to_array(name,'/'))[1:greatest(0,array_length(string_to_array(name,'/'),1)-1)]$body$;
create table storage.objects(id uuid primary key default gen_random_uuid(),bucket_id text not null,name text not null,unique(bucket_id,name));
create table public.club_tv_media(id uuid primary key default gen_random_uuid(),club_id uuid not null references public.clubs(id),storage_path text not null);
alter table public.licence_requests add column profile_id uuid,add column status text not null default 'pending';
alter table storage.objects enable row level security;
alter table public.club_tv_media enable row level security;
alter table public.licence_requests enable row level security;
grant usage on schema storage to authenticated;
grant select,insert,update,delete on storage.objects,public.club_tv_media to authenticated;
grant select on public.licence_requests to authenticated;
create policy fixture_licence_read on public.licence_requests for select to authenticated using(profile_id=auth.uid() or public.has_club_permission(club_id,'members.manage'));
create policy club_tv_media_admin_read on public.club_tv_media for select to authenticated using(club_id=public.admin_current_club_id() and public.has_club_permission(club_id,'club.manage'));
create policy club_tv_media_admin_delete on public.club_tv_media for delete to authenticated using(club_id=public.admin_current_club_id() and public.has_club_permission(club_id,'club.manage'));
create policy club_tv_media_admin_insert on public.club_tv_media for insert to authenticated with check(club_id=public.admin_current_club_id() and public.has_club_permission(club_id,'club.manage') and storage_path like club_id::text||'/%');
create policy club_tv_media_storage_admin_read on storage.objects for select to authenticated using(case when bucket_id='club-tv-media' and (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then public.has_club_permission(((storage.foldername(name))[1])::uuid,'club.manage') else false end);
create policy club_tv_media_storage_admin_insert on storage.objects for insert to authenticated with check(case when bucket_id='club-tv-media' and (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then public.has_club_permission(((storage.foldername(name))[1])::uuid,'club.manage') else false end);
create policy club_tv_media_storage_admin_delete on storage.objects for delete to authenticated using(case when bucket_id='club-tv-media' and (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then public.has_club_permission(((storage.foldername(name))[1])::uuid,'club.manage') else false end);
create policy licence_documents_player_select on storage.objects for select to authenticated using(bucket_id='licence-documents' and (storage.foldername(name))[2]=auth.uid()::text);
create policy licence_documents_player_update on storage.objects for update to authenticated using(bucket_id='licence-documents' and (storage.foldername(name))[1]='requests' and (storage.foldername(name))[2]=auth.uid()::text and exists(select 1 from public.licence_requests r where r.id::text=(storage.foldername(objects.name))[3] and r.profile_id=auth.uid() and r.status not in ('approved','licensed','cancelled'))) with check(bucket_id='licence-documents' and (storage.foldername(name))[1]='requests' and (storage.foldername(name))[2]=auth.uid()::text);
create policy licence_documents_request_update_guard on storage.objects as restrictive for update to authenticated using(bucket_id<>'licence-documents' or (storage.foldername(name))[1] is distinct from 'requests' or name=format('requests/%s/%s/document',auth.uid(),(storage.foldername(name))[3])) with check(bucket_id<>'licence-documents' or (storage.foldername(name))[1] is distinct from 'requests' or name=format('requests/%s/%s/document',auth.uid(),(storage.foldername(name))[3]));
\ir ../../supabase/onboarding/15_business_shared_media_gate.draft.sql
\ir ../../supabase/onboarding/15_business_shared_media_gate.draft.sql
begin;
-- Earlier fixtures only populated a subset of production permissions.
insert into public.permissions values('club.manage'),('members.manage') on conflict do nothing;
insert into public.club_role_permissions(role_id,permission_key)
select r.id,p.key from public.club_roles r cross join public.permissions p
where r.key='administrator' and p.key in ('club.manage','members.manage') on conflict do nothing;
select set_config('fixture.media_club',(select id::text from public.clubs where slug='new-club'),true);
update pilotoki_private.club_module_profiles set modules=modules||'{"tv":false}' where club_id=current_setting('fixture.media_club')::uuid;
insert into public.club_tv_media(club_id,storage_path) values
 ('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001/poster/old.png'),
 (current_setting('fixture.media_club')::uuid,current_setting('fixture.media_club')||'/poster/new.png');
insert into storage.objects(bucket_id,name) select 'club-tv-media',storage_path from public.club_tv_media;
insert into storage.objects(bucket_id,name) values('club-tv-media','not-a-uuid/poster/bad.png');
insert into public.licence_requests(id,club_id,profile_id,status) values
 ('35000000-0000-0000-0000-000000000001',current_setting('fixture.media_club')::uuid,'00000000-0000-0000-0000-000000000012','pending'),
 ('35000000-0000-0000-0000-000000000002',current_setting('fixture.media_club')::uuid,'00000000-0000-0000-0000-000000000012','approved'),
 ('35000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000011','pending');
insert into storage.objects(bucket_id,name) values('licence-documents','requests/00000000-0000-0000-0000-000000000012/35000000-0000-0000-0000-000000000001/document');
set local role authenticated;
set local request.jwt.claim.role='authenticated';
set local request.jwt.claim.sub='00000000-0000-0000-0000-000000000012';
do $test$
begin
 if exists(select 1 from public.club_tv_media) or exists(select 1 from storage.objects where bucket_id='club-tv-media') then raise exception 'Disabled TV list exposed'; end if;
 begin
   insert into storage.objects(bucket_id,name) values('club-tv-media',current_setting('fixture.media_club')||'/poster/blocked.png');
   raise exception 'Disabled TV upload accepted';
 exception when insufficient_privilege then null; end;
 begin
   insert into public.club_tv_media(club_id,storage_path) values(current_setting('fixture.media_club')::uuid,current_setting('fixture.media_club')||'/poster/blocked.png');
   raise exception 'Disabled TV metadata accepted';
 exception when insufficient_privilege then null; end;
 update storage.objects set name=name where bucket_id='licence-documents';
 if not found then raise exception 'Existing editable document replacement refused'; end if;
 begin
   update storage.objects set name='requests/00000000-0000-0000-0000-000000000012/35000000-0000-0000-0000-000000000002/document' where bucket_id='licence-documents';
   raise exception 'Move onto approved request allowed';
 exception when insufficient_privilege then null; end;
 begin
   update storage.objects set name='requests/00000000-0000-0000-0000-000000000012/35000000-0000-0000-0000-000000000003/document' where bucket_id='licence-documents';
   raise exception 'Move onto foreign request allowed';
 exception when insufficient_privilege then null; end;
end
$test$;
reset role;
update pilotoki_private.club_module_profiles set modules=modules||'{"tv":true}' where club_id=current_setting('fixture.media_club')::uuid;
set local role authenticated;
do $test$
begin
 if (select count(*) from public.club_tv_media)<>1 or (select count(*) from storage.objects where bucket_id='club-tv-media')<>1 then raise exception 'TV reactivation or isolation failed'; end if;
 begin
   insert into storage.objects(bucket_id,name) values('club-tv-media','00000000-0000-0000-0000-000000000001/poster/foreign.png');
   raise exception 'Foreign TV upload accepted';
 exception when insufficient_privilege then null; end;
 insert into storage.objects(bucket_id,name) values('club-tv-media',current_setting('fixture.media_club')||'/poster/local.png');
 delete from storage.objects where name=current_setting('fixture.media_club')||'/poster/local.png';
 if not found then raise exception 'Local deletion refused'; end if;
end
$test$;
set local request.jwt.claim.sub='00000000-0000-0000-0000-000000000011';
do $test$
begin
 if (select count(*) from public.club_tv_media)<>1 or (select count(*) from storage.objects where bucket_id='club-tv-media')<>1 then raise exception 'Legacy TV isolation failed'; end if;
 if exists(select 1 from storage.objects where bucket_id='licence-documents') then raise exception 'Foreign private document exposed'; end if;
end
$test$;
reset role;
rollback;
