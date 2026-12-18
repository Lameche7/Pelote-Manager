-- A request never changes assignments until the counterpart and club admin
-- agree. Store immutable assignment versions to reject stale consent.
create table volunteer_private.exchange_requests (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null,event_id uuid not null,
  requester_id uuid not null references public.profiles(id) on delete cascade,
  recipient_id uuid not null references public.profiles(id) on delete cascade,
  source_shift_id uuid not null references volunteer_private.shifts(id) on delete cascade,
  target_shift_id uuid references volunteer_private.shifts(id) on delete cascade,
  source_version uuid not null,target_version uuid,
  status text not null default 'pending_recipient' check(status in ('pending_recipient','pending_admin','declined','cancelled','approved')),
  created_at timestamptz not null default now(),answered_at timestamptz,decided_at timestamptz,
  decided_by uuid references public.profiles(id) on delete set null,
  foreign key(club_id,event_id) references volunteer_private.events(club_id,id) on delete cascade,
  check(requester_id<>recipient_id and source_shift_id is distinct from target_shift_id and (target_shift_id is null)=(target_version is null))
);
alter table volunteer_private.exchange_requests enable row level security;
revoke all on volunteer_private.exchange_requests from public,anon,authenticated;
create index volunteer_exchange_event_idx on volunteer_private.exchange_requests(club_id,event_id);
create index volunteer_exchange_recipient_idx on volunteer_private.exchange_requests(recipient_id);
create index volunteer_exchange_requester_idx on volunteer_private.exchange_requests(requester_id);
create unique index volunteer_exchange_one_pending_idx on volunteer_private.exchange_requests(source_shift_id,requester_id) where status in ('pending_recipient','pending_admin');

create function volunteer_private.exchange_shift_current(s volunteer_private.shifts)
returns boolean language sql stable set search_path='' as $$
  select s.id is not null and s.cancelled_at is null and s.published_at is not null and s.starts_at>now()
    and exists(select 1 from volunteer_private.tournament_sessions(s.club_id,s.event_id) w where w.starts_at=s.starts_at and w.ends_at=s.ends_at);
$$;

-- Check an incoming assignment, ignoring precisely the outgoing mission and
-- no other commitments. The availability must be a current positive answer.
create function volunteer_private.can_take_exchange(person uuid,s volunteer_private.shifts,outgoing uuid)
returns boolean language sql stable set search_path='' as $$
  select volunteer_private.exchange_shift_current(s)
    and exists(select 1 from volunteer_private.access_grants g where g.club_id=s.club_id and g.profile_id=person and g.revoked_at is null and (g.event_id is null or g.event_id=s.event_id) and exists(select 1 from unnest(g.posts) p where lower(btrim(p))=lower(btrim(s.post))))
    and exists(select 1 from volunteer_private.availability_responses r where r.club_id=s.club_id and r.event_id=s.event_id and r.profile_id=person and r.starts_at=s.starts_at and r.ends_at=s.ends_at and r.available and volunteer_private.response_valid(r))
    and cardinality(volunteer_private.busy_sources(person,s.starts_at,s.ends_at,s.event_id))=0
    and not exists(select 1 from volunteer_private.assignments a join volunteer_private.shifts other on other.id=a.shift_id and other.club_id=a.club_id where a.profile_id=person and other.id is distinct from outgoing and volunteer_private.valid_assignment(a,other) and other.starts_at<s.ends_at and other.ends_at>s.starts_at);
$$;

create function volunteer_private.exchange_current(r volunteer_private.exchange_requests)
returns boolean language sql stable set search_path='' as $$
  select exists(
    select 1 from volunteer_private.shifts s join volunteer_private.assignments a on a.shift_id=s.id and a.club_id=s.club_id
    where s.id=r.source_shift_id and s.club_id=r.club_id and s.event_id=r.event_id and a.profile_id=r.requester_id and a.assignment_version=r.source_version and volunteer_private.valid_assignment(a,s)
      and volunteer_private.linked_referee_count(s.id,r.requester_id)=0 and volunteer_private.can_take_exchange(r.recipient_id,s,r.target_shift_id)
      and (r.target_shift_id is null or exists(select 1 from volunteer_private.shifts t join volunteer_private.assignments b on b.shift_id=t.id and b.club_id=t.club_id
        where t.id=r.target_shift_id and t.club_id=r.club_id and t.event_id=r.event_id and b.profile_id=r.recipient_id and b.assignment_version=r.target_version and volunteer_private.valid_assignment(b,t)
          and volunteer_private.linked_referee_count(t.id,r.recipient_id)=0 and volunteer_private.can_take_exchange(r.requester_id,t,r.source_shift_id)))
  );
$$;

create function volunteer_private.has_applied_exchanges(target_club_id uuid,target_event_id uuid)
returns boolean language sql stable set search_path='' as $$
  select exists(select 1 from volunteer_private.exchange_requests r join volunteer_private.shifts s on s.id in (r.source_shift_id,r.target_shift_id)
    where r.club_id=target_club_id and r.event_id=target_event_id and r.status='approved' and s.cancelled_at is null and s.starts_at>now());
$$;

create function volunteer_private.exchange_name(person uuid)
returns text language sql stable set search_path='' as $$
  select coalesce(nullif(btrim(concat_ws(' ',p.first_name,p.last_name)),''),nullif(p.display_name,''),'Bénévole') from public.profiles p where p.id=person;
$$;

create function volunteer_private.exchange_options(source_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare s volunteer_private.shifts;
begin
  select sh.* into s from volunteer_private.shifts sh join volunteer_private.assignments a on a.shift_id=sh.id and a.club_id=sh.club_id where sh.id=source_id and a.profile_id=auth.uid() and volunteer_private.valid_assignment(a,sh);
  if not coalesce(volunteer_private.exchange_shift_current(s),false) or volunteer_private.linked_referee_count(s.id,auth.uid())>0 then raise exception 'Mission non autorisée ou modifiée' using errcode='42501'; end if;
  return coalesce((select jsonb_agg(to_jsonb(o) order by o.name,o.starts_at nulls first) from (
    select distinct g.profile_id,volunteer_private.exchange_name(g.profile_id) name,null::uuid shift_id,null::text post,null::timestamptz starts_at,null::timestamptz ends_at
    from volunteer_private.access_grants g where g.club_id=s.club_id and (g.event_id is null or g.event_id=s.event_id) and g.revoked_at is null and g.profile_id<>auth.uid() and volunteer_private.can_take_exchange(g.profile_id,s,null)
    union
    select b.profile_id,volunteer_private.exchange_name(b.profile_id),t.id,t.post,t.starts_at,t.ends_at
    from volunteer_private.shifts t join volunteer_private.assignments b on b.shift_id=t.id and b.club_id=t.club_id
    where t.club_id=s.club_id and t.event_id=s.event_id and t.id<>s.id and b.profile_id<>auth.uid() and volunteer_private.valid_assignment(b,t)
      and volunteer_private.linked_referee_count(t.id,b.profile_id)=0 and volunteer_private.can_take_exchange(b.profile_id,s,t.id) and volunteer_private.can_take_exchange(auth.uid(),t,s.id)
  ) o),'[]'::jsonb);
end;
$$;

create function volunteer_private.create_exchange(source_id uuid,recipient uuid,target_id uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare s volunteer_private.shifts; t volunteer_private.shifts; r volunteer_private.exchange_requests;
begin
  if auth.uid() is null or recipient is null or recipient=auth.uid() then raise exception 'Proposition non autorisée' using errcode='42501'; end if;
  select * into s from volunteer_private.shifts where id=source_id;
  perform 1 from volunteer_private.events where id=s.event_id and club_id=s.club_id for update;
  if not found then raise exception 'Mission non autorisée' using errcode='42501'; end if;
  r.club_id:=s.club_id; r.event_id:=s.event_id; r.requester_id:=auth.uid(); r.recipient_id:=recipient; r.source_shift_id:=source_id; r.target_shift_id:=target_id;
  select a.assignment_version into r.source_version from volunteer_private.assignments a where a.shift_id=source_id and a.profile_id=auth.uid() and volunteer_private.valid_assignment(a,s);
  if target_id is not null then
    select * into t from volunteer_private.shifts where id=target_id and club_id=s.club_id and event_id=s.event_id and id<>source_id;
    select a.assignment_version into r.target_version from volunteer_private.assignments a where a.shift_id=t.id and a.profile_id=recipient and volunteer_private.valid_assignment(a,t);
  end if;
  if r.source_version is null or (target_id is not null and r.target_version is null) or not volunteer_private.exchange_current(r) then raise exception 'Échange non autorisé ou incompatible avec les disponibilités' using errcode='42501'; end if;
  -- Stale proposals must not prevent a new valid request.
  update volunteer_private.exchange_requests old set status='cancelled',decided_at=now() where old.source_shift_id=source_id and old.requester_id=auth.uid() and old.status in ('pending_recipient','pending_admin') and not volunteer_private.exchange_current(old);
  insert into volunteer_private.exchange_requests(club_id,event_id,requester_id,recipient_id,source_shift_id,target_shift_id,source_version,target_version)
    values(r.club_id,r.event_id,r.requester_id,r.recipient_id,r.source_shift_id,r.target_shift_id,r.source_version,r.target_version) returning id into r.id;
  insert into volunteer_private.notice_queue(club_id,event_id,profile_id,kind,notice_key) values(r.club_id,r.event_id,r.recipient_id,'exchange_requested',r.id::text);
  return r.id;
end;
$$;

create function volunteer_private.exchange_data(r volunteer_private.exchange_requests)
returns jsonb language sql stable set search_path='' as $$
  select jsonb_build_object('id',r.id,'requester_id',r.requester_id,'requester_name',volunteer_private.exchange_name(r.requester_id),'recipient_id',r.recipient_id,'recipient_name',volunteer_private.exchange_name(r.recipient_id),'event_title',e.title,
    'status',case when r.status in ('pending_recipient','pending_admin') and not volunteer_private.exchange_current(r) then 'stale' else r.status end,
    'source',jsonb_build_object('post',s.post,'starts_at',s.starts_at,'ends_at',s.ends_at),
    'target',case when t.id is null then null else jsonb_build_object('post',t.post,'starts_at',t.starts_at,'ends_at',t.ends_at) end,'created_at',r.created_at)
  from volunteer_private.shifts s join volunteer_private.events e on e.id=r.event_id and e.club_id=r.club_id left join volunteer_private.shifts t on t.id=r.target_shift_id where s.id=r.source_shift_id;
$$;

create function volunteer_private.my_exchanges()
returns jsonb language sql stable security definer set search_path='' as $$
  select coalesce(jsonb_agg(volunteer_private.exchange_data(r) order by r.created_at desc),'[]'::jsonb)
  from volunteer_private.exchange_requests r where auth.uid() in (r.requester_id,r.recipient_id) and volunteer_private.is_current_volunteer(r.club_id,r.event_id,auth.uid());
$$;

create function volunteer_private.admin_exchanges(target_club_id uuid,target_event_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  perform volunteer_private.require_admin(target_club_id);
  if not exists(select 1 from volunteer_private.events e where e.club_id=target_club_id and e.id=target_event_id and e.tournament_id is not null) then raise exception 'Tournoi non autorisé' using errcode='42501'; end if;
  return coalesce((select jsonb_agg(volunteer_private.exchange_data(r) order by r.created_at desc) from volunteer_private.exchange_requests r where r.club_id=target_club_id and r.event_id=target_event_id),'[]'::jsonb);
end;
$$;

create function volunteer_private.reply_exchange(request_id uuid,accept boolean)
returns void language plpgsql security definer set search_path='' as $$
declare r volunteer_private.exchange_requests;
begin
  select * into r from volunteer_private.exchange_requests where id=request_id and recipient_id=auth.uid() for update;
  if r.id is null or r.status<>'pending_recipient' or accept is null or not volunteer_private.is_current_volunteer(r.club_id,r.event_id,auth.uid()) then raise exception 'Proposition non autorisée' using errcode='42501'; end if;
  if accept and not volunteer_private.exchange_current(r) then raise exception 'Proposition périmée' using errcode='22023'; end if;
  update volunteer_private.exchange_requests set status=case when accept then 'pending_admin' else 'declined' end,answered_at=now() where id=r.id;
end;
$$;

create function volunteer_private.cancel_exchange(request_id uuid)
returns void language plpgsql security definer set search_path='' as $$
begin
  update volunteer_private.exchange_requests r set status='cancelled',decided_at=now() where r.id=request_id and auth.uid()=r.requester_id and r.status in ('pending_recipient','pending_admin') and volunteer_private.is_current_volunteer(r.club_id,r.event_id,auth.uid());
  if not found then raise exception 'Proposition non autorisée' using errcode='42501'; end if;
end;
$$;

create function volunteer_private.decide_exchange(target_club_id uuid,request_id uuid,approve boolean)
returns void language plpgsql security definer set search_path='' as $$
declare r volunteer_private.exchange_requests; person uuid; prior_plan jsonb;
begin
  perform volunteer_private.require_admin(target_club_id);
  select * into r from volunteer_private.exchange_requests where id=request_id and club_id=target_club_id;
  if r.id is null then raise exception 'Proposition non autorisée' using errcode='42501'; end if;
  perform 1 from volunteer_private.events where id=r.event_id and club_id=r.club_id for update;
  select * into r from volunteer_private.exchange_requests where id=request_id and club_id=target_club_id for update;
  if r.id is null or r.status<>'pending_admin' or approve is null then raise exception 'Accord du bénévole requis' using errcode='42501'; end if;
  if approve then
    for person in select unnest(array[r.requester_id,r.recipient_id]) order by 1 loop
      perform pg_advisory_xact_lock(hashtextextended(person::text,717));
    end loop;
    perform 1 from volunteer_private.availability_campaigns where club_id=r.club_id and event_id=r.event_id for update;
    perform 1 from volunteer_private.access_grants g where g.club_id=r.club_id and g.profile_id in (r.requester_id,r.recipient_id) order by g.id for update;
    if not volunteer_private.exchange_current(r) then raise exception 'Proposition périmée : disponibilité, habilitation ou planning modifié' using errcode='22023'; end if;
    prior_plan:=volunteer_private.future_mission_signatures(r.club_id,r.event_id);
    update volunteer_private.assignments a set revoked_at=now() where (a.shift_id=r.source_shift_id and a.profile_id=r.requester_id) or (a.shift_id=r.target_shift_id and a.profile_id=r.recipient_id);
    perform volunteer_private.assign_shift_core(r.club_id,r.source_shift_id,r.recipient_id);
    if r.target_shift_id is not null then perform volunteer_private.assign_shift_core(r.club_id,r.target_shift_id,r.requester_id); end if;
    perform volunteer_private.queue_plan_changes(r.club_id,r.event_id,prior_plan,volunteer_private.future_mission_signatures(r.club_id,r.event_id));
  end if;
  update volunteer_private.exchange_requests set status=case when approve then 'approved' else 'declined' end,decided_at=now(),decided_by=auth.uid() where id=r.id;
end;
$$;

create function public.my_volunteer_exchange_options(source_id uuid) returns jsonb language sql security invoker set search_path='' as $$ select volunteer_private.exchange_options(source_id) $$;
create function public.request_volunteer_exchange(source_id uuid,recipient uuid,target_id uuid) returns uuid language sql security invoker set search_path='' as $$ select volunteer_private.create_exchange(source_id,recipient,target_id) $$;
create function public.my_volunteer_exchanges() returns jsonb language sql security invoker set search_path='' as $$ select volunteer_private.my_exchanges() $$;
create function public.admin_volunteer_exchanges(target_club_id uuid,target_event_id uuid) returns jsonb language sql security invoker set search_path='' as $$ select volunteer_private.admin_exchanges(target_club_id,target_event_id) $$;
create function public.reply_volunteer_exchange(request_id uuid,accept boolean) returns void language sql security invoker set search_path='' as $$ select volunteer_private.reply_exchange(request_id,accept) $$;
create function public.cancel_volunteer_exchange(request_id uuid) returns void language sql security invoker set search_path='' as $$ select volunteer_private.cancel_exchange(request_id) $$;
create function public.admin_decide_volunteer_exchange(target_club_id uuid,request_id uuid,approve boolean) returns void language sql security invoker set search_path='' as $$ select volunteer_private.decide_exchange(target_club_id,request_id,approve) $$;
revoke all on function public.my_volunteer_exchange_options(uuid),volunteer_private.exchange_options(uuid) from public,anon,authenticated;
grant execute on function public.my_volunteer_exchange_options(uuid),volunteer_private.exchange_options(uuid) to authenticated;
revoke all on function public.request_volunteer_exchange(uuid,uuid,uuid),volunteer_private.create_exchange(uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function public.request_volunteer_exchange(uuid,uuid,uuid),volunteer_private.create_exchange(uuid,uuid,uuid) to authenticated;
revoke all on function public.my_volunteer_exchanges(),volunteer_private.my_exchanges() from public,anon,authenticated;
grant execute on function public.my_volunteer_exchanges(),volunteer_private.my_exchanges() to authenticated;
revoke all on function public.admin_volunteer_exchanges(uuid,uuid),volunteer_private.admin_exchanges(uuid,uuid) from public,anon,authenticated;
grant execute on function public.admin_volunteer_exchanges(uuid,uuid),volunteer_private.admin_exchanges(uuid,uuid) to authenticated;
revoke all on function public.reply_volunteer_exchange(uuid,boolean),volunteer_private.reply_exchange(uuid,boolean) from public,anon,authenticated;
grant execute on function public.reply_volunteer_exchange(uuid,boolean),volunteer_private.reply_exchange(uuid,boolean) to authenticated;
revoke all on function public.cancel_volunteer_exchange(uuid),volunteer_private.cancel_exchange(uuid) from public,anon,authenticated;
grant execute on function public.cancel_volunteer_exchange(uuid),volunteer_private.cancel_exchange(uuid) to authenticated;
revoke all on function public.admin_decide_volunteer_exchange(uuid,uuid,boolean),volunteer_private.decide_exchange(uuid,uuid,boolean) from public,anon,authenticated;
grant execute on function public.admin_decide_volunteer_exchange(uuid,uuid,boolean),volunteer_private.decide_exchange(uuid,uuid,boolean) to authenticated;
revoke all on function volunteer_private.exchange_shift_current(volunteer_private.shifts),volunteer_private.can_take_exchange(uuid,volunteer_private.shifts,uuid),volunteer_private.exchange_current(volunteer_private.exchange_requests),volunteer_private.has_applied_exchanges(uuid,uuid),volunteer_private.exchange_name(uuid),volunteer_private.exchange_data(volunteer_private.exchange_requests) from public,anon,authenticated;
