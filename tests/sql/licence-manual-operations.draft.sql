-- Administrative renewal dossiers and actual offline licence receipts.
begin;
alter table public.licence_requests alter column profile_id drop not null;
alter table public.licence_requests add column admin_created_by uuid references public.profiles(id) on delete set null;
alter table public.licence_requests add constraint licence_request_admin_identity check
  (profile_id is not null or (request_type='renewal' and club_member_id is not null));
create unique index licence_requests_campaign_member_unique on public.licence_requests(campaign_id,club_member_id) where club_member_id is not null;
alter table public.payments add constraint payments_manual_licence_only check
  (provider <> 'manual' or (payment_context='licence' and reservation_id is null
    and licence_request_id is not null and status in ('paid','cancelled')
    and provider_checkout_intent_id is null and provider_order_id is null
    and provider_payment_id is null and redirect_url is null and paid_at is not null
    and metadata->>'manual_method' is not null and metadata->>'manual_method' in ('cash','cheque','transfer','other')
    and metadata->>'manual_recorded_by' is not null));

create function pilotoki_private.can_manage_manual_licences(target_club_id uuid)
returns boolean language sql stable set search_path='' as $$
 select coalesce(auth.uid() is not null and
   pilotoki_private.shared_club_module_enabled(target_club_id,'licences')
   and coalesce((select (modules->>'licences')::boolean from pilotoki_private.club_module_profiles where club_id=target_club_id),true)
   and (public.has_club_permission(target_club_id,'members.manage') or pilotoki_private.platform_licences_allowed(target_club_id)),false)
$$;
revoke all on function pilotoki_private.can_manage_manual_licences(uuid) from public,anon,authenticated,service_role;

create function public.admin_search_licence_renewal_candidates(target_club_id uuid,target_season_id uuid,search_text text)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if not pilotoki_private.can_manage_manual_licences(target_club_id) then raise exception 'Accès refusé' using errcode='42501'; end if;
 if length(btrim(coalesce(search_text,'')))<2 then return '[]'::jsonb; end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'firstName',m.first_name,'lastName',m.last_name,'licenceNumber',m.licence_number)) from (
   select cm.* from public.club_members cm join public.licence_campaigns c on c.club_id=cm.club_id and c.club_season_id=target_season_id
   where cm.club_id=target_club_id and cm.is_active
     and (strpos(public.normalize_member_identity(concat_ws(' ',cm.last_name,cm.first_name,cm.licence_number)),public.normalize_member_identity(btrim(search_text)))>0
       or strpos(public.normalize_member_identity(concat_ws(' ',cm.first_name,cm.last_name)),public.normalize_member_identity(btrim(search_text)))>0)
     and not exists(select 1 from public.licence_requests r where r.campaign_id=c.id and r.club_member_id=cm.id)
   order by cm.last_name,cm.first_name,cm.id limit 25) m),'[]'::jsonb);
end $$;

create function public.admin_create_licence_renewal(target_club_id uuid,target_season_id uuid,target_member_id uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare c public.licence_campaigns%rowtype; m public.club_members%rowtype; p public.profiles%rowtype; saved_id uuid; candidate_ids uuid[];
begin
 if not pilotoki_private.can_manage_manual_licences(target_club_id) then raise exception 'Accès refusé' using errcode='42501'; end if;
 select * into c from public.licence_campaigns where club_id=target_club_id and club_season_id=target_season_id;
 select * into m from public.club_members where id=target_member_id and club_id=target_club_id and is_active for update;
 if c.id is null or m.id is null then raise exception 'Campagne ou licencié introuvable' using errcode='P0002'; end if;
 select id into saved_id from public.licence_requests where campaign_id=c.id and club_member_id=m.id;
 if saved_id is not null then return saved_id; end if;
 if c.renewal_price_cents<=0 then raise exception 'Tarif de renouvellement non configuré' using errcode='P0001'; end if;
 select array_agg(pr.id) into candidate_ids from public.profiles pr where
   (pr.member_id=m.id or (m.sport_player_id is not null and pr.sport_player_id=m.sport_player_id))
   and public.profile_club_member_id(pr.id,target_club_id)=m.id;
 if cardinality(candidate_ids)=1 then select * into p from public.profiles where id=candidate_ids[1]; end if;
 insert into public.licence_requests(campaign_id,club_id,club_season_id,profile_id,club_member_id,request_type,status,amount_cents,first_name,last_name,birth_date,gender,email,phone,admin_created_by)
 values(c.id,target_club_id,target_season_id,p.id,m.id,'renewal','pending_documents',c.renewal_price_cents,m.first_name,m.last_name,m.birth_date,m.gender,coalesce(p.email,m.email,''),m.phone,auth.uid())
 on conflict do nothing returning id into saved_id;
 if saved_id is null then select id into saved_id from public.licence_requests where campaign_id=c.id and club_member_id=m.id; end if;
 if saved_id is null then raise exception 'Un dossier existe déjà pour ce compte' using errcode='23505'; end if;
 return saved_id;
end $$;

-- Only an existing, unambiguous membership link can claim an administrative dossier.
create function pilotoki_private.claim_licence_renewal(target_club_id uuid,target_campaign_id uuid)
returns uuid language plpgsql set search_path='' as $$
declare actor uuid:=auth.uid(); member_id_value uuid; result_id uuid; matches integer; 
begin
 if actor is null then return null; end if;
 select id into result_id from public.licence_requests where campaign_id=target_campaign_id and club_id=target_club_id and profile_id=actor;
 if result_id is not null then return result_id; end if;
 member_id_value:=public.profile_club_member_id(actor,target_club_id);
 if member_id_value is null then return null; end if;
 select count(*) into matches from public.profiles p join public.club_members m on m.id=member_id_value
 where (p.member_id=m.id or (m.sport_player_id is not null and p.sport_player_id=m.sport_player_id))
 and public.profile_club_member_id(p.id,target_club_id)=m.id;
 if matches<>1 then return null; end if;
 update public.licence_requests set profile_id=actor,updated_at=now()
 where campaign_id=target_campaign_id and club_id=target_club_id and club_member_id=member_id_value and profile_id is null
 returning id into result_id;
 return result_id;
end $$;
revoke all on function pilotoki_private.claim_licence_renewal(uuid,uuid) from public,anon,authenticated,service_role;

create function public.claim_my_licence_renewal(target_club_id uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare selected_campaign uuid;
begin
 if auth.uid() is null or not pilotoki_private.shared_club_module_enabled(target_club_id,'licences') then return null; end if;
 select c.id into selected_campaign from public.licence_campaigns c join public.club_seasons s on s.id=c.club_season_id
 where c.club_id=target_club_id order by case when c.is_open and (c.opens_at is null or c.opens_at<=now()) and (c.closes_at is null or c.closes_at>=now()) then 0 else 1 end,s.starts_on desc,c.created_at desc limit 1;
 return pilotoki_private.claim_licence_renewal(target_club_id,selected_campaign);
end $$;

create function public.admin_set_licence_manual_payment(target_club_id uuid,target_request_id uuid,target_action text,target_method text,target_paid_on date,target_note text)
returns void language plpgsql security definer set search_path='' as $$
declare r public.licence_requests%rowtype; paid public.payments%rowtype; document_present boolean; note_value text:=nullif(btrim(target_note),'');
begin
 if not pilotoki_private.can_manage_manual_licences(target_club_id) then raise exception 'Accès refusé' using errcode='42501'; end if;
 select * into r from public.licence_requests where id=target_request_id and club_id=target_club_id for update;
 if r.id is null then raise exception 'Dossier introuvable' using errcode='42501'; end if;
 if r.status in ('approved','licensed','cancelled') then raise exception 'Dossier clôturé ou validé : modification impossible' using errcode='P0001'; end if;
 if length(coalesce(note_value,''))>500 then raise exception 'Note trop longue (500 caractères maximum)' using errcode='22023'; end if;
 -- Fail rather than wait on an in-flight provider webhook (opposite lock order).
 perform 1 from public.payments where licence_request_id=r.id for update nowait;
 select * into paid from public.payments where licence_request_id=r.id and status='paid';
 select r.document_path is not null and r.document_uploaded_at is not null and exists(
   select 1 from storage.objects o where o.bucket_id='licence-documents' and o.name=r.document_path and o.metadata->>'mimetype'=r.document_mime_type)
 into document_present;
 if target_action='record' then
   if paid.id is not null then
     if paid.provider='manual' then return; end if;
     raise exception 'Un règlement existe déjà : aucun paiement en ligne ne sera modifié' using errcode='P0001';
   end if;
   if target_method is null or target_method not in ('cash','cheque','transfer','other') or target_paid_on is null or target_paid_on>(now() at time zone 'Europe/Paris')::date or r.amount_cents<=0 then raise exception 'Mode, date ou montant de règlement invalide' using errcode='22023'; end if;
   if exists(select 1 from public.payments where licence_request_id=r.id and status in ('pending','authorized')) then
     raise exception 'Un paiement en ligne est en cours de traitement. Vérifiez son statut avant de saisir un règlement hors application.' using errcode='P0001';
   end if;
   insert into public.payments(licence_request_id,payment_context,payer_profile_id,provider,status,amount_cents,paid_at,metadata)
   values(r.id,'licence',r.profile_id,'manual','paid',r.amount_cents,target_paid_on::timestamp at time zone 'Europe/Paris',
     jsonb_build_object('manual_method',target_method,'manual_recorded_by',auth.uid(),'manual_recorded_at',now(),'manual_paid_on',target_paid_on,'manual_note',note_value));
   update public.licence_requests set status=case when r.status='document_rejected' then r.status when document_present then 'ready_for_review'::public.licence_request_status else 'pending_documents'::public.licence_request_status end,updated_at=now() where id=r.id;
 elsif target_action='cancel' then
   if paid.id is null or paid.provider<>'manual' or note_value is null then raise exception 'Seule une saisie hors application peut être annulée, avec un motif' using errcode='22023'; end if;
   update public.payments set status='cancelled',metadata=metadata||jsonb_build_object('manual_cancelled_by',auth.uid(),'manual_cancelled_at',now(),'manual_cancel_reason',note_value),updated_at=now() where id=paid.id;
   update public.licence_requests set status=case when r.status='document_rejected' then r.status when document_present then 'pending_payment'::public.licence_request_status else 'pending_documents'::public.licence_request_status end,updated_at=now() where id=r.id;
 else raise exception 'Action inconnue' using errcode='22023';
 end if;
end $$;
revoke all on function public.admin_search_licence_renewal_candidates(uuid,uuid,text),public.admin_create_licence_renewal(uuid,uuid,uuid),public.claim_my_licence_renewal(uuid),public.admin_set_licence_manual_payment(uuid,uuid,text,text,date,text) from public,anon,authenticated;
grant execute on function public.admin_search_licence_renewal_candidates(uuid,uuid,text),public.admin_create_licence_renewal(uuid,uuid,uuid),public.claim_my_licence_renewal(uuid),public.admin_set_licence_manual_payment(uuid,uuid,text,text,date,text) to authenticated;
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

  saved_request_id := pilotoki_private.claim_licence_renewal(target_club_id,campaign_row.id);
  if saved_request_id is not null then return saved_request_id; end if;
  if member_row.id is not null and exists(select 1 from public.licence_requests where campaign_id=campaign_row.id and club_member_id=member_row.id) then
    raise exception 'Un dossier existe déjà pour ce licencié. Contactez votre club.' using errcode='P0001';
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
  on conflict do nothing returning id into saved_request_id;
  if saved_request_id is null then
    saved_request_id:=pilotoki_private.claim_licence_renewal(target_club_id,campaign_row.id);
    if saved_request_id is null then raise exception 'Un dossier existe déjà. Contactez votre club.' using errcode='P0001'; end if;
  end if;

  return saved_request_id;
end;
$function$
;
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
    '^requests/' || coalesce(request_row.profile_id,request_row.club_member_id)::text || '/' || request_row.id::text || '/admin-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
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
$function$
;
CREATE OR REPLACE FUNCTION public.platform_can_access_licence_object(object_name text, operation text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
        and parts[2]=coalesce(r.profile_id,r.club_member_id)::text and parts[4] ~ '^admin-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
        and r.status not in ('approved','licensed','cancelled') and pilotoki_private.platform_licences_allowed(r.club_id));
    end if;
  end if;
  return false;
end $function$
;
drop policy if exists licence_documents_admin_request_insert on storage.objects;
create policy licence_documents_admin_request_insert on storage.objects for insert to authenticated with check (
  bucket_id='licence-documents' and exists(select 1 from public.licence_requests r where
  name ~ ('^requests/'||coalesce(r.profile_id,r.club_member_id)::text||'/'||r.id::text||'/admin-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
  and public.has_club_permission(r.club_id,'members.manage') and r.status not in ('approved','licensed','cancelled')));
create policy licence_documents_claimed_request_read on storage.objects for select to authenticated using (
 bucket_id='licence-documents' and exists(select 1 from public.licence_requests r where r.profile_id=auth.uid() and r.document_path=name));
CREATE OR REPLACE FUNCTION pilotoki_private.licence_requests_for_club(club_id_value uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$ begin

 return coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'campaignId',r.campaign_id,'seasonId',r.club_season_id,'seasonName',s.name,'profileId',r.profile_id,'memberId',r.club_member_id,'type',r.request_type,'status',r.status,'amountCents',r.amount_cents,'firstName',r.first_name,'lastName',r.last_name,'birthDate',r.birth_date,'gender',r.gender,'email',r.email,'phone',r.phone,'licenceNumber',m.licence_number,'documentPath',r.document_path,'documentOriginalName',r.document_original_name,'documentUploadedAt',r.document_uploaded_at,'rejectionReason',r.rejection_reason,'createdAt',r.created_at,'paymentStatus',p.status,'paymentProvider',p.provider,'manualPaymentMethod',p.manual_method,'paidAt',p.paid_at) order by r.created_at desc)
 from public.licence_requests r join public.club_seasons s on s.id=r.club_season_id and s.club_id=r.club_id left join public.club_members m on m.id=r.club_member_id and m.club_id=r.club_id left join lateral (select x.status,x.paid_at,x.provider,x.metadata->>'manual_method' as manual_method from public.payments x where x.licence_request_id=r.id order by case when x.status='paid' then 0 else 1 end,x.created_at desc limit 1) p on true where r.club_id=club_id_value),'[]'::jsonb);
end; $function$
;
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
          and x.refunded_at is null and (x.provider='manual' or x.provider_checkout_intent_id is not null)),0) as real_paid,
          coalesce(sum(x.amount_cents) filter (where x.metadata->>'simulated' = 'true'),0) as test_paid
        from public.payments x
        where x.licence_request_id = r.id and x.payment_context = 'licence' and x.status = 'paid'
      ) p
      where r.club_id = s.club_id and r.club_season_id = s.id
    ) finance
    where s.club_id = target_club_id
  ), '[]'::jsonb);
end;
$function$
;
create or replace function licence_read_private.followup_rows(target_club_id uuid,target_season_id uuid)
returns jsonb language plpgsql stable security invoker set search_path = '' as $$
begin
  -- Same previous-season cohort as the club's licence administration summary.
  -- Add current registered members and first applications even before a licence
  -- number is assigned. No account IDs, dates of birth, files or payment details.
  return (
    with previous_season as (
      select ps.id from public.club_seasons ps
      join public.club_seasons s on s.id=target_season_id and s.club_id=target_club_id
      where ps.club_id=target_club_id and ps.starts_on<s.starts_on
      order by ps.starts_on desc,ps.id limit 1
    ), cohort as (
      select ms.club_member_id,
        bool_or(ms.club_season_id=target_season_id) as registered,
        bool_or(ms.club_season_id<>target_season_id) as previously_licensed
      from public.club_member_seasons ms
      where ms.club_id=target_club_id and ms.is_licensed
        and (ms.club_season_id=target_season_id or ms.club_season_id in (select id from previous_season))
      group by ms.club_member_id
    ), requests as (
      select r.id,r.first_name,r.last_name,r.request_type::text as type,r.created_at,
        m.id as member_id,
        exists (
          select 1 from public.payments p where p.licence_request_id=r.id
            and p.payment_context='licence' and p.status='paid'
            and p.refunded_at is null
            and p.metadata->>'simulated' is distinct from 'true'
            and (p.provider='manual' or (p.provider in ('helloasso','stripe') and p.provider_checkout_intent_id is not null))
        ) as paid,
        case
          when r.status='document_rejected' then 'rejected'
          when nullif(btrim(r.document_path),'') is not null
            and r.document_uploaded_at is not null then 'received'
          else 'missing' end as document_status
      from public.licence_requests r
      left join public.club_members m on m.id=r.club_member_id and m.club_id=r.club_id
      where r.club_id=target_club_id and r.club_season_id=target_season_id
        and r.status<>'cancelled'
    ), member_ids as (
      select club_member_id from cohort
      union select member_id from requests where member_id is not null
    ), rows as (
      select m.first_name,m.last_name,m.licence_number,
        coalesce(r.type,case when coalesce(c.previously_licensed,false) then 'renewal' else 'unknown' end) as type,
        (r.id is not null) as started,
        coalesce(r.paid,false) as paid,
        coalesce(r.document_status,'not_recorded') as document_status,
        coalesce(c.registered,false) as registered
      from member_ids ids
      join public.club_members m on m.id=ids.club_member_id and m.club_id=target_club_id
      left join cohort c on c.club_member_id=m.id
      left join lateral (
        select x.* from requests x where x.member_id=m.id
        order by x.paid desc,x.created_at desc,x.id limit 1
      ) r on true
      union all
      select r.first_name,r.last_name,null::text,r.type,true,r.paid,r.document_status,false
      from requests r where r.member_id is null
    )
    select coalesce(jsonb_agg(jsonb_build_object(
      'firstName',first_name,'lastName',last_name,'licenceNumber',licence_number,
      'type',type,'started',started,'paid',paid,'documentStatus',document_status,
      'registered',registered
    ) order by last_name,first_name,licence_number),'[]'::jsonb) from rows
  );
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
 select p.* into payment_row from public.payments p where p.id=target_payment_id and p.provider='helloasso' for update;
 if payment_row.id is null then raise exception 'Paiement introuvable' using errcode='P0002'; end if;
 normalized_status:=case lower(provider_state) when 'authorized' then 'paid'::public.payment_status when 'paid' then 'paid'::public.payment_status when 'refunded' then 'refunded'::public.payment_status when 'refused' then 'failed'::public.payment_status when 'failed' then 'failed'::public.payment_status when 'cancelled' then 'cancelled'::public.payment_status else payment_row.status end;
 if normalized_status='paid' and paid_amount_cents<>payment_row.amount_cents then normalized_status:='failed'; end if;
 update public.payments p set status=normalized_status,provider_checkout_intent_id=coalesce(checkout_intent_id,p.provider_checkout_intent_id),provider_order_id=coalesce(order_id,p.provider_order_id),provider_payment_id=coalesce(apply_helloasso_payment_event.provider_payment_id,p.provider_payment_id),paid_at=case when normalized_status='paid' then coalesce(p.paid_at,now()) else p.paid_at end,refunded_at=case when normalized_status='refunded' then coalesce(p.refunded_at,now()) else p.refunded_at end,failure_reason=case when normalized_status='failed' and paid_amount_cents<>p.amount_cents then 'Montant HelloAsso différent du montant attendu' else p.failure_reason end,updated_at=now() where p.id=target_payment_id returning p.* into payment_row;
 if payment_row.licence_request_id is not null then
   select * into request_row from public.licence_requests where id=payment_row.licence_request_id for update;
   if request_row.id is not null and request_row.status not in ('approved','licensed','cancelled') and not exists(select 1 from public.payments p where p.licence_request_id=request_row.id and p.provider='manual' and p.status='paid') then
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
commit;
