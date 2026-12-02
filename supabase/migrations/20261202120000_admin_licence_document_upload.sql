-- Admin uploads use a fresh object, leaving the current document intact until attachment.
create policy licence_documents_admin_request_insert
on storage.objects for insert to authenticated
with check (
  bucket_id = 'licence-documents'
  and exists (
    select 1 from public.licence_requests r
    where name ~ ('^requests/' || r.profile_id::text || '/' || r.id::text || '/admin-[0-9a-f-]{36}$')
      and r.club_id = public.admin_current_club_id()
      and public.has_club_permission(r.club_id, 'members.manage')
      and r.status not in ('approved','licensed','cancelled')
  )
);

create or replace function public.admin_attach_licence_document(
  target_request_id uuid, target_path text, original_name text, mime_type text
) returns void
language plpgsql security definer set search_path = ''
as $$
declare
  request_row public.licence_requests%rowtype;
  has_paid boolean;
begin
  if auth.uid() is null then
    raise exception 'Connexion requise' using errcode = '42501';
  end if;
  select * into request_row from public.licence_requests
    where id = target_request_id for update;
  if request_row.id is null
    or request_row.club_id is distinct from public.admin_current_club_id()
    or not coalesce(public.has_club_permission(request_row.club_id, 'members.manage'), false)
  then
    raise exception 'Forbidden' using errcode = '42501';
  end if;
  if request_row.status in ('approved','licensed','cancelled') then
    raise exception 'Cette demande ne peut plus être modifiée' using errcode = 'P0001';
  end if;
  if target_path is null or target_path !~ (
    '^requests/' || request_row.profile_id::text || '/' || request_row.id::text || '/admin-[0-9a-f-]{36}$'
  ) or mime_type is null or mime_type not in ('application/pdf','image/jpeg','image/png','image/webp')
    or nullif(btrim(original_name),'') is null then
    raise exception 'Document invalide' using errcode = '22023';
  end if;
  if not exists (
    select 1 from storage.objects o
    where o.bucket_id = 'licence-documents' and o.name = target_path
      and o.owner_id = auth.uid()::text
      and o.metadata->>'mimetype' = mime_type
  ) then
    raise exception 'Document introuvable' using errcode = '22023';
  end if;
  select exists (
    select 1 from public.payments p where p.licence_request_id = request_row.id and p.status = 'paid'
  ) into has_paid;
  update public.licence_requests
  set document_path = target_path,
      document_original_name = btrim(original_name),
      document_mime_type = mime_type,
      document_uploaded_at = now(),
      rejection_reason = null,
      reviewed_at = null,
      reviewed_by = null,
      status = case when has_paid then 'ready_for_review'::public.licence_request_status
                    else 'pending_payment'::public.licence_request_status end,
      updated_at = now()
  where id = request_row.id;
end;
$$;
revoke all on function public.admin_attach_licence_document(uuid,text,text,text) from public, anon, authenticated;
grant execute on function public.admin_attach_licence_document(uuid,text,text,text) to authenticated;
