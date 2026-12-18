-- Availability belongs to the exact published session and current designation.
create table volunteer_private.availability_campaigns (
  club_id uuid not null, event_id uuid not null,
  opened_at timestamptz not null default now(), closes_at timestamptz not null,
  notification_cycle uuid not null default gen_random_uuid(),
  closed_at timestamptz, updated_by uuid references public.profiles(id) on delete set null,
  primary key(club_id,event_id),
  foreign key(club_id,event_id) references volunteer_private.events(club_id,id) on delete cascade,
  check(closes_at>opened_at)
);
create table volunteer_private.availability_responses (
  club_id uuid not null, event_id uuid not null, profile_id uuid not null references public.profiles(id) on delete cascade,
  starts_at timestamptz not null, ends_at timestamptz not null,
  available boolean not null, grant_id uuid not null references volunteer_private.access_grants(id) on delete cascade,
  grant_version uuid not null, answered_at timestamptz not null default now(),
  primary key(club_id,event_id,profile_id,starts_at,ends_at),
  foreign key(club_id,event_id) references volunteer_private.availability_campaigns(club_id,event_id) on delete cascade,
  check(ends_at>starts_at)
);
alter table volunteer_private.availability_campaigns enable row level security;
alter table volunteer_private.availability_responses enable row level security;
revoke all on volunteer_private.availability_campaigns,volunteer_private.availability_responses from public,anon,authenticated;

create function volunteer_private.campaign_open(c volunteer_private.availability_campaigns)
returns boolean language sql stable set search_path = '' as $$ select c.closed_at is null and c.closes_at>now() $$;
create function volunteer_private.response_valid(r volunteer_private.availability_responses)
returns boolean language sql stable set search_path = '' as $$
  select exists(select 1 from volunteer_private.access_grants g where g.id=r.grant_id and g.grant_version=r.grant_version and g.revoked_at is null and g.club_id=r.club_id and g.profile_id=r.profile_id and (g.event_id is null or g.event_id=r.event_id));
$$;

-- Open/reopen preserves existing answers to unchanged windows. The deadline is
-- bounded by the first upcoming session and by the requested duration.
create function volunteer_private.set_availability_campaign(target_club_id uuid,target_event_id uuid,hours integer)
returns void language plpgsql security definer set search_path = '' as $$
declare first_start timestamptz; deadline timestamptz;
begin
  perform volunteer_private.require_admin(target_club_id);
  perform 1 from volunteer_private.events where club_id=target_club_id and id=target_event_id and tournament_id is not null and ends_on >= (now() at time zone 'Europe/Paris')::date for update;
  if not found then raise exception 'Tournoi non autorisé ou terminé' using errcode='42501'; end if;
  if hours is null or hours not between 24 and 168 then raise exception 'Durée de 24 à 168 heures requise' using errcode='22023'; end if;
  select min(s.starts_at) into first_start from volunteer_private.tournament_sessions(target_club_id,target_event_id) s where s.starts_at>now();
  if first_start is null then raise exception 'Aucune permanence publiée à venir' using errcode='22023'; end if;
  deadline := least(now()+make_interval(hours=>hours),first_start);
  insert into volunteer_private.availability_campaigns(club_id,event_id,closes_at,updated_by) values(target_club_id,target_event_id,deadline,auth.uid())
    on conflict(club_id,event_id) do update set
      opened_at=case when availability_campaigns.closed_at is null and availability_campaigns.closes_at>now() then availability_campaigns.opened_at else now() end,
      notification_cycle=case when availability_campaigns.closed_at is null and availability_campaigns.closes_at>now() then availability_campaigns.notification_cycle else gen_random_uuid() end,
      closes_at=excluded.closes_at,closed_at=null,updated_by=auth.uid();
end;
$$;
create function volunteer_private.close_availability_campaign(target_club_id uuid,target_event_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform volunteer_private.require_admin(target_club_id);
  update volunteer_private.availability_campaigns set closed_at=coalesce(closed_at,now()),updated_by=auth.uid() where club_id=target_club_id and event_id=target_event_id;
  if not found then raise exception 'Campagne non autorisée ou inexistante' using errcode='42501'; end if;
end;
$$;

create function volunteer_private.admin_availability(target_club_id uuid,target_event_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c volunteer_private.availability_campaigns;
begin
  perform volunteer_private.require_admin(target_club_id);
  if not exists(select 1 from volunteer_private.events where club_id=target_club_id and id=target_event_id and tournament_id is not null) then raise exception 'Tournoi non autorisé' using errcode='42501'; end if;
  select * into c from volunteer_private.availability_campaigns where club_id=target_club_id and event_id=target_event_id;
  return jsonb_build_object('campaign',case when c.event_id is null then null else jsonb_build_object('closes_at',c.closes_at,'open',volunteer_private.campaign_open(c)) end,
    'sessions',coalesce((select jsonb_agg(to_jsonb(s) order by s.starts_at) from volunteer_private.tournament_sessions(target_club_id,target_event_id) s where s.starts_at>now()),'[]'::jsonb),
    'responses',coalesce((select jsonb_agg(jsonb_build_object('profile_id',r.profile_id,'starts_at',r.starts_at,'ends_at',r.ends_at,'available',r.available)) from volunteer_private.availability_responses r join volunteer_private.tournament_sessions(target_club_id,target_event_id) s on s.starts_at=r.starts_at and s.ends_at=r.ends_at where r.club_id=target_club_id and r.event_id=target_event_id and s.starts_at>now() and volunteer_private.response_valid(r)),'[]'::jsonb));
end;
$$;

create function volunteer_private.my_availability()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('club_id',c.club_id,'event_id',c.event_id,'club_name',cl.name,'event_title',e.title,'closes_at',c.closes_at,'open',volunteer_private.campaign_open(c),
    'sessions',coalesce((select jsonb_agg(to_jsonb(s)||jsonb_build_object('available',(select r.available from volunteer_private.availability_responses r where r.club_id=c.club_id and r.event_id=c.event_id and r.profile_id=auth.uid() and r.starts_at=s.starts_at and r.ends_at=s.ends_at and volunteer_private.response_valid(r))) order by s.starts_at) from volunteer_private.tournament_sessions(c.club_id,c.event_id) s where s.starts_at>now()),'[]'::jsonb)) order by c.closes_at),'[]'::jsonb)
  from volunteer_private.availability_campaigns c join volunteer_private.events e on e.id=c.event_id and e.club_id=c.club_id join public.clubs cl on cl.id=c.club_id
  where auth.uid() is not null and e.ends_on >= (now() at time zone 'Europe/Paris')::date and exists(select 1 from volunteer_private.access_grants g where g.club_id=c.club_id and g.profile_id=auth.uid() and g.revoked_at is null and (g.event_id is null or g.event_id=c.event_id));
$$;

create function volunteer_private.save_availability(target_club_id uuid,target_event_id uuid,answers jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare c volunteer_private.availability_campaigns; g volunteer_private.access_grants; item jsonb; start_time timestamptz; end_time timestamptz;
begin
  if auth.uid() is null then raise exception 'Connexion requise' using errcode='42501'; end if;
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
$$;

create function public.admin_set_volunteer_availability_campaign(target_club_id uuid,target_event_id uuid,hours integer)
returns void language sql security invoker set search_path = '' as $$ select volunteer_private.set_availability_campaign(target_club_id,target_event_id,hours) $$;
create function public.admin_close_volunteer_availability_campaign(target_club_id uuid,target_event_id uuid)
returns void language sql security invoker set search_path = '' as $$ select volunteer_private.close_availability_campaign(target_club_id,target_event_id) $$;
create function public.admin_volunteer_availability(target_club_id uuid,target_event_id uuid)
returns jsonb language sql stable security invoker set search_path = '' as $$ select volunteer_private.admin_availability(target_club_id,target_event_id) $$;
create function public.my_volunteer_availability()
returns jsonb language sql stable security invoker set search_path = '' as $$ select volunteer_private.my_availability() $$;
create function public.save_my_volunteer_availability(target_club_id uuid,target_event_id uuid,answers jsonb)
returns void language sql security invoker set search_path = '' as $$ select volunteer_private.save_availability(target_club_id,target_event_id,answers) $$;
revoke all on function volunteer_private.campaign_open(volunteer_private.availability_campaigns),volunteer_private.response_valid(volunteer_private.availability_responses),volunteer_private.set_availability_campaign(uuid,uuid,integer),volunteer_private.close_availability_campaign(uuid,uuid),volunteer_private.admin_availability(uuid,uuid),volunteer_private.my_availability(),volunteer_private.save_availability(uuid,uuid,jsonb),public.admin_set_volunteer_availability_campaign(uuid,uuid,integer),public.admin_close_volunteer_availability_campaign(uuid,uuid),public.admin_volunteer_availability(uuid,uuid),public.my_volunteer_availability(),public.save_my_volunteer_availability(uuid,uuid,jsonb) from public,anon,authenticated;
grant execute on function volunteer_private.set_availability_campaign(uuid,uuid,integer),volunteer_private.close_availability_campaign(uuid,uuid),volunteer_private.admin_availability(uuid,uuid),volunteer_private.my_availability(),volunteer_private.save_availability(uuid,uuid,jsonb),public.admin_set_volunteer_availability_campaign(uuid,uuid,integer),public.admin_close_volunteer_availability_campaign(uuid,uuid),public.admin_volunteer_availability(uuid,uuid),public.my_volunteer_availability(),public.save_my_volunteer_availability(uuid,uuid,jsonb) to authenticated;
