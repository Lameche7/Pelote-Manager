-- Scope TV media authorization to its own bucket and explicit club folder.
-- CASE prevents evaluation for unrelated buckets or malformed folder names.
alter policy club_tv_media_storage_admin_read on storage.objects
using (
  case when bucket_id = 'club-tv-media'
    and (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  then public.has_club_permission(((storage.foldername(name))[1])::uuid, 'club.manage')
  else false end
);

alter policy club_tv_media_storage_admin_insert on storage.objects
with check (
  case when bucket_id = 'club-tv-media'
    and (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  then public.has_club_permission(((storage.foldername(name))[1])::uuid, 'club.manage')
  else false end
);

alter policy club_tv_media_storage_admin_delete on storage.objects
using (
  case when bucket_id = 'club-tv-media'
    and (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  then public.has_club_permission(((storage.foldername(name))[1])::uuid, 'club.manage')
  else false end
);
