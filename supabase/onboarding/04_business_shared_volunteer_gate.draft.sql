-- BUSINESS only, after 01 and 03; keep existing ACLs of volunteer functions.
-- Source bodies checked against the hosted catalogue on 2026-12-21.
begin;
create or replace function volunteer_private.module_enabled(target_club_id uuid)
returns boolean language sql stable set search_path=''
as $$
  select case when target_club_id is null then false
    when exists(select 1 from pilotoki_private.shared_club_onboardings where club_id=target_club_id)
      then coalesce((select modules->'volunteers'='true'::jsonb
        from pilotoki_private.club_module_profiles where club_id=target_club_id),false)
    else coalesce((select modules->'volunteers'='true'::jsonb
        from pilotoki_private.club_module_profiles where club_id=target_club_id),true)
  end;
$$;
revoke all on function volunteer_private.module_enabled(uuid) from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION volunteer_private.exchange_shift_current(s volunteer_private.shifts)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select volunteer_private.module_enabled(s.club_id) and s.id is not null and s.cancelled_at is null and s.published_at is not null and s.starts_at>now()
    and exists(select 1 from volunteer_private.tournament_sessions(s.club_id,s.event_id) w where w.starts_at=s.starts_at and w.ends_at=s.ends_at);
$function$;

CREATE OR REPLACE FUNCTION volunteer_private.is_current_volunteer(target_club_id uuid, target_event_id uuid, target_profile_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select volunteer_private.module_enabled(target_club_id) and exists(select 1 from volunteer_private.access_grants g join volunteer_private.events e on e.id=target_event_id and e.club_id=target_club_id where g.club_id=target_club_id and g.profile_id=target_profile_id and g.revoked_at is null and (g.event_id is null or g.event_id=target_event_id) and e.ends_on >= (now() at time zone 'Europe/Paris')::date);
$function$;

CREATE OR REPLACE FUNCTION volunteer_private.my_access()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', g.id, 'club_id', g.club_id, 'club_name', c.name, 'event_id', e.id,
    'event_title', e.title, 'ends_on', e.ends_on, 'posts', g.posts
  ) order by c.name, e.ends_on nulls first), '[]'::jsonb)
  from volunteer_private.access_grants g join public.clubs c on c.id = g.club_id
  left join volunteer_private.events e on e.id = g.event_id and e.club_id = g.club_id
  where volunteer_private.module_enabled(g.club_id) and auth.uid() is not null and g.profile_id = auth.uid() and g.revoked_at is null
    and (g.event_id is null or e.ends_on >= (now() at time zone 'Europe/Paris')::date);
$function$;

CREATE OR REPLACE FUNCTION volunteer_private.my_availability()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object('club_id',c.club_id,'event_id',c.event_id,'club_name',cl.name,'event_title',e.title,'closes_at',c.closes_at,'open',volunteer_private.campaign_open(c),
    'sessions',coalesce((select jsonb_agg(to_jsonb(s)||jsonb_build_object('available',(select r.available from volunteer_private.availability_responses r where r.club_id=c.club_id and r.event_id=c.event_id and r.profile_id=auth.uid() and r.starts_at=s.starts_at and r.ends_at=s.ends_at and volunteer_private.response_valid(r))) order by s.starts_at) from volunteer_private.tournament_sessions(c.club_id,c.event_id) s where s.starts_at>now()),'[]'::jsonb)) order by c.closes_at),'[]'::jsonb)
  from volunteer_private.availability_campaigns c join volunteer_private.events e on e.id=c.event_id and e.club_id=c.club_id join public.clubs cl on cl.id=c.club_id
  where volunteer_private.module_enabled(c.club_id) and auth.uid() is not null and e.ends_on >= (now() at time zone 'Europe/Paris')::date and exists(select 1 from volunteer_private.access_grants g where g.club_id=c.club_id and g.profile_id=auth.uid() and g.revoked_at is null and (g.event_id is null or g.event_id=c.event_id));
$function$;

CREATE OR REPLACE FUNCTION volunteer_private.require_admin(target_club_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
begin
  if auth.uid() is null or target_club_id is null
     or not volunteer_private.module_enabled(target_club_id)
     or not coalesce(public.my_club_has_permission(target_club_id, 'settings.manage'), false) then
    raise exception 'Accès administrateur requis pour ce club' using errcode = '42501';
  end if;
end;
$function$;

CREATE OR REPLACE FUNCTION volunteer_private.save_availability(target_club_id uuid, target_event_id uuid, answers jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c volunteer_private.availability_campaigns; g volunteer_private.access_grants; item jsonb; start_time timestamptz; end_time timestamptz;
begin
  if auth.uid() is null or not volunteer_private.module_enabled(target_club_id) then raise exception 'Connexion requise' using errcode='42501'; end if;
  select * into c from volunteer_private.availability_campaigns where club_id=target_club_id and event_id=target_event_id for update;
  if c.event_id is null or not volunteer_private.campaign_open(c) then raise exception 'Campagne fermée ou non autorisée' using errcode='42501'; end if;
  select gr.* into g from volunteer_private.access_grants gr join volunteer_private.events e on e.club_id=target_club_id and e.id=target_event_id where gr.club_id=target_club_id and gr.profile_id=auth.uid() and gr.revoked_at is null and (gr.event_id is null or gr.event_id=target_event_id) and e.ends_on >= (now() at time zone 'Europe/Paris')::date order by gr.event_id nulls last,gr.id limit 1 for update of gr;
  if g.id is null then raise exception 'Bénévole non habilité' using errcode='42501'; end if;
  if answers is null or jsonb_typeof(answers) is distinct from 'array' or jsonb_array_length(answers)>1000 or pg_column_size(answers)>500000 then raise exception 'Réponses invalides' using errcode='22023'; end if;
  for item in select value from jsonb_array_elements(answers) loop
    if jsonb_typeof(item->'starts_at') is distinct from 'string' or jsonb_typeof(item->'ends_at') is distinct from 'string' or coalesce(jsonb_typeof(item->'available'),'missing') not in ('boolean','null') then raise exception 'Réponse invalide' using errcode='22023'; end if;
    start_time:=(item->>'starts_at')::timestamptz; end_time:=(item->>'ends_at')::timestamptz;
    if start_time<=now() or not exists(select 1 from volunteer_private.tournament_sessions(target_club_id,target_event_id) s where s.starts_at=start_time and s.ends_at=end_time) then raise exception 'Permanence modifiée : rechargez le calendrier' using errcode='22023'; end if;
    if item->'available'='null'::jsonb then
      delete from volunteer_private.availability_responses where club_id=target_club_id and event_id=target_event_id and profile_id=auth.uid() and starts_at=start_time and ends_at=end_time;
    else
      insert into volunteer_private.availability_responses(club_id,event_id,profile_id,starts_at,ends_at,available,grant_id,grant_version) values(target_club_id,target_event_id,auth.uid(),start_time,end_time,(item->>'available')::boolean,g.id,g.grant_version)
        on conflict(club_id,event_id,profile_id,starts_at,ends_at) do update set available=excluded.available,grant_id=excluded.grant_id,grant_version=excluded.grant_version,answered_at=now();
    end if;
  end loop;
end;
$function$;

CREATE OR REPLACE FUNCTION volunteer_private.valid_assignment(a volunteer_private.assignments, s volunteer_private.shifts)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select volunteer_private.module_enabled(s.club_id) and a.revoked_at is null and s.cancelled_at is null and exists (
    select 1 from volunteer_private.access_grants g
    where g.id=a.grant_id and g.grant_version=a.grant_version and g.revoked_at is null
      and g.profile_id=a.profile_id and g.club_id=s.club_id
      and (g.event_id is null or g.event_id=s.event_id)
      and exists(select 1 from unnest(g.posts) p where lower(btrim(p))=lower(btrim(s.post)))
  );
$function$;

-- Only the trusted push sender may check a delivery, not browser accounts.
-- Markers are authoritative; also require the original queued recipient and
-- the live grant, published state, expiration, and module on the same club.
create or replace function public.volunteer_push_delivery_allowed(
  target_communication_id uuid, target_profile_id uuid
) returns boolean language sql stable security definer set search_path=''
as $push_guard$
  select exists (
    select 1 from public.volunteer_notification_routes r
    join public.club_communications m on m.id=r.communication_id
    join volunteer_private.notice_queue q on q.communication_id=m.id
      and q.club_id=m.club_id
    join public.communication_deliveries d on d.communication_id=m.id
      and d.club_id=m.club_id and d.profile_id_at_publication=q.profile_id
    where m.id=target_communication_id and q.profile_id=target_profile_id
      and m.status='published' and (m.expires_at is null or m.expires_at>now())
      and q.delivered_at is not null and q.superseded_at is null
      and volunteer_private.is_current_volunteer(q.club_id,q.event_id,q.profile_id)
  );
$push_guard$;
revoke all on function public.volunteer_push_delivery_allowed(uuid,uuid)
  from public,anon,authenticated;
grant execute on function public.volunteer_push_delivery_allowed(uuid,uuid)
  to service_role;
commit;
