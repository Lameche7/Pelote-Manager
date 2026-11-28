begin;
-- Keep existing lifecycle notifications for legacy tournaments only.
-- New tournaments are managed by the audience-aware opening publisher below.
alter table public.tournaments add column if not exists audience_opening_managed boolean not null default false;
alter table public.tournaments alter column audience_opening_managed set default true;
CREATE OR REPLACE FUNCTION public.publish_tournament_lifecycle_notification()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target_event_kind text;
  target_title text;
  target_body text;
  target_communication_id uuid;
  actor_id uuid := auth.uid();
  registration_opens_local text;
  registration_closes_local text;
begin
  if new.audience_opening_managed then
    return new;
  end if;
  if new.status is not distinct from old.status then
    return new;
  end if;

  if new.status = 'configuration' and old.status = 'preparation' then
    target_event_kind := 'announced';
  elsif new.status = 'registrations_open'
    and old.status = 'configuration' then
    target_event_kind := 'registrations_opened';
  else
    return new;
  end if;

  if exists (
    select 1
    from public.tournament_notification_events as event
    where event.tournament_id = new.id
      and event.event_kind = target_event_kind
  ) then
    return new;
  end if;

  registration_opens_local := to_char(
    new.registration_opens_at at time zone new.timezone,
    'DD/MM/YYYY à HH24:MI'
  );
  registration_closes_local := to_char(
    new.registration_closes_at at time zone new.timezone,
    'DD/MM/YYYY à HH24:MI'
  );

  if target_event_kind = 'announced' then
    target_title := concat('Nouveau tournoi : ', new.name);
    target_body := concat(
      'Le tournoi « ', new.name, ' » est annoncé. ',
      'Les inscriptions ouvriront le ', registration_opens_local, '. ',
      public.tournament_registration_fee_label(new.registration_fee_cents)
    );
  else
    target_title := concat('Inscriptions ouvertes : ', new.name);
    target_body := concat(
      'Les inscriptions au tournoi « ', new.name, ' » sont ouvertes jusqu’au ',
      registration_closes_local, '. ',
      public.tournament_registration_fee_label(new.registration_fee_cents)
    );
  end if;

  insert into public.club_communications (
    club_id,
    title,
    body,
    priority,
    status,
    show_on_home,
    expires_at,
    created_by,
    updated_by
  )
  values (
    new.club_id,
    target_title,
    target_body,
    'normal',
    'draft',
    false,
    new.registration_closes_at,
    actor_id,
    actor_id
  )
  returning id into target_communication_id;

  insert into public.tournament_notification_events (
    tournament_id,
    event_kind,
    communication_id
  )
  values (
    new.id,
    target_event_kind,
    target_communication_id
  )
  on conflict (tournament_id, event_kind) do nothing;

  if not found then
    delete from public.club_communications
    where id = target_communication_id;
    return new;
  end if;

  insert into public.communication_audit_log (
    club_id,
    communication_id,
    action,
    actor_id,
    new_data
  )
  values (
    new.club_id,
    target_communication_id,
    'created',
    actor_id,
    jsonb_build_object(
      'source', 'tournament',
      'tournament_id', new.id,
      'event_kind', target_event_kind
    )
  );

  insert into public.communication_deliveries (
    communication_id,
    club_id,
    club_member_id,
    profile_id_at_publication,
    email_snapshot,
    email_status
  )
  select
    target_communication_id,
    new.club_id,
    member.id,
    profile.id,
    coalesce(
      nullif(btrim(member.email), ''),
      nullif(btrim(profile.email), '')
    ),
    case
      when coalesce(
        nullif(btrim(member.email), ''),
        nullif(btrim(profile.email), '')
      ) is null
        then 'unavailable'::public.communication_email_status
      else 'not_configured'::public.communication_email_status
    end
  from public.club_members as member
  left join public.profiles as profile
    on profile.id = public.club_member_profile_id(member.id)
  where member.club_id = new.club_id
    and member.is_active
  on conflict (communication_id, club_member_id) do nothing;

  update public.club_communications
  set
    status = 'published',
    published_at = now(),
    updated_at = now(),
    updated_by = actor_id
  where id = target_communication_id;

  insert into public.communication_audit_log (
    club_id,
    communication_id,
    action,
    actor_id,
    new_data
  )
  values (
    new.club_id,
    target_communication_id,
    'published',
    actor_id,
    jsonb_build_object(
      'source', 'tournament',
      'tournament_id', new.id,
      'event_kind', target_event_kind,
      'recipient_count', (
        select count(*)
        from public.communication_deliveries as delivery
        where delivery.communication_id = target_communication_id
      )
    )
  );

  return new;
end;
$function$
;
create or replace function pilotoki_private.publish_tournament_audience_opening(target_id uuid)
returns integer language plpgsql security definer set search_path = ''
as $$
declare t public.tournaments%rowtype;
declare cid uuid;
declare recipients integer;
declare club_name text;
begin
  select * into t from public.tournaments where id=target_id for update;
  if not found or not t.audience_opening_managed or t.status <> 'registrations_open'
    or t.registration_opens_at > now() or t.registration_closes_at <= now()
    or exists (
      select 1 from pilotoki_private.tournament_registration_access a
      where a.tournament_id=t.id and (a.opens_public_at is null or a.opens_public_at > now())
    )
    or exists (
      select 1 from public.tournament_notification_events e
      where e.tournament_id=t.id and e.event_kind='registrations_opened'
    ) then return 0; end if;
  select name into club_name from public.clubs where id=t.club_id;
  insert into public.club_communications(club_id,title,body,priority,status,show_on_home,expires_at)
  values(t.club_id,concat('Inscriptions ouvertes : ',t.name),
    concat(club_name,' vous invite à inscrire votre équipe sur Pilotoki. Inscriptions jusqu’au ',
      to_char(t.registration_closes_at at time zone t.timezone,'DD/MM/YYYY à HH24:MI'),'. ',
      public.tournament_registration_fee_label(t.registration_fee_cents)),
    'normal','draft',false,t.registration_closes_at)
  returning id into cid;
  insert into public.tournament_notification_events(tournament_id,event_kind,communication_id)
  values(t.id,'registrations_opened',cid);
  insert into public.communication_deliveries(communication_id,club_id,club_member_id,profile_id_at_publication,email_snapshot,email_status)
  select cid,t.club_id,public.profile_club_member_id(p.id,t.club_id),p.id,null,'unavailable'
  from public.profiles p
  where (t.audience='external' and t.network_opening_notification)
    or pilotoki_private.tournament_member_is_licensed(public.profile_club_member_id(p.id,t.club_id),t.club_id)
  on conflict do nothing;
  get diagnostics recipients = row_count;
  update public.club_communications set status='published',published_at=now(),updated_at=now() where id=cid;
  insert into public.communication_audit_log(club_id,communication_id,action,actor_id,new_data)
  values(t.club_id,cid,'published',null,jsonb_build_object('source','tournament_audience','tournament_id',t.id,'event_kind','registrations_opened','recipient_count',recipients));
  return recipients;
end;
$$;
revoke all on function pilotoki_private.publish_tournament_audience_opening(uuid) from public,anon,authenticated;

create or replace function pilotoki_private.publish_due_tournament_audience_openings()
returns integer language plpgsql security definer set search_path = ''
as $$
declare item record;
declare total integer := 0;
begin
  for item in select distinct club_id from public.tournaments
    where audience_opening_managed and status='configuration'
      and registration_opens_at<=now() and registration_closes_at>now()
  loop
    perform public.sync_tournament_registration_states(item.club_id);
  end loop;
  for item in select id from public.tournaments
    where audience_opening_managed and status='registrations_open'
      and registration_opens_at<=now() and registration_closes_at>now()
      and not exists(select 1 from public.tournament_notification_events e
        where e.tournament_id=tournaments.id and e.event_kind='registrations_opened')
  loop
    total := total + pilotoki_private.publish_tournament_audience_opening(item.id);
  end loop;
  return total;
end;
$$;
revoke all on function pilotoki_private.publish_due_tournament_audience_openings() from public,anon,authenticated;
-- Schedule separately after deployment verification; no notifications in CI.
commit;
