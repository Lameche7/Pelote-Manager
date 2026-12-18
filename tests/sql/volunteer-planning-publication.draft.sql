-- A tournament publication is a new revision of future missions only. Existing
-- independent-event shifts and already started missions are not rewritten.
alter table volunteer_private.shifts add column team_name text, add column published_at timestamptz;

-- Keep the core assignment machinery private. The old manual RPC cannot be
-- used to bypass availability and sport checks on a tournament publication.
alter function volunteer_private.assign_shift(uuid,uuid,uuid) rename to assign_shift_core;
revoke all on function volunteer_private.assign_shift_core(uuid,uuid,uuid) from public,anon,authenticated;
create function volunteer_private.assign_shift(target_club_id uuid,target_shift_id uuid,target_profile_id uuid)
returns void language plpgsql security definer set search_path='' as $$
begin
  perform volunteer_private.require_admin(target_club_id);
  if exists(select 1 from volunteer_private.shifts s join volunteer_private.events e on e.id=s.event_id and e.club_id=s.club_id where s.club_id=target_club_id and s.id=target_shift_id and e.tournament_id is not null) then raise exception 'Modifiez le brouillon puis republiez le tournoi' using errcode='22023'; end if;
  perform volunteer_private.assign_shift_core(target_club_id,target_shift_id,target_profile_id);
end;
$$;
revoke all on function volunteer_private.assign_shift(uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function volunteer_private.assign_shift(uuid,uuid,uuid) to authenticated;
create or replace function public.admin_assign_volunteer_shift(target_club_id uuid,target_shift_id uuid,target_profile_id uuid)
returns void language sql security invoker set search_path='' as $$ select volunteer_private.assign_shift(target_club_id,target_shift_id,target_profile_id) $$;


create function volunteer_private.tournament_mission_review(a volunteer_private.assignments,s volunteer_private.shifts)
returns boolean language sql stable security invoker set search_path='' as $$
  select s.published_at is not null and s.ends_at>now() and (
    not exists(select 1 from volunteer_private.tournament_sessions(s.club_id,s.event_id) w where w.starts_at=s.starts_at and w.ends_at=s.ends_at)
    or not exists(select 1 from volunteer_private.availability_responses r where r.club_id=s.club_id and r.event_id=s.event_id and r.profile_id=a.profile_id and r.starts_at=s.starts_at and r.ends_at=s.ends_at and r.available and volunteer_private.response_valid(r))
    or cardinality(volunteer_private.busy_sources(a.profile_id,s.starts_at,s.ends_at,s.event_id,s.id))>0
  );
$$;

create function volunteer_private.publish_team_plan(target_club_id uuid,target_event_id uuid,expected_revision uuid,rotation jsonb,replace_exchanges boolean default false)
returns integer language plpgsql security definer set search_path='' as $$
declare d volunteer_private.team_drafts; c volunteer_private.availability_campaigns; item jsonb; team jsonb; need jsonb; member jsonb; person uuid; starts timestamptz; ends timestamptz; post_count int; shift_id uuid; published_count int:=0; prior_plan jsonb;
begin
  perform volunteer_private.require_admin(target_club_id);
  perform 1 from volunteer_private.events where club_id=target_club_id and id=target_event_id and tournament_id is not null and ends_on >= (now() at time zone 'Europe/Paris')::date for update;
  if not found then raise exception 'Tournoi non autorisé ou terminé' using errcode='42501'; end if;
  if volunteer_private.event_linked_referee_count(target_club_id,target_event_id)>0 then raise exception 'Retirez les arbitrages générés avant de republier les équipes' using errcode='22023'; end if;
  if volunteer_private.has_applied_exchanges(target_club_id,target_event_id) and not coalesce(replace_exchanges,false) then raise exception 'Des échanges validés seraient remplacés : confirmez leur remplacement' using errcode='22023'; end if;
  select * into c from volunteer_private.availability_campaigns where club_id=target_club_id and event_id=target_event_id for update;
  if c.event_id is null or volunteer_private.campaign_open(c) then raise exception 'Clôturez la saisie des disponibilités avant publication' using errcode='22023'; end if;
  select * into d from volunteer_private.team_drafts where club_id=target_club_id and event_id=target_event_id;
  if d.revision is null or d.revision is distinct from expected_revision then raise exception 'Brouillon modifié : rechargez puis enregistrez les équipes' using errcode='40001'; end if;
  if rotation is null or jsonb_typeof(rotation) is distinct from 'array' or jsonb_array_length(rotation) not between 1 and 1000 or pg_column_size(rotation)>500000 then raise exception 'Rotation invalide' using errcode='22023'; end if;
  if (select count(*) from volunteer_private.tournament_sessions(target_club_id,target_event_id) w where w.starts_at>now())<>jsonb_array_length(rotation) then raise exception 'Toutes les permanences à venir doivent être couvertes' using errcode='22023'; end if;
  if (select count(distinct ((r->>'starts_at')::timestamptz,(r->>'ends_at')::timestamptz)) from jsonb_array_elements(rotation) r)<>jsonb_array_length(rotation) then raise exception 'Permanence en double' using errcode='22023'; end if;
  -- Profile locks shared with manual assignments, in a deterministic order.
  for person in select distinct (m->>'profileId')::uuid from jsonb_array_elements(d.payload->'teams') t cross join lateral jsonb_array_elements(t->'members') m order by 1 loop
    perform pg_advisory_xact_lock(hashtextextended(person::text,717));
  end loop;
  -- Lock all referenced current grants and the matching profile responses before writing.
  perform 1 from volunteer_private.access_grants g where g.club_id=target_club_id and (g.event_id is null or g.event_id=target_event_id) order by g.id for update;
  prior_plan:=volunteer_private.future_mission_signatures(target_club_id,target_event_id);
  -- Future old missions can be replaced; the transaction rolls them back if any
  -- current check fails. Other events are never changed.
  update volunteer_private.shifts set cancelled_at=now() where club_id=target_club_id and event_id=target_event_id and starts_at>now() and cancelled_at is null;
  for item in select value from jsonb_array_elements(rotation) loop
    starts:=(item->>'starts_at')::timestamptz; ends:=(item->>'ends_at')::timestamptz;
    if starts is null or ends is null or starts<=now() or not exists(select 1 from volunteer_private.tournament_sessions(target_club_id,target_event_id) w where w.starts_at=starts and w.ends_at=ends) then raise exception 'Calendrier modifié : actualisez la proposition' using errcode='22023'; end if;
    select t into team from jsonb_array_elements(d.payload->'teams') t where t->>'id'=item->>'team_id';
    if team is null then raise exception 'Équipe non enregistrée' using errcode='22023'; end if;
    for member in select value from jsonb_array_elements(team->'members') loop
      person:=(member->>'profileId')::uuid;
      if not exists(select 1 from volunteer_private.availability_responses r where r.club_id=target_club_id and r.event_id=target_event_id and r.profile_id=person and r.starts_at=starts and r.ends_at=ends and r.available and volunteer_private.response_valid(r)) then raise exception 'Disponibilité non confirmée pour une permanence' using errcode='23514'; end if;
      if cardinality(volunteer_private.busy_sources(person,starts,ends,target_event_id))>0 then raise exception 'Conflit sportif ou autre mission : actualisez la proposition' using errcode='23514'; end if;
    end loop;
    for need in select value from jsonb_array_elements(d.payload->'needs') loop
      select count(*) into post_count from jsonb_array_elements(team->'members') m where lower(btrim(m->>'post'))=lower(btrim(need->>'post'));
      if post_count<(need->>'count')::int or post_count>50 then raise exception 'Équipe incomplète ou effectif invalide' using errcode='23514'; end if;
      insert into volunteer_private.shifts(club_id,event_id,post,starts_at,ends_at,required_count,created_by,team_name,published_at) values(target_club_id,target_event_id,need->>'post',starts,ends,post_count,auth.uid(),team->>'name',now()) returning id into shift_id;
      for member in select value from jsonb_array_elements(team->'members') m where lower(btrim(m->>'post'))=lower(btrim(need->>'post')) loop
        perform volunteer_private.assign_shift_core(target_club_id,shift_id,(member->>'profileId')::uuid);
      end loop;
    end loop;
    published_count:=published_count+1;
  end loop;
  perform volunteer_private.queue_plan_changes(target_club_id,target_event_id,prior_plan,volunteer_private.future_mission_signatures(target_club_id,target_event_id));
  return published_count;
end;
$$;

create function volunteer_private.published_team_status(target_club_id uuid,target_event_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  perform volunteer_private.require_admin(target_club_id);
  if not exists(select 1 from volunteer_private.events where club_id=target_club_id and id=target_event_id and tournament_id is not null) then raise exception 'Tournoi non autorisé' using errcode='42501'; end if;
  return jsonb_build_object('has_confirmed_exchanges',volunteer_private.has_applied_exchanges(target_club_id,target_event_id),'published_at',(select max(s.published_at) from volunteer_private.shifts s where s.club_id=target_club_id and s.event_id=target_event_id and s.cancelled_at is null),
    'sessions',coalesce((select jsonb_agg(to_jsonb(w) order by w.starts_at) from (
      select s.starts_at,s.ends_at,s.team_name,
      coalesce(jsonb_agg(jsonb_build_object('profile_id',a.profile_id,'name',volunteer_private.exchange_name(a.profile_id),'post',s.post) order by s.post,a.profile_id) filter (where a.profile_id is not null and volunteer_private.valid_assignment(a,s)),'[]'::jsonb) as members,
      bool_or(a.profile_id is null or not volunteer_private.valid_assignment(a,s) or volunteer_private.tournament_mission_review(a,s) or (select count(*) from volunteer_private.assignments actual where actual.shift_id=s.id and actual.club_id=s.club_id and volunteer_private.valid_assignment(actual,s))<s.required_count) as needs_review
      from volunteer_private.shifts s left join volunteer_private.assignments a on a.shift_id=s.id and a.club_id=s.club_id and a.revoked_at is null
      where s.club_id=target_club_id and s.event_id=target_event_id and s.cancelled_at is null and s.published_at is not null and s.ends_at>now()
      group by s.starts_at,s.ends_at,s.team_name
    ) w),'[]'::jsonb));
end;
$$;

create or replace function volunteer_private.my_missions()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'club_name',c.name,'event_title',e.title,
    'post',s.post,'starts_at',s.starts_at,'ends_at',s.ends_at,'team_name',s.team_name,'official_referee_count',volunteer_private.linked_referee_count(s.id,a.profile_id),'can_exchange',s.published_at is not null and s.starts_at>now() and volunteer_private.linked_referee_count(s.id,a.profile_id)=0,'needs_review',volunteer_private.tournament_mission_review(a,s)) order by s.starts_at),'[]'::jsonb)
    from volunteer_private.assignments a join volunteer_private.shifts s on s.id=a.shift_id and s.club_id=a.club_id
    join volunteer_private.events e on e.id=s.event_id and e.club_id=s.club_id join public.clubs c on c.id=s.club_id
    where auth.uid() is not null and a.profile_id=auth.uid() and volunteer_private.valid_assignment(a,s)
      and e.ends_on >= (now() at time zone 'Europe/Paris')::date;
$$;

create function public.admin_publish_volunteer_team_plan(target_club_id uuid,target_event_id uuid,expected_revision uuid,rotation jsonb,replace_exchanges boolean default false)
returns integer language sql security invoker set search_path='' as $$ select volunteer_private.publish_team_plan(target_club_id,target_event_id,expected_revision,rotation,replace_exchanges) $$;
create function public.admin_published_volunteer_team_status(target_club_id uuid,target_event_id uuid)
returns jsonb language sql stable security invoker set search_path='' as $$ select volunteer_private.published_team_status(target_club_id,target_event_id) $$;
revoke all on function volunteer_private.tournament_mission_review(volunteer_private.assignments,volunteer_private.shifts),volunteer_private.publish_team_plan(uuid,uuid,uuid,jsonb,boolean),volunteer_private.published_team_status(uuid,uuid),public.admin_publish_volunteer_team_plan(uuid,uuid,uuid,jsonb,boolean),public.admin_published_volunteer_team_status(uuid,uuid) from public,anon,authenticated;
grant execute on function volunteer_private.publish_team_plan(uuid,uuid,uuid,jsonb,boolean),volunteer_private.published_team_status(uuid,uuid),public.admin_publish_volunteer_team_plan(uuid,uuid,uuid,jsonb,boolean),public.admin_published_volunteer_team_status(uuid,uuid) to authenticated;
