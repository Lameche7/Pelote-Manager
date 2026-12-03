-- Allow payment before document submission; preserve document checks at review.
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

  -- Payment and document submission are independent.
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
    and request.status not in ('approved','licensed','cancelled');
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
    and request.status not in ('approved', 'licensed', 'cancelled')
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
      when request_row.status = 'document_rejected' then 'document_rejected'::public.licence_request_status
      when final_status = 'paid' and request_row.document_path is not null
        and request_row.document_uploaded_at is not null
        and exists (select 1 from storage.objects o where o.bucket_id='licence-documents'
          and o.name=request_row.document_path and o.metadata->>'mimetype'=request_row.document_mime_type)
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

CREATE OR REPLACE FUNCTION public.apply_helloasso_payment_event(event_key text, event_type text, event_payload jsonb, target_payment_id uuid, checkout_intent_id text, order_id text, provider_payment_id text, paid_amount_cents integer, provider_state text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare payment_row public.payments; normalized_status public.payment_status; request_row public.licence_requests%rowtype; begin
 insert into public.payment_events(payment_id,provider_event_key,event_type,payload) values(target_payment_id,event_key,event_type,event_payload) on conflict(provider,provider_event_key) do nothing;
 if not found then return false; end if;
 select p.* into payment_row from public.payments p where p.id=target_payment_id for update;
 if payment_row.id is null then raise exception 'Paiement introuvable' using errcode='P0002'; end if;
 normalized_status:=case lower(provider_state) when 'authorized' then 'paid'::public.payment_status when 'paid' then 'paid'::public.payment_status when 'refunded' then 'refunded'::public.payment_status when 'refused' then 'failed'::public.payment_status when 'failed' then 'failed'::public.payment_status when 'cancelled' then 'cancelled'::public.payment_status else payment_row.status end;
 if normalized_status='paid' and paid_amount_cents<>payment_row.amount_cents then normalized_status:='failed'; end if;
 update public.payments p set status=normalized_status,provider_checkout_intent_id=coalesce(checkout_intent_id,p.provider_checkout_intent_id),provider_order_id=coalesce(order_id,p.provider_order_id),provider_payment_id=coalesce(apply_helloasso_payment_event.provider_payment_id,p.provider_payment_id),paid_at=case when normalized_status='paid' then coalesce(p.paid_at,now()) else p.paid_at end,refunded_at=case when normalized_status='refunded' then coalesce(p.refunded_at,now()) else p.refunded_at end,failure_reason=case when normalized_status='failed' and paid_amount_cents<>p.amount_cents then 'Montant HelloAsso différent du montant attendu' else p.failure_reason end,updated_at=now() where p.id=target_payment_id returning p.* into payment_row;
 if payment_row.licence_request_id is not null then
   select * into request_row from public.licence_requests where id=payment_row.licence_request_id for update;
   if request_row.id is not null and request_row.status not in ('approved','licensed','cancelled') then
     update public.licence_requests set status=case when request_row.status='document_rejected' then 'document_rejected'::public.licence_request_status when normalized_status='paid' and request_row.document_path is not null and request_row.document_uploaded_at is not null and exists(select 1 from storage.objects o where o.bucket_id='licence-documents' and o.name=request_row.document_path and o.metadata->>'mimetype'=request_row.document_mime_type) then 'ready_for_review'::public.licence_request_status when normalized_status='paid' then 'pending_documents'::public.licence_request_status when request_row.document_path is not null then 'pending_payment'::public.licence_request_status else 'pending_documents'::public.licence_request_status end,updated_at=now() where id=request_row.id;
   end if;
 else
   if normalized_status='paid' then update public.club_communications c set status='archived',archived_at=coalesce(c.archived_at,now()),updated_at=now() where c.id=(select e.communication_id from public.reservation_payment_notification_events e where e.payment_id=payment_row.id) and c.status='published'; end if;
   perform public.reconcile_reservation_payment_state(payment_row.reservation_id);
   insert into public.reservation_audit_log(reservation_id,action,new_data) values(payment_row.reservation_id,'payment_status_changed:'||normalized_status::text,jsonb_build_object('payment_id',payment_row.id,'payer_profile_id',payment_row.payer_profile_id,'event_type',event_type));
 end if;
 update public.payment_events set processed_at=now() where provider='helloasso' and provider_event_key=event_key;
 return true;
end; $function$;
