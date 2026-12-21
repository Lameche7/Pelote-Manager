-- Scoped image handling for the super-admin. No generic media privileges.
create or replace function pilotoki_private.can_insert_platform_branding_object(object_name text)
returns boolean language sql stable security definer set search_path = ''
as $$
  select case when auth.uid() is not null
    and object_name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/dotation/platform-branding-(logo|hero)-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](png|jpg|webp)$'
    then pilotoki_private.has_active_platform_lease(auth.uid(), split_part(object_name, '/', 1)::uuid)
    else false end;
$$;
revoke all on function pilotoki_private.can_insert_platform_branding_object(text) from public, anon, authenticated;
grant execute on function pilotoki_private.can_insert_platform_branding_object(text) to authenticated;

drop policy if exists platform_branding_object_insert on storage.objects;
create policy platform_branding_object_insert on storage.objects
  for insert to authenticated
  with check (bucket_id = 'club-media' and owner_id = auth.uid()::text
    and pilotoki_private.can_insert_platform_branding_object(name));

-- Only the image pointer may be changed. Verify the lease again after the upload,
-- and accept only an existing, owned image object in the selected club's namespace.
-- Removing a pointer intentionally does not delete the underlying media.
create or replace function public.platform_admin_set_club_branding_image(
  target_club_id uuid, image_kind text, object_path text, image_url text
)
returns jsonb language plpgsql volatile security definer set search_path = ''
as $$
declare
  result jsonb;
begin
  if auth.uid() is null or target_club_id is null
    or not pilotoki_private.has_active_platform_lease(auth.uid(), target_club_id) then
    raise exception 'Club branding update denied' using errcode = '42501';
  end if;
  if image_kind is null or image_kind not in ('logo', 'hero') then
    raise exception 'Invalid image kind' using errcode = '22023';
  end if;
  if object_path is null then
    if image_url is not null then
      raise exception 'Invalid image URL' using errcode = '22023';
    end if;
  elsif not coalesce(pilotoki_private.can_insert_platform_branding_object(object_path), false)
    or split_part(object_path, '/', 1) <> target_club_id::text
    or split_part(object_path, '/', 3) not like 'platform-branding-' || image_kind || '-%'
    or image_url is null
    or image_url !~ '^https://[a-z0-9-]+[.]supabase[.]co/storage/v1/object/public/club-media/'
    or regexp_replace(image_url, '^https://[a-z0-9-]+[.]supabase[.]co/storage/v1/object/public/club-media/', '') is distinct from object_path
    or not exists (
      select 1 from storage.objects o
      where o.bucket_id = 'club-media' and o.name = object_path
        and o.owner_id = auth.uid()::text
        and o.metadata->>'mimetype' in ('image/png','image/jpeg','image/webp')
        and case when o.metadata->>'size' ~ '^[0-9]+$'
          then (o.metadata->>'size')::numeric between 1 and 2097152 else false end
    ) then
    raise exception 'Invalid or unowned club branding object' using errcode = '22023';
  end if;
  update public.clubs c
  set logo_url = case when image_kind = 'logo' then image_url else c.logo_url end,
      hero_image_url = case when image_kind = 'hero' then image_url else c.hero_image_url end,
      updated_at = now()
  where c.id = target_club_id
  returning jsonb_build_object('id', c.id, 'logo_url', c.logo_url, 'hero_image_url', c.hero_image_url) into result;
  if result is null then
    raise exception 'Club unavailable' using errcode = 'P0002';
  end if;
  return result;
end;
$$;
revoke all on function public.platform_admin_set_club_branding_image(uuid,text,text,text) from public, anon, authenticated;
grant execute on function public.platform_admin_set_club_branding_image(uuid,text,text,text) to authenticated;
