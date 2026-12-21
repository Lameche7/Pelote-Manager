-- BUSINESS only; install after 03/09/14.
-- Public promotional assets remain public intentionally. Do not change
-- bucket visibility or existing URLs. Restrict management and listing.
begin;
create or replace function public.can_manage_club_tv_media(target_club_id uuid)
returns boolean language sql stable security definer set search_path=''
as $gate$
  select auth.uid() is not null
    and public.has_club_permission(target_club_id,'club.manage')
    and pilotoki_private.shared_club_module_enabled(target_club_id,'tv');
$gate$;
revoke all on function public.can_manage_club_tv_media(uuid) from public,anon,authenticated;
grant execute on function public.can_manage_club_tv_media(uuid) to authenticated;

-- Preserve the existing active-club check and path ownership.
alter policy club_tv_media_admin_read on public.club_tv_media
 using (club_id=public.admin_current_club_id() and public.can_manage_club_tv_media(club_id));
alter policy club_tv_media_admin_delete on public.club_tv_media
 using (club_id=public.admin_current_club_id() and public.can_manage_club_tv_media(club_id));
alter policy club_tv_media_admin_insert on public.club_tv_media
 with check (club_id=public.admin_current_club_id() and public.can_manage_club_tv_media(club_id)
   and storage_path like club_id::text||'/%');

-- Safe UUID parsing before invoking the permission predicate. No SELECT
-- policy can revoke a publicly served object URL; this is management only.
alter policy club_tv_media_storage_admin_read on storage.objects
 using (case when bucket_id='club-tv-media'
   and (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   then public.can_manage_club_tv_media(((storage.foldername(name))[1])::uuid) else false end);
alter policy club_tv_media_storage_admin_insert on storage.objects
 with check (case when bucket_id='club-tv-media'
   and (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   then public.can_manage_club_tv_media(((storage.foldername(name))[1])::uuid) else false end);
alter policy club_tv_media_storage_admin_delete on storage.objects
 using (case when bucket_id='club-tv-media'
   and (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   then public.can_manage_club_tv_media(((storage.foldername(name))[1])::uuid) else false end);

-- Licence documents: preserve the owner's existing editable-request
-- condition on BOTH the old and new object during a replacement/move.
-- Do not block completion of existing requests after module deactivation.
alter policy licence_documents_player_update on storage.objects
 with check (
   bucket_id='licence-documents'
   and name=format('requests/%s/%s/document',auth.uid(),(storage.foldername(name))[3])
   and exists(select 1 from public.licence_requests r
     where r.id::text=(storage.foldername(objects.name))[3]
       and r.profile_id=auth.uid()
       and r.status not in ('approved','licensed','cancelled'))
 );
commit;
