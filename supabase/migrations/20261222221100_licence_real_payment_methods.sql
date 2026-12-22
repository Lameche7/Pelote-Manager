-- Real licence payment providers. Historical test campaigns and simulated payment
-- records remain readable, but test is no longer a usable payment mode.
begin;
alter table public.licence_campaigns drop constraint if exists licence_campaigns_payment_mode_check;
alter table public.licence_campaigns add constraint licence_campaigns_payment_mode_check
check (payment_mode in ('test','helloasso','stripe'));
alter table public.licence_campaigns alter column payment_mode drop default;

create or replace function pilotoki_private.licence_payment_methods_for_club(target_club_id uuid)
returns jsonb language sql stable set search_path = '' as $$
 select to_jsonb(array_remove(array[
   case when pilotoki_private.legacy_helloasso_club_allowed(target_club_id)
          and coalesce((select helloasso_enabled from public.club_payment_policies where club_id=target_club_id),false)
        then 'helloasso'::text end,
   case when pilotoki_private.shared_club_module_enabled(target_club_id,'licences')
          and pilotoki_private.shared_club_module_enabled(target_club_id,'payments')
          and exists(select 1 from public.club_stripe_connections c
             where c.club_id=target_club_id and c.livemode and c.charges_enabled and c.verified_at is not null)
        then 'stripe'::text end
 ],null))
$$;
revoke all on function pilotoki_private.licence_payment_methods_for_club(uuid) from public,anon,authenticated,service_role;


CREATE OR REPLACE FUNCTION pilotoki_private.licence_settings_for_club(club_id_value uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
begin


  return jsonb_build_object(
    'clubId', club_id_value,
    'paymentMethods', pilotoki_private.licence_payment_methods_for_club(club_id_value),
    'seasons', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', season.id,
        'name', season.name,
        'startsOn', season.starts_on,
        'endsOn', season.ends_on,
        'isActive', season.is_active
      ) order by season.starts_on desc)
      from public.club_seasons season
      where season.club_id = club_id_value
    ), '[]'::jsonb),
    'campaigns', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', campaign.id,
        'seasonId', campaign.club_season_id,
        'isOpen', campaign.is_open,
        'opensAt', campaign.opens_at,
        'closesAt', campaign.closes_at,
        'renewalPriceCents', campaign.renewal_price_cents,
        'firstApplicationPriceCents', campaign.first_application_price_cents,
        'applicationFormPath', campaign.application_form_path,
        'instructions', campaign.instructions,
        'paymentMode', campaign.payment_mode,
        'updatedAt', campaign.updated_at
      ) order by season.starts_on desc)
      from public.licence_campaigns campaign
      join public.club_seasons season on season.id = campaign.club_season_id and season.club_id=campaign.club_id
      where campaign.club_id = club_id_value
    ), '[]'::jsonb)
  );
end;
$function$;
revoke all on function pilotoki_private.licence_settings_for_club(uuid) from public,anon,authenticated,service_role;



CREATE OR REPLACE FUNCTION pilotoki_private.save_licence_campaign_for_club(club_id_value uuid, target_season_id uuid, target_is_open boolean, target_renewal_price_cents integer, target_first_application_price_cents integer, target_opens_at timestamp with time zone, target_closes_at timestamp with time zone, target_application_form_path text, target_instructions text, target_payment_mode text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  season_row public.club_seasons%rowtype;
  saved_id uuid;
  previous_campaign public.licence_campaigns%rowtype;
begin


  select *
  into season_row
  from public.club_seasons
  where id = target_season_id
    and club_id = club_id_value;

  if season_row.id is null then
    raise exception 'Saison introuvable' using errcode = 'P0002';
  end if;

  if target_renewal_price_cents < 0
    or target_first_application_price_cents < 0 then
    raise exception 'Les tarifs ne peuvent pas être négatifs'
      using errcode = '22023';
  end if;

  if target_payment_mode is null or target_payment_mode not in ('helloasso', 'stripe') then
    raise exception 'Mode de paiement invalide' using errcode = '22023';
  end if;

  if target_is_open and (
    target_renewal_price_cents <= 0
    or target_first_application_price_cents <= 0
    or nullif(btrim(target_application_form_path), '') is null
  ) then
    raise exception 'Renseignez les deux tarifs et le formulaire avant d’ouvrir la campagne'
      using errcode = '22023';
  end if;

  if target_opens_at is not null
    and target_closes_at is not null
    and target_closes_at <= target_opens_at then
    raise exception 'La date de clôture doit être postérieure à l’ouverture'
      using errcode = '22023';
  end if;

  -- Serialize switches against payment creation. A campaign that has begun
  -- collecting funds cannot be moved to another provider.
  select * into previous_campaign from public.licence_campaigns
    where club_id=club_id_value and club_season_id=target_season_id for update;
  if previous_campaign.id is not null and previous_campaign.payment_mode is distinct from target_payment_mode
    and exists(select 1 from public.payments p join public.licence_requests r on r.id=p.licence_request_id
               where r.campaign_id=previous_campaign.id) then
    raise exception 'Le prestataire ne peut plus être modifié après le lancement d’un paiement.' using errcode='22023';
  end if;
  if (target_is_open or previous_campaign.payment_mode is distinct from target_payment_mode)
    and not (pilotoki_private.licence_payment_methods_for_club(club_id_value) ? target_payment_mode) then
    raise exception 'Ce moyen de paiement n’est pas configuré pour ce club.' using errcode='42501';
  end if;
  if target_is_open then
    update public.licence_campaigns
    set is_open = false,
        updated_at = now(),
        updated_by = auth.uid()
    where club_id = club_id_value
      and club_season_id <> target_season_id
      and is_open;
  end if;

  insert into public.licence_campaigns(
    club_id,
    club_season_id,
    is_open,
    opens_at,
    closes_at,
    renewal_price_cents,
    first_application_price_cents,
    application_form_path,
    instructions,
    payment_mode,
    created_by,
    updated_by
  ) values (
    club_id_value,
    target_season_id,
    target_is_open,
    target_opens_at,
    target_closes_at,
    target_renewal_price_cents,
    target_first_application_price_cents,
    nullif(btrim(target_application_form_path), ''),
    nullif(btrim(target_instructions), ''),
    target_payment_mode,
    auth.uid(),
    auth.uid()
  )
  on conflict(club_id, club_season_id) do update set
    is_open = excluded.is_open,
    opens_at = excluded.opens_at,
    closes_at = excluded.closes_at,
    renewal_price_cents = excluded.renewal_price_cents,
    first_application_price_cents = excluded.first_application_price_cents,
    application_form_path = excluded.application_form_path,
    instructions = excluded.instructions,
    payment_mode = excluded.payment_mode,
    updated_at = now(),
    updated_by = auth.uid()
  returning id into saved_id;

  return saved_id;
end;
$function$

;

revoke all on function public.admin_save_licence_campaign(uuid,boolean,integer,integer,timestamptz,timestamptz,text,text) from public,anon,authenticated;


CREATE OR REPLACE FUNCTION public.prepare_my_licence_payment(target_request_id uuid)
 RETURNS TABLE(payment_id uuid, status payment_status, amount_cents integer, currency text, redirect_url text, expires_at timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  actor_id uuid:=auth.uid();
  request_row public.licence_requests%rowtype;
  payment_row public.payments%rowtype;
  campaign_row public.licence_campaigns%rowtype;
  stripe_account text;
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

  select * into campaign_row from public.licence_campaigns
    where id=request_row.campaign_id and club_id=request_row.club_id for share;
  if campaign_row.id is null or not (pilotoki_private.licence_payment_methods_for_club(request_row.club_id) ? campaign_row.payment_mode) then
    raise exception 'Le moyen de paiement de la campagne n’est pas disponible.' using errcode='42501';
  end if;
  if campaign_row.payment_mode='stripe' then
    select c.stripe_account_id into stripe_account from public.club_stripe_connections c
    where c.club_id=request_row.club_id and c.livemode and c.charges_enabled and c.verified_at is not null for share;
    if stripe_account is null then raise exception 'Compte Stripe indisponible' using errcode='42501'; end if;
  end if;
  -- Payment and document submission are independent.
  update public.payments payment set status='expired',updated_at=now()
  where payment.licence_request_id=target_request_id
    and payment.status in ('pending','authorized')
    and payment.provider='helloasso' and payment.expires_at<=now();

  select * into payment_row from public.payments payment
  where payment.licence_request_id=target_request_id
    and payment.status in ('pending','authorized')
    and (payment.provider='stripe' or payment.expires_at>now())
  order by payment.created_at desc limit 1;

  if payment_row.id is not null and
     (payment_row.provider::text is distinct from campaign_row.payment_mode
       or (campaign_row.payment_mode='stripe' and payment_row.metadata->>'stripe_account_id' is distinct from stripe_account)) then
    raise exception 'Un paiement est déjà en cours. Contactez votre club.' using errcode='P0001';
  end if;
  if payment_row.id is null then
    insert into public.payments(
      reservation_id, licence_request_id, payment_context, payer_profile_id, provider,
      amount_cents, currency, expires_at, metadata
    ) values (
      null, target_request_id, 'licence', actor_id, campaign_row.payment_mode::public.payment_provider,
      request_row.amount_cents, 'EUR', now()+case when campaign_row.payment_mode='stripe' then interval '24 hours' else interval '45 minutes' end,
      jsonb_build_object(
        'licence_request_id',target_request_id,
        'payment_context','licence',
        'request_type',request_row.request_type,
        'club_season_id',request_row.club_season_id
      ) || case when campaign_row.payment_mode='stripe' then jsonb_build_object('stripe_account_id',stripe_account,'stripe_livemode',true) else '{}'::jsonb end
    ) returning * into payment_row;
  end if;

  return query select payment_row.id,payment_row.status,payment_row.amount_cents,payment_row.currency,payment_row.redirect_url,payment_row.expires_at;
end;
$function$

;

CREATE OR REPLACE FUNCTION public.get_payment_for_checkout(target_payment_id uuid)
 RETURNS TABLE(payment_id uuid, reservation_id uuid, licence_request_id uuid, amount_cents integer, currency text, item_name text, payer_name text, payer_email text, starts_at timestamp with time zone, resource_name text, expires_at timestamp with time zone, payment_plan text, payment_context text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
    and pilotoki_private.legacy_helloasso_club_allowed(resource.club_id)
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
    and payment.provider='helloasso'
    and exists(select 1 from public.licence_campaigns c where c.id=request.campaign_id and c.payment_mode='helloasso')
    and (pilotoki_private.licence_payment_methods_for_club(request.club_id) ? 'helloasso')
    and pilotoki_private.legacy_helloasso_club_allowed(request.club_id)
    and payment.status='pending'
    and payment.expires_at>now()
    and request.profile_id=auth.uid()
    and request.status not in ('approved','licensed','cancelled');
end;
$function$

;

create or replace function public.simulate_licence_payment(target_payment_id uuid, simulated_outcome text)
returns text language plpgsql security definer set search_path='' as $$
begin raise exception 'Le paiement simulé des licences est désactivé.' using errcode='42501'; end $$;
revoke all on function public.simulate_licence_payment(uuid,text) from public,anon,authenticated;


CREATE OR REPLACE FUNCTION public.simulate_payment(target_payment_id uuid, simulated_outcome text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  actor_id uuid := auth.uid();
  payment_row public.payments;
  final_status public.payment_status;
  licence_request_row public.licence_requests%rowtype;
  payment_mode_value text;
begin
  if simulated_outcome not in ('paid', 'failed', 'cancelled') then
    raise exception 'Résultat de simulation invalide' using errcode = '22023';
  end if;

  select payment.*
  into payment_row
  from public.payments as payment
  where payment.id = target_payment_id
    and payment.payment_context='reservation'
    and payment.status = 'pending'
    and payment.provider_checkout_intent_id is null
    and (
      (
        payment.payment_context = 'reservation'
        and exists (
          select 1
          from public.reservations as reservation
          where reservation.id = payment.reservation_id
            and (
              payment.payer_profile_id = actor_id
              or (
                payment.payer_profile_id is null
                and (
                  reservation.user_id = actor_id
                  or reservation.user_id is null
                )
              )
            )
        )
      )
      or
      (
        payment.payment_context = 'licence'
        and exists (
          select 1
          from public.licence_requests as request
          where request.id = payment.licence_request_id
            and request.profile_id = actor_id
            and request.status not in ('approved', 'licensed', 'cancelled')
        )
      )
    )
  for update of payment;

  if payment_row.id is null then
    raise exception 'Paiement simulable introuvable' using errcode = 'P0002';
  end if;

  if payment_row.payment_context = 'reservation' then
    select settings.payment_mode
    into payment_mode_value
    from public.reservations as reservation
    join public.reservable_resources as resource
      on resource.id = reservation.resource_id
    join public.club_reservation_settings as settings
      on settings.club_id = resource.club_id
    where reservation.id = payment_row.reservation_id;
  elsif payment_row.payment_context = 'licence' then
    select campaign.payment_mode
    into payment_mode_value
    from public.licence_requests as request
    join public.licence_campaigns as campaign
      on campaign.id = request.campaign_id
    where request.id = payment_row.licence_request_id;
  end if;

  if coalesce(payment_mode_value, 'helloasso') <> 'test' then
    raise exception 'Le paiement simulé est désactivé' using errcode = '42501';
  end if;

  final_status := simulated_outcome::public.payment_status;

  update public.payments
  set status = final_status,
      paid_at = case when final_status = 'paid' then now() else paid_at end,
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

  if payment_row.payment_context = 'licence' then
    select request.*
    into licence_request_row
    from public.licence_requests as request
    where request.id = payment_row.licence_request_id
    for update;

    if licence_request_row.id is not null
      and licence_request_row.status not in ('approved', 'licensed', 'cancelled')
    then
      update public.licence_requests
      set status = case
          when final_status = 'paid'
            and licence_request_row.document_path is not null
            then 'ready_for_review'::public.licence_request_status
          when final_status = 'paid'
            then 'pending_documents'::public.licence_request_status
          when licence_request_row.document_path is not null
            then 'pending_payment'::public.licence_request_status
          else 'pending_documents'::public.licence_request_status
        end,
        updated_at = now()
      where id = licence_request_row.id;
    end if;

    return simulated_outcome;
  end if;

  if final_status = 'paid' then
    update public.club_communications as communication
    set status = 'archived',
        archived_at = coalesce(communication.archived_at, now()),
        updated_at = now()
    where communication.id = (
      select event.communication_id
      from public.reservation_payment_notification_events as event
      where event.payment_id = payment_row.id
    )
      and communication.status = 'published';
  end if;

  perform public.reconcile_reservation_payment_state(payment_row.reservation_id);

  insert into public.reservation_audit_log (
    reservation_id,
    action,
    actor_id,
    new_data
  ) values (
    payment_row.reservation_id,
    'payment_simulated:' || simulated_outcome,
    actor_id,
    jsonb_build_object(
      'payment_id', payment_row.id,
      'payer_profile_id', payment_row.payer_profile_id
    )
  );

  return simulated_outcome;
end;
$function$

;

CREATE OR REPLACE FUNCTION public.register_helloasso_checkout(target_payment_id uuid, checkout_intent_id text, checkout_redirect_url text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  update public.payments
  set provider_checkout_intent_id = checkout_intent_id,
      redirect_url = checkout_redirect_url,
      updated_at = now()
  where id = target_payment_id
    and provider = 'helloasso'
    and status = 'pending';

  if not found then
    raise exception 'Paiement introuvable ou déjà traité' using errcode = 'P0002';
  end if;
end;
$function$

;

CREATE OR REPLACE FUNCTION public.apply_helloasso_payment_event(event_key text, event_type text, event_payload jsonb, target_payment_id uuid, checkout_intent_id text, order_id text, provider_payment_id text, paid_amount_cents integer, provider_state text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare payment_row public.payments; normalized_status public.payment_status; request_row public.licence_requests%rowtype; begin
 insert into public.payment_events(payment_id,provider_event_key,event_type,payload) values(target_payment_id,event_key,event_type,event_payload) on conflict(provider,provider_event_key) do nothing;
 if not found then return false; end if;
 select p.* into payment_row from public.payments p where p.id=target_payment_id and p.provider='helloasso' for update;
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
end; $function$

;

CREATE OR REPLACE FUNCTION public.get_my_licence_portal_for_club(target_club_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  actor_id uuid := auth.uid();
  profile_row public.profiles%rowtype;
  member_row public.club_members%rowtype;
  campaign_row public.licence_campaigns%rowtype;
  season_row public.club_seasons%rowtype;
  request_row public.licence_requests%rowtype;
  payment_row public.payments%rowtype;
  licensed_for_campaign boolean := false;
  target_member_id uuid;
begin
  if actor_id is null then
    raise exception 'Connexion requise' using errcode = '42501';
  end if;

  if target_club_id is null
    or not exists (
      select 1 from public.clubs as club where club.id = target_club_id
    )
  then
    raise exception 'Club introuvable' using errcode = 'P0002';
  end if;

  select * into profile_row
  from public.profiles
  where id = actor_id;

  if profile_row.id is null then
    raise exception 'Profil introuvable' using errcode = 'P0002';
  end if;

  target_member_id := public.profile_club_member_id(actor_id, target_club_id);

  if target_member_id is not null then
    select *
    into member_row
    from public.club_members
    where id = target_member_id
      and club_id = target_club_id;
  end if;

  select campaign.*
  into campaign_row
  from public.licence_campaigns as campaign
  join public.club_seasons as season
    on season.id = campaign.club_season_id
  where campaign.club_id = target_club_id
  order by
    case
      when campaign.is_open
        and (campaign.opens_at is null or campaign.opens_at <= now())
        and (campaign.closes_at is null or campaign.closes_at >= now())
      then 0 else 1
    end,
    season.starts_on desc,
    campaign.created_at desc
  limit 1;

  if campaign_row.id is null then
    return jsonb_build_object(
      'clubId', target_club_id,
      'campaign', null,
      'request', null,
      'member',
        case when member_row.id is null then null
        else jsonb_build_object(
          'id', member_row.id,
          'licenceNumber', member_row.licence_number,
          'firstName', member_row.first_name,
          'lastName', member_row.last_name
        ) end,
      'recommendedType',
        case when member_row.id is null then 'first_application' else 'renewal' end
    );
  end if;

  select * into season_row
  from public.club_seasons
  where id = campaign_row.club_season_id;

  if member_row.id is not null then
    select coalesce(member_season.is_licensed, false)
    into licensed_for_campaign
    from public.club_member_seasons as member_season
    where member_season.club_member_id = member_row.id
      and member_season.club_season_id = campaign_row.club_season_id;

    licensed_for_campaign := coalesce(licensed_for_campaign, false);
  end if;

  select *
  into request_row
  from public.licence_requests as request
  where request.campaign_id = campaign_row.id
    and request.profile_id = actor_id
  limit 1;

  if request_row.id is not null then
    select *
    into payment_row
    from public.payments as payment
    where payment.licence_request_id = request_row.id
    order by
      case
        when payment.status = 'paid' then 0
        when payment.status in ('pending', 'authorized') then 1
        else 2
      end,
      payment.created_at desc
    limit 1;
  end if;

  return jsonb_build_object(
    'clubId', target_club_id,
    'campaign', jsonb_build_object(
      'id', campaign_row.id,
      'clubId', campaign_row.club_id,
      'seasonId', campaign_row.club_season_id,
      'seasonName', season_row.name,
      'isOpen',
        campaign_row.is_open
        and (campaign_row.opens_at is null or campaign_row.opens_at <= now())
        and (campaign_row.closes_at is null or campaign_row.closes_at >= now()),
      'opensAt', campaign_row.opens_at,
      'closesAt', campaign_row.closes_at,
      'renewalPriceCents', campaign_row.renewal_price_cents,
      'firstApplicationPriceCents', campaign_row.first_application_price_cents,
      'applicationFormPath', campaign_row.application_form_path,
      'instructions', campaign_row.instructions,
      'paymentMode', campaign_row.payment_mode,
      'paymentAvailable', pilotoki_private.licence_payment_methods_for_club(target_club_id) ? campaign_row.payment_mode
    ),
    'member',
      case when member_row.id is null then null
      else jsonb_build_object(
        'id', member_row.id,
        'licenceNumber', member_row.licence_number,
        'firstName', member_row.first_name,
        'lastName', member_row.last_name
      ) end,
    'licensedForCampaign', licensed_for_campaign,
    'recommendedType',
      case when member_row.id is null then 'first_application' else 'renewal' end,
    'request',
      case when request_row.id is null then null
      else jsonb_build_object(
        'id', request_row.id,
        'type', request_row.request_type,
        'status', request_row.status,
        'amountCents', request_row.amount_cents,
        'firstName', request_row.first_name,
        'lastName', request_row.last_name,
        'birthDate', request_row.birth_date,
        'gender', request_row.gender,
        'email', request_row.email,
        'phone', request_row.phone,
        'documentPath', request_row.document_path,
        'documentOriginalName', request_row.document_original_name,
        'documentUploadedAt', request_row.document_uploaded_at,
        'rejectionReason', request_row.rejection_reason,
        'createdAt', request_row.created_at,
        'payment',
          case when payment_row.id is null then null
          else jsonb_build_object(
            'id', payment_row.id,
            'status', payment_row.status,
            'amountCents', payment_row.amount_cents,
            'redirectUrl', payment_row.redirect_url,
            'paidAt', payment_row.paid_at,
            'expiresAt', payment_row.expires_at
          ) end
      ) end
  );
end;
$function$

;

create or replace function public.get_licence_stripe_checkout(target_actor_id uuid,target_payment_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 select jsonb_build_object('payment_id',p.id,'club_id',r.club_id,'amount_cents',p.amount_cents,
    'stripe_account_id',p.metadata->>'stripe_account_id','stripe_session_id',p.provider_checkout_intent_id,
    'status',p.status,'created_at',p.created_at)
 into result from public.payments p
 join public.licence_requests r on r.id=p.licence_request_id
 join public.licence_campaigns c on c.id=r.campaign_id and c.club_id=r.club_id
 join public.club_stripe_connections a on a.club_id=r.club_id and a.livemode and a.charges_enabled and a.verified_at is not null
 where p.id=target_payment_id and p.provider='stripe' and p.payment_context='licence'
 and p.payer_profile_id=target_actor_id and r.profile_id=target_actor_id
 and c.payment_mode='stripe' and p.amount_cents=r.amount_cents and p.amount_cents>0
 and p.metadata->>'stripe_account_id'=a.stripe_account_id and p.metadata->>'stripe_livemode'='true'
 and (pilotoki_private.licence_payment_methods_for_club(r.club_id) ? 'stripe')
 and r.status not in ('approved','licensed','cancelled')
 and p.status in ('pending','authorized','paid');
 if result is null then raise exception 'Paiement Stripe introuvable' using errcode='42501'; end if;
 return result;
end $$;

create or replace function public.register_licence_stripe_checkout(target_payment_id uuid,account_id text,session_id text)
returns boolean language plpgsql set search_path='' as $$
begin
 if session_id is null or session_id !~ '^cs_live_[A-Za-z0-9_]+$' then raise exception 'Session invalide' using errcode='22023'; end if;
 update public.payments p set provider_checkout_intent_id=session_id,updated_at=now()
 where p.id=target_payment_id and p.provider='stripe' and p.payment_context='licence'
 and p.metadata->>'stripe_account_id'=account_id and p.metadata->>'stripe_livemode'='true'
 and p.status='pending' and (p.provider_checkout_intent_id is null or p.provider_checkout_intent_id=session_id);
 return found;
end $$;

-- Existing signed Stripe Connect webhook dispatches licence events here.
-- Only verified provider events can mark a payment paid or expire a session.
create or replace function public.record_licence_stripe_event(
 event_id text,account_id text,event_livemode boolean,attempt_id uuid,session_id text,
 intent_id text,paid_amount integer,paid_currency text,event_status text)
returns text language plpgsql set search_path='' as $$
declare payment_row public.payments%rowtype; request_row public.licence_requests%rowtype;
begin
 if event_id is null or event_id !~ '^evt_[A-Za-z0-9]+$'
    or account_id is null or account_id !~ '^acct_[A-Za-z0-9]+$'
    or event_livemode is distinct from true
    or session_id is null or session_id !~ '^cs_live_[A-Za-z0-9_]+$'
    or event_status is null or event_status not in ('paid','expired','processing')
    or paid_currency is distinct from 'eur' or paid_amount is null or paid_amount<=0 then
    raise exception 'Événement Stripe invalide' using errcode='22023';
 end if;
 -- Same lock ordering as prepare: dossier first, then payment.
 select r.* into request_row from public.licence_requests r join public.payments p on p.licence_request_id=r.id
 where p.id=attempt_id and p.provider='stripe' for update of r;
 select * into payment_row from public.payments where id=attempt_id and provider='stripe' and payment_context='licence' for update;
 if request_row.id is null or payment_row.id is null
    or payment_row.metadata->>'stripe_account_id' is distinct from account_id
    or payment_row.metadata->>'stripe_livemode' is distinct from 'true'
    or payment_row.amount_cents is distinct from paid_amount or payment_row.currency is distinct from 'EUR'
    or (payment_row.provider_checkout_intent_id is not null and payment_row.provider_checkout_intent_id is distinct from session_id)
    or (payment_row.provider_payment_id is not null and payment_row.provider_payment_id is distinct from intent_id and event_status='paid')
    or (event_status='paid' and (intent_id is null or intent_id !~ '^pi_[A-Za-z0-9]+$')) then
    raise exception 'Événement Stripe hors du paiement attendu' using errcode='22023';
 end if;
 insert into public.stripe_processed_events(stripe_event_id,stripe_account_id,livemode)
 values(event_id,account_id,true) on conflict do nothing;
 if not found then return 'duplicate'; end if;
 if payment_row.status in ('paid','refunded') then return 'unchanged'; end if;
 if event_status='paid' then
   -- Expired means Stripe confirmed the session cannot be completed. A late
   -- contradictory event should alert via a failed webhook, not silently charge twice.
   if payment_row.status not in ('pending','authorized') then raise exception 'Paiement Stripe dans un état incompatible' using errcode='22023'; end if;
   update public.payments set status='paid',provider_checkout_intent_id=session_id,
     provider_payment_id=intent_id,paid_at=coalesce(paid_at,now()),updated_at=now() where id=attempt_id;
   if request_row.status not in ('approved','licensed','cancelled','document_rejected') then
     update public.licence_requests set status=case
       when request_row.document_path is not null and request_row.document_uploaded_at is not null
          and exists(select 1 from storage.objects o where o.bucket_id='licence-documents'
                      and o.name=request_row.document_path and o.metadata->>'mimetype'=request_row.document_mime_type)
         then 'ready_for_review'::public.licence_request_status
       else 'pending_documents'::public.licence_request_status end,
       updated_at=now() where id=request_row.id;
   end if;
 elsif event_status='expired' and payment_row.status='pending' then
   update public.payments set status='expired',provider_checkout_intent_id=session_id,updated_at=now() where id=attempt_id;
 elsif event_status='processing' and payment_row.status='pending' then
   update public.payments set status='authorized',provider_checkout_intent_id=session_id,updated_at=now() where id=attempt_id;
 end if;
 return 'recorded';
end $$;

revoke all on function public.get_licence_stripe_checkout(uuid,uuid),
 public.register_licence_stripe_checkout(uuid,text,text),
 public.record_licence_stripe_event(text,text,boolean,uuid,text,text,integer,text,text)
 from public,anon,authenticated;
grant execute on function public.get_licence_stripe_checkout(uuid,uuid),
 public.register_licence_stripe_checkout(uuid,text,text),
 public.record_licence_stripe_event(text,text,boolean,uuid,text,text,integer,text,text)
 to service_role;
CREATE OR REPLACE FUNCTION public.start_my_licence_request_for_club(target_club_id uuid, payload jsonb DEFAULT '{}'::jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  actor_id uuid := auth.uid();
  profile_row public.profiles%rowtype;
  member_row public.club_members%rowtype;
  campaign_row public.licence_campaigns%rowtype;
  request_kind public.licence_request_type;
  request_amount integer;
  saved_request_id uuid;
  first_name_value text;
  last_name_value text;
  birth_date_value date;
  gender_value text;
  phone_value text;
  target_member_id uuid;
begin
  if not pilotoki_private.shared_club_module_enabled(target_club_id,'licences') then raise exception 'Licences désactivées' using errcode='42501'; end if;
  if actor_id is null then
    raise exception 'Connexion requise' using errcode = '42501';
  end if;

  if target_club_id is null
    or not exists (
      select 1 from public.clubs as club where club.id = target_club_id
    )
  then
    raise exception 'Club introuvable' using errcode = 'P0002';
  end if;

  select *
  into profile_row
  from public.profiles
  where id = actor_id;

  if profile_row.id is null then
    raise exception 'Profil introuvable' using errcode = 'P0002';
  end if;

  target_member_id := public.profile_club_member_id(actor_id, target_club_id);

  if target_member_id is not null then
    select *
    into member_row
    from public.club_members
    where id = target_member_id
      and club_id = target_club_id
      and is_active;
  end if;

  select campaign.*
  into campaign_row
  from public.licence_campaigns as campaign
  join public.club_seasons as season
    on season.id = campaign.club_season_id
  where campaign.club_id = target_club_id
    and campaign.is_open
    and (campaign.opens_at is null or campaign.opens_at <= now())
    and (campaign.closes_at is null or campaign.closes_at >= now())
  order by season.starts_on desc, campaign.created_at desc
  limit 1;

  if campaign_row.id is null then
    raise exception 'Aucune campagne de licence ouverte'
      using errcode = 'P0002';
  end if;

  select request.id
  into saved_request_id
  from public.licence_requests as request
  where request.campaign_id = campaign_row.id
    and request.profile_id = actor_id;

  if saved_request_id is not null then
    return saved_request_id;
  end if;

  if not (pilotoki_private.licence_payment_methods_for_club(target_club_id) ? campaign_row.payment_mode) then
    raise exception 'Le moyen de paiement de la campagne n’est pas disponible.' using errcode='42501';
  end if;

  if member_row.id is not null then
    if exists (
      select 1
      from public.club_member_seasons as member_season
      where member_season.club_member_id = member_row.id
        and member_season.club_season_id = campaign_row.club_season_id
        and member_season.is_licensed
    ) then
      raise exception 'Votre licence est déjà valide pour cette saison'
        using errcode = 'P0001';
    end if;

    request_kind := 'renewal';
    request_amount := campaign_row.renewal_price_cents;
    first_name_value := member_row.first_name;
    last_name_value := member_row.last_name;
    birth_date_value := member_row.birth_date;
    gender_value := member_row.gender;
    phone_value := member_row.phone;
  else
    request_kind := 'first_application';
    request_amount := campaign_row.first_application_price_cents;

    if nullif(btrim(campaign_row.application_form_path), '') is null then
      raise exception 'Le formulaire de première licence n’est pas encore disponible'
        using errcode = 'P0001';
    end if;

    first_name_value := coalesce(
      nullif(btrim(payload->>'firstName'), ''),
      nullif(btrim(profile_row.first_name), '')
    );
    last_name_value := coalesce(
      nullif(btrim(payload->>'lastName'), ''),
      nullif(btrim(profile_row.last_name), '')
    );
    birth_date_value := nullif(payload->>'birthDate', '')::date;
    gender_value := nullif(payload->>'gender', '');
    phone_value := nullif(btrim(payload->>'phone'), '');

    if first_name_value is null
      or last_name_value is null
      or birth_date_value is null
      or gender_value not in ('male', 'female')
    then
      raise exception 'Nom, prénom, date de naissance et sexe sont obligatoires'
        using errcode = '22023';
    end if;
  end if;

  if request_amount <= 0 then
    raise exception 'Le tarif de licence n’est pas configuré'
      using errcode = 'P0001';
  end if;

  insert into public.licence_requests (
    campaign_id,
    club_id,
    club_season_id,
    profile_id,
    club_member_id,
    request_type,
    status,
    amount_cents,
    first_name,
    last_name,
    birth_date,
    gender,
    email,
    phone
  )
  values (
    campaign_row.id,
    campaign_row.club_id,
    campaign_row.club_season_id,
    actor_id,
    member_row.id,
    request_kind,
    'pending_documents',
    request_amount,
    first_name_value,
    last_name_value,
    birth_date_value,
    gender_value,
    profile_row.email,
    phone_value
  )
  returning id into saved_request_id;

  return saved_request_id;
end;
$function$

;
commit;
