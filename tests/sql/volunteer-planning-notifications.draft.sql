-- Private idempotent queue. Publication and notification dispatch are separate:
-- no push/email call happens inside the scheduling transaction.
create table volunteer_private.notice_queue (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null,event_id uuid not null,profile_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null check(kind in ('campaign_open','campaign_reminder','campaign_manual','plan_published','plan_changed','mission_reminder','exchange_requested')),
  notice_key text not null,
  campaign_cycle uuid,
  starts_at timestamptz,ends_at timestamptz,
  created_at timestamptz not null default now(),delivered_at timestamptz,skipped_at timestamptz,superseded_at timestamptz,
  communication_id uuid references public.club_communications(id) on delete set null,
  attempts integer not null default 0,last_error text,
  foreign key(club_id,event_id) references volunteer_private.events(club_id,id) on delete cascade,
  unique(club_id,event_id,profile_id,kind,notice_key)
);
alter table volunteer_private.notice_queue enable row level security;
revoke all on volunteer_private.notice_queue from public,anon,authenticated;
create index volunteer_notice_pending_idx on volunteer_private.notice_queue(created_at) where delivered_at is null and skipped_at is null;

-- The worker can be paused independently of other Pilotoki notifications.
-- Retain queued notices and revalidate them when dispatch is explicitly resumed.
create table volunteer_private.notice_control (
  singleton boolean primary key default true check(singleton),
  enabled boolean not null default false
);
insert into volunteer_private.notice_control(singleton,enabled) values(true,false);
alter table volunteer_private.notice_control enable row level security;
revoke all on volunteer_private.notice_control from public,anon,authenticated,service_role;

-- A minimal route marker, not a public directory of notifications or recipients.
-- Used by the server's existing web-push sender and the network notification RPC.
create table public.volunteer_notification_routes(communication_id uuid primary key references public.club_communications(id) on delete cascade);
alter table public.volunteer_notification_routes enable row level security;
revoke all on public.volunteer_notification_routes from public,anon,authenticated,service_role;
grant select on public.volunteer_notification_routes to service_role;
create policy volunteer_notification_routes_dispatcher on public.volunteer_notification_routes for select to service_role using (true);

create function volunteer_private.is_current_volunteer(target_club_id uuid,target_event_id uuid,target_profile_id uuid)
returns boolean language sql stable set search_path='' as $$
  select exists(select 1 from volunteer_private.access_grants g join volunteer_private.events e on e.id=target_event_id and e.club_id=target_club_id where g.club_id=target_club_id and g.profile_id=target_profile_id and g.revoked_at is null and (g.event_id is null or g.event_id=target_event_id) and e.ends_on >= (now() at time zone 'Europe/Paris')::date);
$$;
create function volunteer_private.incomplete_availability(target_club_id uuid,target_event_id uuid,target_profile_id uuid)
returns boolean language sql stable set search_path='' as $$
  select exists(select 1 from volunteer_private.tournament_sessions(target_club_id,target_event_id) s where s.starts_at>now() and not exists(select 1 from volunteer_private.availability_responses r where r.club_id=target_club_id and r.event_id=target_event_id and r.profile_id=target_profile_id and r.starts_at=s.starts_at and r.ends_at=s.ends_at and volunteer_private.response_valid(r)));
$$;

-- Signature excludes generated shift IDs and publication timestamps. Republishing
-- an identical schedule sends no new message; a removed volunteer is notified too.
create function volunteer_private.future_mission_signatures(target_club_id uuid,target_event_id uuid)
returns jsonb language sql stable set search_path='' as $$
  select coalesce(jsonb_object_agg(x.profile_id,x.missions),'{}'::jsonb) from (
    select a.profile_id,jsonb_agg(jsonb_build_array(s.starts_at,s.ends_at,s.post,s.team_name) order by s.starts_at,s.ends_at,s.post,s.team_name) missions
    from volunteer_private.assignments a join volunteer_private.shifts s on s.id=a.shift_id and s.club_id=a.club_id
    where s.club_id=target_club_id and s.event_id=target_event_id and s.published_at is not null and s.starts_at>now() and volunteer_private.valid_assignment(a,s)
    group by a.profile_id
  ) x;
$$;
create function volunteer_private.queue_plan_changes(target_club_id uuid,target_event_id uuid,prior_plan jsonb,new_plan jsonb)
returns void language plpgsql set search_path='' as $$
declare person text; version text:=gen_random_uuid()::text;
begin
  for person in select key from jsonb_object_keys(prior_plan||new_plan) as key loop
    if prior_plan->person is not distinct from new_plan->person then continue; end if;
    -- An obsolete unpublished alert is superseded by the latest change.
    update volunteer_private.notice_queue set superseded_at=now(),skipped_at=case when delivered_at is null then coalesce(skipped_at,now()) else skipped_at end where club_id=target_club_id and event_id=target_event_id and profile_id=person::uuid and kind in ('plan_published','plan_changed') and superseded_at is null;
    insert into volunteer_private.notice_queue(club_id,event_id,profile_id,kind,notice_key) values(target_club_id,target_event_id,person::uuid,case when prior_plan->person is null then 'plan_published' else 'plan_changed' end,version);
  end loop;
end;
$$;

create function volunteer_private.queue_due_volunteer_notices()
returns void language plpgsql set search_path='' as $$
begin
  -- A newly designated account receives the opening notice too, only while the
  -- campaign is actually open and at least one future answer is missing.
  insert into volunteer_private.notice_queue(club_id,event_id,profile_id,kind,notice_key,campaign_cycle)
    select distinct c.club_id,c.event_id,g.profile_id,'campaign_open',c.notification_cycle::text,c.notification_cycle
    from volunteer_private.availability_campaigns c join volunteer_private.access_grants g on g.club_id=c.club_id and (g.event_id is null or g.event_id=c.event_id) and g.revoked_at is null
    where volunteer_private.campaign_open(c) and volunteer_private.is_current_volunteer(c.club_id,c.event_id,g.profile_id) and volunteer_private.incomplete_availability(c.club_id,c.event_id,g.profile_id)
    on conflict do nothing;
  -- H-24 for the default 72h collection, half-duration for shorter campaigns.
  -- No relance during the first 30 minutes; completed responses are excluded.
  insert into volunteer_private.notice_queue(club_id,event_id,profile_id,kind,notice_key,campaign_cycle)
    select distinct c.club_id,c.event_id,g.profile_id,'campaign_reminder',c.notification_cycle::text,c.notification_cycle
    from volunteer_private.availability_campaigns c join volunteer_private.access_grants g on g.club_id=c.club_id and (g.event_id is null or g.event_id=c.event_id) and g.revoked_at is null
    where volunteer_private.campaign_open(c) and c.opened_at<=now()-interval '30 minutes'
      and c.closes_at-now()<=least(interval '24 hours',(c.closes_at-c.opened_at)/2)
      and volunteer_private.is_current_volunteer(c.club_id,c.event_id,g.profile_id) and volunteer_private.incomplete_availability(c.club_id,c.event_id,g.profile_id)
    on conflict do nothing;
  -- One reminder per person and exact mission window, without duplicating an
  -- immediate publication alert. A changed or conflicted mission gets no reminder.
  insert into volunteer_private.notice_queue(club_id,event_id,profile_id,kind,notice_key,starts_at,ends_at)
    select distinct s.club_id,s.event_id,a.profile_id,'mission_reminder',concat(extract(epoch from s.starts_at),':',extract(epoch from s.ends_at)),s.starts_at,s.ends_at
    from volunteer_private.shifts s join volunteer_private.assignments a on a.shift_id=s.id and a.club_id=s.club_id
    where s.published_at is not null and s.published_at<=now()-interval '1 hour' and s.starts_at>now() and s.starts_at<=now()+interval '24 hours'
      and volunteer_private.valid_assignment(a,s) and not volunteer_private.tournament_mission_review(a,s)
    on conflict do nothing;
end;
$$;

-- Manual relaunch is scoped to the administrator's event, at most once per
-- campaign per volunteer. It never writes communications directly.
create function volunteer_private.admin_queue_availability_reminder(target_club_id uuid,target_event_id uuid)
returns integer language plpgsql security definer set search_path='' as $$
declare c volunteer_private.availability_campaigns; queued integer;
begin
  perform volunteer_private.require_admin(target_club_id);
  select * into c from volunteer_private.availability_campaigns where club_id=target_club_id and event_id=target_event_id for update;
  if c.event_id is null or not volunteer_private.campaign_open(c) then raise exception 'Campagne fermée ou non autorisée' using errcode='42501'; end if;
  insert into volunteer_private.notice_queue(club_id,event_id,profile_id,kind,notice_key,campaign_cycle)
    select distinct c.club_id,c.event_id,g.profile_id,'campaign_manual',c.notification_cycle::text,c.notification_cycle
    from volunteer_private.access_grants g where g.club_id=c.club_id and g.revoked_at is null and (g.event_id is null or g.event_id=c.event_id)
      and volunteer_private.is_current_volunteer(c.club_id,c.event_id,g.profile_id) and volunteer_private.incomplete_availability(c.club_id,c.event_id,g.profile_id)
      and exists(select 1 from volunteer_private.notice_queue q where q.club_id=c.club_id and q.event_id=c.event_id and q.profile_id=g.profile_id and q.kind='campaign_open' and q.notice_key=c.notification_cycle::text and q.delivered_at<=now()-interval '6 hours')
      and not exists(select 1 from volunteer_private.notice_queue q where q.club_id=c.club_id and q.event_id=c.event_id and q.profile_id=g.profile_id and q.kind in ('campaign_open','campaign_reminder','campaign_manual') and q.delivered_at>now()-interval '6 hours')
    on conflict do nothing;
  get diagnostics queued=row_count;
  return queued;
end;
$$;
create function public.admin_relaunch_volunteer_availability(target_club_id uuid,target_event_id uuid)
returns integer language sql security invoker set search_path='' as $$ select volunteer_private.admin_queue_availability_reminder(target_club_id,target_event_id) $$;

-- Emit only after revalidating the current grant and state. No foreign club
-- member identity is added to the delivery, only the authorized account UUID.
create function volunteer_private.emit_volunteer_notice(q volunteer_private.notice_queue)
returns boolean language plpgsql set search_path='' as $$
declare e volunteer_private.events; c volunteer_private.availability_campaigns; title_text text; body_text text; expires timestamptz; comm_id uuid;
begin
  if not volunteer_private.is_current_volunteer(q.club_id,q.event_id,q.profile_id) then return false; end if;
  select * into e from volunteer_private.events where id=q.event_id and club_id=q.club_id;
  expires:=(e.ends_on+1)::timestamp at time zone 'Europe/Paris';
  if q.kind in ('campaign_open','campaign_reminder','campaign_manual') then
    select * into c from volunteer_private.availability_campaigns where club_id=q.club_id and event_id=q.event_id;
    if c.event_id is null or c.notification_cycle is distinct from q.campaign_cycle or not volunteer_private.campaign_open(c) or not volunteer_private.incomplete_availability(q.club_id,q.event_id,q.profile_id) then return false; end if;
    expires:=c.closes_at;
    if q.kind='campaign_open' then title_text:='Bénévoles · disponibilités ouvertes'; body_text:=concat(e.title,' : renseignez vos disponibilités dans Mes missions.');
    else
      if exists(select 1 from volunteer_private.notice_queue other where other.club_id=q.club_id and other.event_id=q.event_id and other.profile_id=q.profile_id and other.id<>q.id and other.kind in ('campaign_open','campaign_reminder','campaign_manual') and other.delivered_at>now()-interval '6 hours') then return false; end if;
      title_text:='Bénévoles · disponibilités à compléter'; body_text:=concat(e.title,' : il reste des permanences sans réponse. Consultez la date limite dans Mes missions.');
    end if;
  elsif q.kind='exchange_requested' then
    if not exists(select 1 from volunteer_private.exchange_requests r where r.id::text=q.notice_key and r.club_id=q.club_id and r.event_id=q.event_id and r.recipient_id=q.profile_id and r.status='pending_recipient' and volunteer_private.exchange_current(r)) then return false; end if;
    title_text:='Bénévoles · proposition de mission'; body_text:=concat(e.title,' : un bénévole vous propose un échange ou un remplacement. Répondez dans Mes missions.');
  elsif q.kind='mission_reminder' then
    if q.starts_at<=now() or not exists(select 1 from volunteer_private.shifts s join volunteer_private.assignments a on a.shift_id=s.id and a.club_id=s.club_id where s.club_id=q.club_id and s.event_id=q.event_id and a.profile_id=q.profile_id and s.starts_at=q.starts_at and s.ends_at=q.ends_at and s.published_at is not null and volunteer_private.valid_assignment(a,s) and not volunteer_private.tournament_mission_review(a,s)) then return false; end if;
    expires:=least(expires,q.ends_at); title_text:='Bénévoles · rappel de mission'; body_text:=concat(e.title,' : votre permanence débute le ',to_char(q.starts_at at time zone 'Europe/Paris','DD/MM/YYYY à HH24:MI'),'. Retrouvez les détails dans Mes missions.');
  else
    title_text:=case when q.kind='plan_published' then 'Bénévoles · planning publié' else 'Bénévoles · planning modifié' end;
    body_text:=concat(e.title,' : votre planning bénévole a été ',case when q.kind='plan_published' then 'publié' else 'modifié' end,'. Consultez vos missions actualisées.');
  end if;
  if expires<=now() then return false; end if;
  insert into public.club_communications(club_id,title,body,priority,status,show_on_home,expires_at) values(q.club_id,title_text,body_text,'important','draft',false,expires) returning id into comm_id;
  insert into public.communication_deliveries(communication_id,club_id,profile_id_at_publication,email_status) values(comm_id,q.club_id,q.profile_id,'unavailable');
  insert into public.volunteer_notification_routes(communication_id) values(comm_id);
  insert into public.communication_audit_log(club_id,communication_id,action,new_data) values(q.club_id,comm_id,'published',jsonb_build_object('source','volunteer','kind',q.kind,'recipient_count',1));
  update public.club_communications set status='published',published_at=now(),updated_at=now() where id=comm_id;
  update volunteer_private.notice_queue set delivered_at=now(),communication_id=comm_id,last_error=null where id=q.id;
  return true;
end;
$$;

create function volunteer_private.run_due_volunteer_notices()
returns integer language plpgsql set search_path='' as $$
declare q volunteer_private.notice_queue; delivered integer:=0;
begin
  if not pg_try_advisory_xact_lock(717,1226) then return 0; end if;
  if not exists(select 1 from volunteer_private.notice_control where singleton and enabled) then return 0; end if;
  perform volunteer_private.queue_due_volunteer_notices();
  -- Archive campaign alerts when the campaign closes or the recipient is no
  -- longer designated. Historic notifications remain in the user's archive.
  update public.club_communications m set status='archived',archived_at=now(),updated_at=now()
    from volunteer_private.notice_queue n left join volunteer_private.availability_campaigns c on c.club_id=n.club_id and c.event_id=n.event_id
    where n.communication_id=m.id and m.status='published' and (n.superseded_at is not null or not volunteer_private.is_current_volunteer(n.club_id,n.event_id,n.profile_id) or (n.kind='mission_reminder' and not exists(select 1 from volunteer_private.shifts s join volunteer_private.assignments a on a.shift_id=s.id and a.club_id=s.club_id where s.club_id=n.club_id and s.event_id=n.event_id and a.profile_id=n.profile_id and s.starts_at=n.starts_at and s.ends_at=n.ends_at and s.published_at is not null and volunteer_private.valid_assignment(a,s) and not volunteer_private.tournament_mission_review(a,s))) or (n.kind in ('campaign_open','campaign_reminder','campaign_manual') and (c.event_id is null or c.notification_cycle is distinct from n.campaign_cycle or not volunteer_private.campaign_open(c) or not volunteer_private.incomplete_availability(n.club_id,n.event_id,n.profile_id))));
  for q in select * from volunteer_private.notice_queue where delivered_at is null and skipped_at is null order by created_at,id limit 500 for update skip locked loop
    begin
      if volunteer_private.emit_volunteer_notice(q) then delivered:=delivered+1;
      else update volunteer_private.notice_queue set skipped_at=now() where id=q.id; end if;
    exception when others then
      update volunteer_private.notice_queue set attempts=attempts+1,last_error=sqlstate,skipped_at=case when attempts>=4 then now() else null end where id=q.id;
    end;
  end loop;
  return delivered;
end;
$$;
revoke all on function volunteer_private.is_current_volunteer(uuid,uuid,uuid),volunteer_private.incomplete_availability(uuid,uuid,uuid),volunteer_private.future_mission_signatures(uuid,uuid),volunteer_private.queue_plan_changes(uuid,uuid,jsonb,jsonb),volunteer_private.queue_due_volunteer_notices(),volunteer_private.admin_queue_availability_reminder(uuid,uuid),volunteer_private.emit_volunteer_notice(volunteer_private.notice_queue),volunteer_private.run_due_volunteer_notices(),public.admin_relaunch_volunteer_availability(uuid,uuid) from public,anon,authenticated;
grant execute on function volunteer_private.admin_queue_availability_reminder(uuid,uuid),public.admin_relaunch_volunteer_availability(uuid,uuid) to authenticated;
