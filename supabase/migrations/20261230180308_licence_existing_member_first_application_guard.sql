begin;
-- Prevent creation of a first-application dossier for a known member of this club.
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

    -- Do not grant membership from self-reported identity alone. The existing
    -- verified member-link workflow or club administration must resolve the match.
    if exists (
      select 1 from public.club_members m
      where m.club_id = target_club_id
        and m.first_name_normalized = public.normalize_member_identity(first_name_value)
        and m.last_name_normalized = public.normalize_member_identity(last_name_value)
        and m.birth_date = birth_date_value
    ) then
      raise exception 'Une fiche de licencié correspondant à votre identité existe peut-être déjà. Dans Mon espace, utilisez Rattacher ma licence ou contactez votre club avant de poursuivre.'
        using errcode = 'P0001';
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
$function$;
revoke all on function public.start_my_licence_request_for_club(uuid,jsonb) from public,anon;
grant execute on function public.start_my_licence_request_for_club(uuid,jsonb) to authenticated,service_role;
commit;
