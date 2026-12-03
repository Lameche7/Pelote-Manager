-- Licence documents: require the actual stored document before a new payment.
-- Keep existing paid requests, reservation checkout, ownership and club permissions intact.
-- Existing provider payment links are not revoked by this migration.

create or replace function public.attach_my_licence_document(
  target_request_id uuid,
  target_path text,
  original_name text,
  mime_type text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor_id uuid := auth.uid();
  request_row public.licence_requests%rowtype;
  has_paid boolean;
begin
  if actor_id is null then raise exception 'Connexion requise' using errcode='42501'; end if;
  select * into request_row from public.licence_requests
  where id = target_request_id and profile_id = actor_id for update;
  if request_row.id is null then raise exception 'Demande introuvable' using errcode='P0002'; end if;
  if request_row.status in ('approved','licensed','cancelled') then raise exception 'Cette demande ne peut plus être modifiée' using errcode='P0001'; end if;
  if target_path is distinct from format('requests/%s/%s/document', actor_id, target_request_id) then raise exception 'Chemin de document invalide' using errcode='22023'; end if;
  if mime_type is null or mime_type not in ('application/pdf','image/jpeg','image/png','image/webp') or nullif(btrim(original_name),'') is null then raise exception 'Format de document non pris en charge' using errcode='22023'; end if;
  -- Confirm the uploaded object before attaching it to this player's request.
  if not exists (
    select 1 from storage.objects o
    where o.bucket_id='licence-documents' and o.name=target_path
      and o.owner_id=actor_id::text and o.metadata->>'mimetype'=mime_type
  ) then
    raise exception 'Le document n’a pas été reçu. Réessayez le dépôt.' using errcode='22023';
  end if;
  select exists(select 1 from public.payments payment where payment.licence_request_id=target_request_id and payment.status='paid') into has_paid;
  update public.licence_requests set
    document_path = target_path,
    document_original_name = nullif(btrim(original_name),''),
    document_mime_type = mime_type,
    document_uploaded_at = now(),
    rejection_reason = null,
    status = case when has_paid then 'ready_for_review'::public.licence_request_status else 'pending_payment'::public.licence_request_status end,
    updated_at = now()
  where id = target_request_id;
end;
$$;

create or replace function public.prepare_my_licence_payment(target_request_id uuid)
returns table(
  payment_id uuid,
  status public.payment_status,
  amount_cents integer,
  currency text,
  redirect_url text,
  expires_at timestamptz
)
language plpgsql
security definer
set search_path=''
as $$
declare
  actor_id uuid:=auth.uid();
  request_row public.licence_requests%rowtype;
  payment_row public.payments%rowtype;
begin
  if actor_id is null then raise exception 'Connexion requise' using errcode='42501'; end if;
  select * into request_row from public.licence_requests
  where id=target_request_id and profile_id=actor_id for update;
  if request_row.id is null then raise exception 'Demande introuvable' using errcode='P0002'; end if;
  if request_row.status in ('approved','licensed','cancelled') then raise exception 'Le paiement n’est plus disponible pour cette demande' using errcode='P0001'; end if;

  select * into payment_row from public.payments payment
  where payment.licence_request_id=target_request_id and payment.status='paid'
  order by payment.created_at desc limit 1;
  if payment_row.id is not null then
    return query select payment_row.id,payment_row.status,payment_row.amount_cents,payment_row.currency,payment_row.redirect_url,payment_row.expires_at;
    return;
  end if;

  -- Existing paid requests remain paid even when a document is still missing.
  if request_row.document_path is null
    or request_row.document_uploaded_at is null
    or request_row.status = 'document_rejected'
    or not exists (
      select 1 from storage.objects o
      where o.bucket_id='licence-documents' and o.name=request_row.document_path
        and o.metadata->>'mimetype'=request_row.document_mime_type
    )
  then
    raise exception 'Transmettez votre document avant de régler la licence.' using errcode='P0001';
  end if;

  update public.payments payment set status='expired',updated_at=now()
  where payment.licence_request_id=target_request_id
    and payment.status in ('pending','authorized')
    and payment.expires_at<=now();

  select * into payment_row from public.payments payment
  where payment.licence_request_id=target_request_id
    and payment.status in ('pending','authorized')
    and payment.expires_at>now()
  order by payment.created_at desc limit 1;

  if payment_row.id is null then
    insert into public.payments(
      reservation_id, licence_request_id, payment_context, payer_profile_id,
      amount_cents, currency, expires_at, metadata
    ) values (
      null, target_request_id, 'licence', actor_id,
      request_row.amount_cents, 'EUR', now()+interval '45 minutes',
      jsonb_build_object(
        'licence_request_id',target_request_id,
        'payment_context','licence',
        'request_type',request_row.request_type,
        'club_season_id',request_row.club_season_id
      )
    ) returning * into payment_row;
  end if;

  return query select payment_row.id,payment_row.status,payment_row.amount_cents,payment_row.currency,payment_row.redirect_url,payment_row.expires_at;
end;
$$;

create or replace function public.get_payment_for_checkout(target_payment_id uuid)
returns table(
  payment_id uuid,
  reservation_id uuid,
  licence_request_id uuid,
  amount_cents integer,
  currency text,
  item_name text,
  payer_name text,
  payer_email text,
  starts_at timestamptz,
  resource_name text,
  expires_at timestamptz,
  payment_plan text,
  payment_context text
)
language plpgsql
stable
security definer
set search_path=''
as $$
begin
  return query
  select
    payment.id,
    reservation.id,
    payment.licence_request_id,
    payment.amount_cents,
    payment.currency,
    'Réservation ' || resource.name,
    coalesce(
      nullif(btrim(payer_profile.display_name),''),
      reservation.guest_name,
      'Utilisateur'
    ),
    coalesce(payer_profile.email,reservation.guest_email,''),
    reservation.starts_at,
    resource.name,
    payment.expires_at,
    reservation.payment_plan,
    'reservation'::text
  from public.payments payment
  join public.reservations reservation on reservation.id=payment.reservation_id
  join public.reservable_resources resource on resource.id=reservation.resource_id
  left join public.profiles payer_profile
    on payer_profile.id=coalesce(payment.payer_profile_id,reservation.user_id)
  where payment.id=target_payment_id
    and payment.payment_context='reservation'
    and payment.status='pending'
    and payment.expires_at>now()
    and reservation.status='pending'
    and (
      payment.payer_profile_id=auth.uid()
      or (
        payment.payer_profile_id is null
        and (reservation.user_id=auth.uid() or reservation.user_id is null)
      )
    )

  union all

  select
    payment.id,
    null::uuid,
    request.id,
    payment.amount_cents,
    payment.currency,
    concat(
      case when request.request_type='renewal'
        then 'Renouvellement licence '
        else 'Première licence '
      end,
      season.name
    ),
    coalesce(
      nullif(btrim(profile.display_name),''),
      nullif(btrim(concat_ws(' ',request.first_name,request.last_name)),''),
      'Utilisateur'
    ),
    profile.email,
    null::timestamptz,
    club.name,
    payment.expires_at,
    'licence'::text,
    'licence'::text
  from public.payments payment
  join public.licence_requests request on request.id=payment.licence_request_id
  join public.club_seasons season on season.id=request.club_season_id
  join public.clubs club on club.id=request.club_id
  join public.profiles profile on profile.id=request.profile_id
  where payment.id=target_payment_id
    and payment.payment_context='licence'
    and payment.status='pending'
    and payment.expires_at>now()
    and request.profile_id=auth.uid()
    and request.status not in ('approved','licensed','cancelled','document_rejected')
    and request.document_path is not null
    and request.document_uploaded_at is not null
    and exists (
      select 1 from storage.objects o
      where o.bucket_id='licence-documents' and o.name=request.document_path
        and o.metadata->>'mimetype'=request.document_mime_type
    );
end;
$$;

create or replace function public.simulate_licence_payment(
  target_payment_id uuid,
  simulated_outcome text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor_id uuid := auth.uid();
  payment_row public.payments%rowtype;
  request_row public.licence_requests%rowtype;
  final_status public.payment_status;
begin
  if actor_id is null then
    raise exception 'Connexion requise' using errcode = '42501';
  end if;

  if simulated_outcome not in ('paid', 'failed', 'cancelled') then
    raise exception 'Résultat de simulation invalide' using errcode = '22023';
  end if;

  select payment.*
  into payment_row
  from public.payments payment
  join public.licence_requests request
    on request.id = payment.licence_request_id
  join public.licence_campaigns campaign
    on campaign.id = request.campaign_id
  where payment.id = target_payment_id
    and payment.payment_context = 'licence'
    and payment.status = 'pending'
    and payment.provider_checkout_intent_id is null
    and request.profile_id = actor_id
    and request.status not in ('approved', 'licensed', 'cancelled', 'document_rejected')
    and request.document_path is not null
    and request.document_uploaded_at is not null
    and exists (
      select 1 from storage.objects o
      where o.bucket_id='licence-documents' and o.name=request.document_path
        and o.metadata->>'mimetype'=request.document_mime_type
    )
    and campaign.payment_mode = 'test'
  for update of payment;

  if payment_row.id is null then
    raise exception 'Paiement simulable introuvable ou mode test désactivé'
      using errcode = 'P0002';
  end if;

  final_status := simulated_outcome::public.payment_status;

  update public.payments
  set status = final_status,
      paid_at = case
        when final_status = 'paid' then now()
        else paid_at
      end,
      failure_reason = case
        when final_status = 'failed' then 'Paiement refusé en mode test'
        when final_status = 'cancelled' then 'Paiement annulé en mode test'
        else null
      end,
      metadata = metadata || jsonb_build_object(
        'simulated', true,
        'outcome', simulated_outcome
      ),
      updated_at = now()
  where id = payment_row.id
  returning * into payment_row;

  select request.*
  into request_row
  from public.licence_requests request
  where request.id = payment_row.licence_request_id
  for update;

  update public.licence_requests
  set status = case
      when final_status = 'paid' and request_row.document_path is not null
        then 'ready_for_review'::public.licence_request_status
      when final_status = 'paid'
        then 'pending_documents'::public.licence_request_status
      when request_row.document_path is not null
        then 'pending_payment'::public.licence_request_status
      else 'pending_documents'::public.licence_request_status
    end,
    updated_at = now()
  where id = request_row.id;

  return simulated_outcome;
end;
$$;
