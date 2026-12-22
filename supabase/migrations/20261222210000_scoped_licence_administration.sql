-- Licence campaigns and dossiers: explicit club scope for platform administrators.
-- Original local entry points retain their permissions. Shared implementation is
-- private; no persistent role changes and no unscoped fallback.
begin;

create or replace function pilotoki_private.platform_licences_allowed(target_club_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
 select coalesce(auth.uid() is not null
   and pilotoki_private.has_active_platform_lease(auth.uid(),target_club_id)
   and pilotoki_private.shared_club_module_enabled(target_club_id,'licences')
   and coalesce((select (modules->>'licences')::boolean from pilotoki_private.club_module_profiles where club_id=target_club_id),true),false)
$$;
revoke all on function pilotoki_private.platform_licences_allowed(uuid) from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION pilotoki_private.licence_settings_for_club(club_id_value uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
begin


  return jsonb_build_object(
    'clubId', club_id_value,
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

create or replace function public.admin_get_licence_settings()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare resolved_club_id uuid := public.admin_current_club_id();
begin
  if auth.uid() is null or resolved_club_id is null or not coalesce(public.has_club_permission(resolved_club_id,'members.manage'),false) then
    raise exception 'Forbidden' using errcode='42501';
  end if;
  return pilotoki_private.licence_settings_for_club(resolved_club_id);
end $$;

create or replace function public.platform_admin_get_licence_settings(target_club_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not pilotoki_private.platform_licences_allowed(target_club_id) then
    raise exception 'Forbidden' using errcode='42501';
  end if;
  return pilotoki_private.licence_settings_for_club(target_club_id);
end $$;
revoke all on function public.platform_admin_get_licence_settings(uuid) from public,anon,authenticated;
grant execute on function public.platform_admin_get_licence_settings(uuid) to authenticated;

CREATE OR REPLACE FUNCTION pilotoki_private.licence_requests_for_club(club_id_value uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$ begin

 return coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'campaignId',r.campaign_id,'seasonId',r.club_season_id,'seasonName',s.name,'profileId',r.profile_id,'memberId',r.club_member_id,'type',r.request_type,'status',r.status,'amountCents',r.amount_cents,'firstName',r.first_name,'lastName',r.last_name,'birthDate',r.birth_date,'gender',r.gender,'email',r.email,'phone',r.phone,'licenceNumber',m.licence_number,'documentPath',r.document_path,'documentOriginalName',r.document_original_name,'documentUploadedAt',r.document_uploaded_at,'rejectionReason',r.rejection_reason,'createdAt',r.created_at,'paymentStatus',p.status,'paidAt',p.paid_at) order by r.created_at desc)
 from public.licence_requests r join public.club_seasons s on s.id=r.club_season_id and s.club_id=r.club_id left join public.club_members m on m.id=r.club_member_id and m.club_id=r.club_id left join lateral (select x.status,x.paid_at from public.payments x where x.licence_request_id=r.id order by case when x.status='paid' then 0 else 1 end,x.created_at desc limit 1) p on true where r.club_id=club_id_value),'[]'::jsonb);
end; $function$;
revoke all on function pilotoki_private.licence_requests_for_club(uuid) from public,anon,authenticated,service_role;

create or replace function public.admin_list_licence_requests()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare resolved_club_id uuid := public.admin_current_club_id();
begin
  if auth.uid() is null or resolved_club_id is null or not coalesce(public.has_club_permission(resolved_club_id,'members.manage'),false) then
    raise exception 'Forbidden' using errcode='42501';
  end if;
  return pilotoki_private.licence_requests_for_club(resolved_club_id);
end $$;

create or replace function public.platform_admin_list_licence_requests(target_club_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not pilotoki_private.platform_licences_allowed(target_club_id) then
    raise exception 'Forbidden' using errcode='42501';
  end if;
  return pilotoki_private.licence_requests_for_club(target_club_id);
end $$;
revoke all on function public.platform_admin_list_licence_requests(uuid) from public,anon,authenticated;
grant execute on function public.platform_admin_list_licence_requests(uuid) to authenticated;

CREATE OR REPLACE FUNCTION pilotoki_private.licence_campaign_summary_for_club(target_club_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
begin

  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'seasonId', s.id,
      'previousSeasonName', prev.name,
      'previousLicensed', case when prev.id is null then null else cohort.total end,
      'previousStarted', cohort.started,
      'previousRenewed', cohort.renewed,
      'previousNotStarted', cohort.not_started,
      'currentLicensed', current_members.total,
      'receivedCents', finance.received,
      'simulatedCents', finance.simulated,
      'cancelledReceivedCents', finance.cancelled_received,
      'remainingCents', finance.remaining
    ) order by s.starts_on desc)
    from public.club_seasons s
    left join lateral (
      select ps.id, ps.name from public.club_seasons ps
      where ps.club_id = s.club_id and ps.starts_on < s.starts_on
      order by ps.starts_on desc, ps.id limit 1
    ) prev on true
    cross join lateral (
      select count(*) as total,
        count(*) filter (where flags.started) as started,
        count(*) filter (where flags.renewed) as renewed,
        count(*) filter (where not flags.started and not flags.renewed) as not_started
      from (
        select distinct ms.club_member_id from public.club_member_seasons ms
        where ms.club_id = s.club_id and ms.club_season_id = prev.id and ms.is_licensed
      ) old
      cross join lateral (
        select exists(select 1 from public.licence_requests r
          where r.club_id = s.club_id and r.club_season_id = s.id
            and r.club_member_id = old.club_member_id and r.status <> 'cancelled') as started,
          exists(select 1 from public.club_member_seasons ms
            where ms.club_id = s.club_id and ms.club_season_id = s.id
              and ms.club_member_id = old.club_member_id and ms.is_licensed) as renewed
      ) flags
    ) cohort
    cross join lateral (
      select count(distinct ms.club_member_id) as total
      from public.club_member_seasons ms
      where ms.club_id = s.club_id and ms.club_season_id = s.id and ms.is_licensed
    ) current_members
    cross join lateral (
      select
        coalesce(sum(p.real_paid) filter (where r.status <> 'cancelled'),0) as received,
        coalesce(sum(p.test_paid) filter (where r.status <> 'cancelled'),0) as simulated,
        coalesce(sum(p.real_paid) filter (where r.status = 'cancelled'),0) as cancelled_received,
        coalesce(sum(greatest(r.amount_cents - p.real_paid,0)) filter (where r.status <> 'cancelled'),0) as remaining
      from public.licence_requests r
      cross join lateral (
        select coalesce(sum(x.amount_cents) filter (where x.metadata->>'simulated' is distinct from 'true'
          and x.provider_checkout_intent_id is not null),0) as real_paid,
          coalesce(sum(x.amount_cents) filter (where x.metadata->>'simulated' = 'true'),0) as test_paid
        from public.payments x
        where x.licence_request_id = r.id and x.payment_context = 'licence' and x.status = 'paid'
      ) p
      where r.club_id = s.club_id and r.club_season_id = s.id
    ) finance
    where s.club_id = target_club_id
  ), '[]'::jsonb);
end;
$function$;
revoke all on function pilotoki_private.licence_campaign_summary_for_club(uuid) from public,anon,authenticated,service_role;

create or replace function public.admin_get_licence_campaign_summary(target_club_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.uid() is null or target_club_id is null or not coalesce(public.has_club_permission(target_club_id,'members.manage'),false) then
    raise exception 'Forbidden' using errcode='42501';
  end if;
  return pilotoki_private.licence_campaign_summary_for_club(target_club_id);
end $$;

create or replace function public.platform_admin_get_licence_campaign_summary(target_club_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not pilotoki_private.platform_licences_allowed(target_club_id) then
    raise exception 'Forbidden' using errcode='42501';
  end if;
  return pilotoki_private.licence_campaign_summary_for_club(target_club_id);
end $$;
revoke all on function public.platform_admin_get_licence_campaign_summary(uuid) from public,anon,authenticated;
grant execute on function public.platform_admin_get_licence_campaign_summary(uuid) to authenticated;

CREATE OR REPLACE FUNCTION pilotoki_private.save_licence_campaign_for_club(club_id_value uuid, target_season_id uuid, target_is_open boolean, target_renewal_price_cents integer, target_first_application_price_cents integer, target_opens_at timestamp with time zone, target_closes_at timestamp with time zone, target_application_form_path text, target_instructions text, target_payment_mode text)
 RETURNS uuid
 LANGUAGE plpgsql

 SET search_path TO ''
AS $function$
declare
  season_row public.club_seasons%rowtype;
  saved_id uuid;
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

  if target_payment_mode not in ('test', 'helloasso') then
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

  if target_is_open then perform pilotoki_private.require_legacy_helloasso_club(club_id_value); end if;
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
$function$;
revoke all on function pilotoki_private.save_licence_campaign_for_club(uuid,uuid,boolean,integer,integer,timestamptz,timestamptz,text,text,text) from public,anon,authenticated,service_role;

create or replace function public.admin_save_licence_campaign(target_season_id uuid, target_is_open boolean, target_renewal_price_cents integer, target_first_application_price_cents integer, target_opens_at timestamp with time zone, target_closes_at timestamp with time zone, target_application_form_path text, target_instructions text, target_payment_mode text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare resolved_club_id uuid := public.admin_current_club_id();
begin
  if auth.uid() is null or resolved_club_id is null or not coalesce(public.has_club_permission(resolved_club_id,'members.manage'),false) then
    raise exception 'Forbidden' using errcode='42501';
  end if;
  return pilotoki_private.save_licence_campaign_for_club(resolved_club_id, target_season_id, target_is_open, target_renewal_price_cents, target_first_application_price_cents, target_opens_at, target_closes_at, target_application_form_path, target_instructions, target_payment_mode);
end $$;

create or replace function public.platform_admin_save_licence_campaign(target_club_id uuid, target_season_id uuid, target_is_open boolean, target_renewal_price_cents integer, target_first_application_price_cents integer, target_opens_at timestamp with time zone, target_closes_at timestamp with time zone, target_application_form_path text, target_instructions text, target_payment_mode text)
returns uuid language plpgsql security definer set search_path = '' as $$
begin
  if not pilotoki_private.platform_licences_allowed(target_club_id) then
    raise exception 'Forbidden' using errcode='42501';
  end if;
  if target_application_form_path is not null and target_application_form_path <> format('templates/%s/%s/application-form.pdf',target_club_id,target_season_id) then
    raise exception 'Formulaire hors du club sélectionné' using errcode='22023';
  end if;
  return pilotoki_private.save_licence_campaign_for_club(target_club_id, target_season_id, target_is_open, target_renewal_price_cents, target_first_application_price_cents, target_opens_at, target_closes_at, target_application_form_path, target_instructions, target_payment_mode);
end $$;
revoke all on function public.platform_admin_save_licence_campaign(uuid,uuid,boolean,integer,integer,timestamptz,timestamptz,text,text,text) from public,anon,authenticated;
grant execute on function public.platform_admin_save_licence_campaign(uuid,uuid,boolean,integer,integer,timestamptz,timestamptz,text,text,text) to authenticated;

CREATE OR REPLACE FUNCTION pilotoki_private.review_licence_request_for_club(target_club_id uuid, target_request_id uuid, target_action text, target_reason text, target_licence_number text)
 RETURNS void
 LANGUAGE plpgsql

 SET search_path TO ''
AS $function$
declare request_row public.licence_requests%rowtype; season_row public.club_seasons%rowtype; member_row public.club_members%rowtype; created_member_id uuid; payment_is_paid boolean; begin
 select * into request_row from public.licence_requests where id=target_request_id and club_id=target_club_id for update;
 if request_row.id is null then raise exception 'Forbidden' using errcode='42501'; end if;
 select * into season_row from public.club_seasons where id=request_row.club_season_id and club_id=request_row.club_id;
 if season_row.id is null then raise exception 'Saison introuvable' using errcode='P0002'; end if;
 select exists(select 1 from public.payments p where p.licence_request_id=request_row.id and p.status='paid') into payment_is_paid;
 if target_action='reject' then
   if nullif(btrim(target_reason),'') is null then raise exception 'Indiquez la raison du refus du document' using errcode='22023'; end if;
   update public.licence_requests set status='document_rejected',rejection_reason=btrim(target_reason),reviewed_at=now(),reviewed_by=auth.uid(),updated_at=now() where id=request_row.id; return;
 end if;
 if target_action='approve' then
   if request_row.document_path is null or not payment_is_paid then raise exception 'Le document et le paiement doivent être reçus avant validation' using errcode='P0001'; end if;
   update public.licence_requests set status='approved',rejection_reason=null,reviewed_at=now(),reviewed_by=auth.uid(),updated_at=now() where id=request_row.id; return;
 end if;
 if target_action='mark_licensed' then
   if request_row.status<>'approved' then raise exception 'Le dossier doit être validé avant de confirmer la licence' using errcode='P0001'; end if;
   if request_row.request_type='renewal' then
     select * into member_row from public.club_members where id=request_row.club_member_id and club_id=request_row.club_id for update;
     if member_row.id is null then raise exception 'Licencié introuvable' using errcode='P0002'; end if;
     insert into public.club_member_seasons(club_member_id,club_id,club_season_id,ranking,category,is_licensed,created_by,updated_by)
     values(member_row.id,member_row.club_id,season_row.id,null,public.member_category(member_row.birth_date,season_row.ends_on),true,auth.uid(),auth.uid())
     on conflict(club_member_id,club_season_id) do update set is_licensed=true,category=excluded.category,updated_at=now(),updated_by=auth.uid();
     insert into public.club_member_audit_log(club_member_id,club_id,club_season_id,author_id,action,after_values,reason)
     values(member_row.id,member_row.club_id,season_row.id,auth.uid(),'licence_renewed_online',jsonb_build_object('licence_request_id',request_row.id),'Dossier de renouvellement validé dans PILOTOKI');
     created_member_id:=member_row.id;
   else
     if nullif(btrim(target_licence_number),'') is null then raise exception 'Le numéro de licence attribué par la FFPB est obligatoire' using errcode='22023'; end if;
     if request_row.birth_date is null or request_row.gender not in ('male','female') then raise exception 'Identité incomplète pour créer le licencié' using errcode='22023'; end if;
     if exists(select 1 from public.club_members m where m.licence_number_normalized=public.normalize_member_licence(target_licence_number)) then raise exception 'Ce numéro de licence existe déjà' using errcode='23505'; end if;
     insert into public.club_members(club_id,licence_number,last_name,first_name,birth_date,gender,email,phone,is_active)
     values(request_row.club_id,btrim(target_licence_number),request_row.last_name,request_row.first_name,request_row.birth_date,request_row.gender,request_row.email,request_row.phone,true) returning id into created_member_id;
     insert into public.club_member_seasons(club_member_id,club_id,club_season_id,ranking,category,is_licensed,created_by,updated_by)
     values(created_member_id,request_row.club_id,season_row.id,null,public.member_category(request_row.birth_date,season_row.ends_on),true,auth.uid(),auth.uid());
     perform set_config('app.allow_profile_member_link','on',true);
     update public.profiles set member_id=created_member_id,updated_at=now() where id=request_row.profile_id and member_id is null;
     if not found then raise exception 'Ce compte est déjà rattaché à une autre licence' using errcode='23505'; end if;
     insert into public.club_member_audit_log(club_member_id,club_id,club_season_id,author_id,action,after_values,reason)
     values(created_member_id,request_row.club_id,season_row.id,auth.uid(),'first_licence_created_online',jsonb_build_object('licence_request_id',request_row.id),'Première demande de licence validée dans PILOTOKI');
   end if;
   update public.licence_requests set club_member_id=created_member_id,status='licensed',licensed_at=now(),licensed_by=auth.uid(),updated_at=now() where id=request_row.id; return;
 end if;
 raise exception 'Action inconnue' using errcode='22023';
end; $function$;
revoke all on function pilotoki_private.review_licence_request_for_club(uuid,uuid,text,text,text) from public,anon,authenticated,service_role;

create or replace function public.admin_review_licence_request(target_request_id uuid, target_action text, target_reason text DEFAULT NULL::text, target_licence_number text DEFAULT NULL::text)
returns void language plpgsql security definer set search_path = '' as $$
declare resolved_club_id uuid;
begin
  select r.club_id into resolved_club_id from public.licence_requests r where r.id=target_request_id;
  if auth.uid() is null or resolved_club_id is null or not coalesce(public.has_club_permission(resolved_club_id,'members.manage'),false) then
    raise exception 'Forbidden' using errcode='42501';
  end if;
  perform pilotoki_private.review_licence_request_for_club(resolved_club_id, target_request_id, target_action, target_reason, target_licence_number);
end $$;

create or replace function public.platform_admin_review_licence_request(target_club_id uuid, target_request_id uuid, target_action text, target_reason text, target_licence_number text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not pilotoki_private.platform_licences_allowed(target_club_id) then
    raise exception 'Forbidden' using errcode='42501';
  end if;
  perform pilotoki_private.review_licence_request_for_club(target_club_id, target_request_id, target_action, target_reason, target_licence_number);
end $$;
revoke all on function public.platform_admin_review_licence_request(uuid,uuid,text,text,text) from public,anon,authenticated;
grant execute on function public.platform_admin_review_licence_request(uuid,uuid,text,text,text) to authenticated;

CREATE OR REPLACE FUNCTION pilotoki_private.attach_licence_document_for_club(target_club_id uuid, target_request_id uuid, target_path text, original_name text, mime_type text)
 RETURNS void
 LANGUAGE plpgsql

 SET search_path TO ''
AS $function$
declare
  request_row public.licence_requests%rowtype;
  has_paid boolean;
begin
  if auth.uid() is null then
    raise exception 'Connexion requise' using errcode = '42501';
  end if;
  select * into request_row from public.licence_requests
    where id = target_request_id and club_id=target_club_id for update;
  if request_row.id is null then
    raise exception 'Forbidden' using errcode = '42501';
  end if;
  if request_row.status in ('approved','licensed','cancelled') then
    raise exception 'Cette demande ne peut plus être modifiée' using errcode = 'P0001';
  end if;
  if target_path is null or target_path !~ (
    '^requests/' || request_row.profile_id::text || '/' || request_row.id::text || '/admin-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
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
$function$;
revoke all on function pilotoki_private.attach_licence_document_for_club(uuid,uuid,text,text,text) from public,anon,authenticated,service_role;

create or replace function public.admin_attach_licence_document(target_request_id uuid, target_path text, original_name text, mime_type text)
returns void language plpgsql security definer set search_path = '' as $$
declare resolved_club_id uuid;
begin
  select r.club_id into resolved_club_id from public.licence_requests r where r.id=target_request_id;
  if auth.uid() is null or resolved_club_id is null or not coalesce(public.has_club_permission(resolved_club_id,'members.manage'),false) then
    raise exception 'Forbidden' using errcode='42501';
  end if;
  perform pilotoki_private.attach_licence_document_for_club(resolved_club_id, target_request_id, target_path, original_name, mime_type);
end $$;

create or replace function public.platform_admin_attach_licence_document(target_club_id uuid, target_request_id uuid, target_path text, original_name text, mime_type text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not pilotoki_private.platform_licences_allowed(target_club_id) then
    raise exception 'Forbidden' using errcode='42501';
  end if;
  perform pilotoki_private.attach_licence_document_for_club(target_club_id, target_request_id, target_path, original_name, mime_type);
end $$;
revoke all on function public.platform_admin_attach_licence_document(uuid,uuid,text,text,text) from public,anon,authenticated;
grant execute on function public.platform_admin_attach_licence_document(uuid,uuid,text,text,text) to authenticated;

-- Storage policies derive the club from an exact existing object/request or
-- season. No global access, no delete rights, no updates to player documents.
create or replace function public.platform_can_access_licence_object(object_name text, operation text)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare request_id_value uuid; club_id_value uuid; season_id_value uuid; parts text[];
begin
  if auth.uid() is null or object_name is null or operation not in ('read','insert','update') then return false; end if;
  parts := string_to_array(object_name,'/');
  if cardinality(parts)<>4 then return false; end if;
  if parts[1]='templates' and parts[4]='application-form.pdf'
    and parts[2] ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    and parts[3] ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    club_id_value := parts[2]::uuid;
    season_id_value := parts[3]::uuid;
    return pilotoki_private.platform_licences_allowed(club_id_value) and exists (
      select 1 from public.club_seasons s where s.id=season_id_value and s.club_id=club_id_value);
  elsif parts[1]='requests' and parts[3] ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    request_id_value := parts[3]::uuid;
    if operation='read' then
      return exists (select 1 from public.licence_requests r where r.id=request_id_value
        and r.document_path=object_name and pilotoki_private.platform_licences_allowed(r.club_id));
    elsif operation='insert' then
      return exists (select 1 from public.licence_requests r where r.id=request_id_value
        and parts[2]=r.profile_id::text and parts[4] ~ '^admin-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
        and r.status not in ('approved','licensed','cancelled') and pilotoki_private.platform_licences_allowed(r.club_id));
    end if;
  end if;
  return false;
end $$;
revoke all on function public.platform_can_access_licence_object(text,text) from public,anon,authenticated;
grant execute on function public.platform_can_access_licence_object(text,text) to authenticated;

create policy platform_licence_objects_read on storage.objects for select to authenticated
using (bucket_id='licence-documents' and public.platform_can_access_licence_object(name,'read'));
create policy platform_licence_objects_insert on storage.objects for insert to authenticated
with check (bucket_id='licence-documents' and public.platform_can_access_licence_object(name,'insert'));
create policy platform_licence_templates_update on storage.objects for update to authenticated
using (bucket_id='licence-documents' and public.platform_can_access_licence_object(name,'update'))
with check (bucket_id='licence-documents' and public.platform_can_access_licence_object(name,'update'));

CREATE OR REPLACE FUNCTION pilotoki_private.club_members_for_club(current_club uuid, filters jsonb)
 RETURNS TABLE(id uuid, club_id uuid, club_name text, licence_number text, last_name text, first_name text, birth_date date, gender text, email text, phone text, is_active boolean, ranking text, category text, is_licensed boolean, linked_account boolean, updated_at timestamp with time zone, total_count bigint)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
begin

  return query
  with active_season as (
    select season.id
    from public.club_seasons as season
    where season.club_id = current_club
      and season.is_active
  ),
  result as (
    select
      member.*,
      club.name as club_name,
      member_season.ranking,
      member_season.category,
      coalesce(member_season.is_licensed, false) as licensed,
      public.club_member_profile_id(member.id) is not null as linked
    from public.club_members as member
    join public.clubs as club on club.id = member.club_id
    left join active_season as active on true
    left join public.club_member_seasons as member_season
      on member_season.club_member_id = member.id
     and member_season.club_season_id = active.id
    where member.club_id = current_club
      and (
        coalesce(filters->>'search', '') = ''
        or member.licence_number_normalized like '%' || public.normalize_member_licence(filters->>'search') || '%'
        or member.last_name_normalized like '%' || public.normalize_member_identity(filters->>'search') || '%'
        or member.first_name_normalized like '%' || public.normalize_member_identity(filters->>'search') || '%'
      )
      and (
        coalesce(filters->>'active', 'all') = 'all'
        or member.is_active = (filters->>'active')::boolean
      )
      and (
        coalesce(filters->>'licensed', 'all') = 'all'
        or coalesce(member_season.is_licensed, false) = (filters->>'licensed')::boolean
      )
  )
  select
    result.id, result.club_id, result.club_name, result.licence_number,
    result.last_name, result.first_name, result.birth_date, result.gender,
    result.email, result.phone, result.is_active, result.ranking,
    result.category, result.licensed, result.linked, result.updated_at,
    count(*) over()
  from result
  order by
    case when filters->>'sort' = 'licence' then result.licence_number_normalized end,
    case when filters->>'sort' = 'first_name' then result.first_name_normalized end,
    result.last_name_normalized, result.first_name_normalized
  limit least(greatest(coalesce((filters->>'page_size')::int, 50), 1), 100)
  offset (greatest(coalesce((filters->>'page')::int, 1), 1) - 1)
    * least(greatest(coalesce((filters->>'page_size')::int, 50), 1), 100);
end;
$function$;
revoke all on function pilotoki_private.club_members_for_club(uuid,jsonb) from public,anon,authenticated,service_role;

create or replace function public.admin_list_club_members(filters jsonb DEFAULT '{}'::jsonb)
RETURNS TABLE(id uuid, club_id uuid, club_name text, licence_number text, last_name text, first_name text, birth_date date, gender text, email text, phone text, is_active boolean, ranking text, category text, is_licensed boolean, linked_account boolean, updated_at timestamp with time zone, total_count bigint) language plpgsql stable security definer set search_path = '' as $$
declare resolved_club_id uuid := public.admin_current_club_id();
begin
 if auth.uid() is null or resolved_club_id is null or not coalesce(public.has_club_permission(resolved_club_id,'members.manage'),false) then raise exception 'Forbidden' using errcode='42501'; end if;
 return query select * from pilotoki_private.club_members_for_club(resolved_club_id,filters);
end $$;

create or replace function public.platform_admin_list_club_members(target_club_id uuid, filters jsonb DEFAULT '{}'::jsonb)
RETURNS TABLE(id uuid, club_id uuid, club_name text, licence_number text, last_name text, first_name text, birth_date date, gender text, email text, phone text, is_active boolean, ranking text, category text, is_licensed boolean, linked_account boolean, updated_at timestamp with time zone, total_count bigint) language plpgsql stable security definer set search_path = '' as $$
begin
 if not pilotoki_private.platform_licences_allowed(target_club_id) then raise exception 'Forbidden' using errcode='42501'; end if;
 return query select * from pilotoki_private.club_members_for_club(target_club_id,filters);
end $$;
revoke all on function public.platform_admin_list_club_members(uuid,jsonb) from public,anon,authenticated;
grant execute on function public.platform_admin_list_club_members(uuid,jsonb) to authenticated;

commit;


