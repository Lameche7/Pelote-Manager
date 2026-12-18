-- Tournament planning draft: only the published calendar is authoritative.
-- No draft team is exposed to volunteers and this RPC cannot change a match.
create function volunteer_private.tournament_sessions(target_club_id uuid,target_event_id uuid)
returns table(starts_at timestamptz,ends_at timestamptz,match_count bigint)
language sql stable security invoker set search_path = '' as $$
  with matches as (
    select distinct m.id,e.starts_at,e.ends_at
    from volunteer_private.events v
    join public.tournaments t on t.id=v.tournament_id and t.club_id=v.club_id
    join public.tournament_matches m on m.tournament_id=t.id
    join public.tournament_match_events l on l.match_id=m.id
    join public.events e on e.id=l.event_id and e.club_id=t.club_id
    join public.event_resources er on er.event_id=e.id
    join public.reservable_resources r on r.id=er.resource_id and r.club_id=t.club_id
    join public.calendar_occupations o on o.id=er.calendar_occupation_id and o.resource_id=r.id
    where v.club_id=target_club_id and v.id=target_event_id
      and t.status not in ('archived','cancelled')
      and e.publication_status='published' and e.archived_at is null and o.cancelled_at is null
      and e.starts_at=o.starts_at and e.ends_at=o.ends_at and e.ends_at>e.starts_at
  ), ordered as (
    select *, max(m.ends_at) over(partition by (m.starts_at at time zone 'Europe/Paris')::date order by m.starts_at,m.ends_at,m.id rows between unbounded preceding and 1 preceding) as prior_end
    from matches m
  ), islands as (
    select *,sum(case when prior_end is null or starts_at>prior_end then 1 else 0 end) over(partition by (starts_at at time zone 'Europe/Paris')::date order by starts_at,ends_at,id) as grp from ordered
  )
  select min(i.starts_at),max(i.ends_at),count(*) from islands i group by (i.starts_at at time zone 'Europe/Paris')::date,i.grp order by min(i.starts_at);
$$;

create table volunteer_private.team_drafts (
  club_id uuid not null,
  event_id uuid not null,
  revision uuid not null default gen_random_uuid(),
  payload jsonb not null,
  updated_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now(),
  primary key(club_id,event_id),
  foreign key(club_id,event_id) references volunteer_private.events(club_id,id) on delete cascade
);
alter table volunteer_private.team_drafts enable row level security;
revoke all on volunteer_private.team_drafts from public,anon,authenticated;

create function volunteer_private.read_team_draft(target_club_id uuid,target_event_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare d volunteer_private.team_drafts;
begin
  perform volunteer_private.require_admin(target_club_id);
  if not exists(select 1 from volunteer_private.events where club_id=target_club_id and id=target_event_id and tournament_id is not null) then
    raise exception 'Tournoi non autorisé' using errcode='42501'; end if;
  select * into d from volunteer_private.team_drafts where club_id=target_club_id and event_id=target_event_id;
  return jsonb_build_object('draft',d.payload,'revision',d.revision,'sessions',coalesce((select jsonb_agg(to_jsonb(s) order by s.starts_at) from volunteer_private.tournament_sessions(target_club_id,target_event_id) s),'[]'::jsonb));
end;
$$;

-- All input is revalidated server-side and kept private. The optimistic revision
-- avoids one administrator silently overwriting someone else's manual teams.
create function volunteer_private.save_team_draft(target_club_id uuid,target_event_id uuid,expected_revision uuid,draft jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare current_revision uuid; new_revision uuid; team jsonb; member jsonb; need jsonb; role_name text; profile uuid; target_count integer;
begin
  perform volunteer_private.require_admin(target_club_id);
  perform 1 from volunteer_private.events where club_id=target_club_id and id=target_event_id and tournament_id is not null and ends_on >= (now() at time zone 'Europe/Paris')::date for update;
  if not found then raise exception 'Tournoi non autorisé ou terminé' using errcode='42501'; end if;
  select revision into current_revision from volunteer_private.team_drafts where club_id=target_club_id and event_id=target_event_id;
  if current_revision is distinct from expected_revision then raise exception 'Brouillon modifié : rechargez le planning' using errcode='40001'; end if;
  if draft is null or pg_column_size(draft)>500000 or jsonb_typeof(draft) is distinct from 'object'
    or jsonb_typeof(draft->'targetCount') is distinct from 'number' or jsonb_typeof(draft->'needs') is distinct from 'array' or jsonb_typeof(draft->'teams') is distinct from 'array' then raise exception 'Brouillon invalide' using errcode='22023'; end if;
  if (draft->>'targetCount') !~ '^[0-9]{1,3}$' then raise exception 'Nombre d’équipes invalide' using errcode='22023'; end if;
  target_count := (draft->>'targetCount')::integer;
  if target_count not between 1 and 100 or jsonb_array_length(draft->'teams')>target_count or jsonb_array_length(draft->'needs') not between 1 and 20 then raise exception 'Nombre d’équipes ou de postes invalide' using errcode='22023'; end if;
  for need in select value from jsonb_array_elements(draft->'needs') loop
    if jsonb_typeof(need->'post') is distinct from 'string' or length(btrim(need->>'post')) not between 1 and 60 or jsonb_typeof(need->'count') is distinct from 'number' or (need->>'count') !~ '^[0-9]{1,2}$' or (need->>'count')::integer not between 1 and 50 then raise exception 'Besoin invalide' using errcode='22023'; end if;
  end loop;
  if (select count(distinct lower(btrim(n->>'post'))) from jsonb_array_elements(draft->'needs') n)<>jsonb_array_length(draft->'needs') then raise exception 'Postes en double' using errcode='22023'; end if;
  for team in select value from jsonb_array_elements(draft->'teams') loop
    if jsonb_typeof(team->'id') is distinct from 'string' or length(team->>'id') not between 1 and 100 or jsonb_typeof(team->'name') is distinct from 'string' or length(btrim(team->>'name')) not between 1 and 120 or jsonb_typeof(team->'manual') is distinct from 'boolean' or jsonb_typeof(team->'members') is distinct from 'array' then raise exception 'Équipe invalide' using errcode='22023'; end if;
    if jsonb_array_length(team->'members')>100 or (select count(distinct m->>'profileId') from jsonb_array_elements(team->'members') m)<>jsonb_array_length(team->'members') then raise exception 'Bénévoles en double dans une équipe' using errcode='22023'; end if;
    for member in select value from jsonb_array_elements(team->'members') loop
      role_name := lower(btrim(member->>'post')); profile := (member->>'profileId')::uuid;
      if profile is null or role_name is null or not exists(select 1 from jsonb_array_elements(draft->'needs') n where lower(btrim(n->>'post'))=role_name) or not exists (
        select 1 from volunteer_private.access_grants g where g.club_id=target_club_id and g.profile_id=profile and g.revoked_at is null and (g.event_id is null or g.event_id=target_event_id) and exists(select 1 from unnest(g.posts) p where lower(btrim(p))=role_name)
      ) then raise exception 'Compte ou poste non habilité' using errcode='42501'; end if;
    end loop;
  end loop;
  if (select count(distinct t->>'id') from jsonb_array_elements(draft->'teams') t)<>jsonb_array_length(draft->'teams') then raise exception 'Identifiant d’équipe en double' using errcode='22023'; end if;
  insert into volunteer_private.team_drafts(club_id,event_id,payload,updated_by) values(target_club_id,target_event_id,draft,auth.uid())
    on conflict(club_id,event_id) do update set payload=excluded.payload,revision=gen_random_uuid(),updated_by=auth.uid(),updated_at=now() returning revision into new_revision;
  return new_revision;
end;
$$;

create function public.admin_volunteer_team_draft(target_club_id uuid,target_event_id uuid)
returns jsonb language sql stable security invoker set search_path = '' as $$ select volunteer_private.read_team_draft(target_club_id,target_event_id) $$;
create function public.admin_save_volunteer_team_draft(target_club_id uuid,target_event_id uuid,expected_revision uuid,draft jsonb)
returns uuid language sql security invoker set search_path = '' as $$ select volunteer_private.save_team_draft(target_club_id,target_event_id,expected_revision,draft) $$;
revoke all on function volunteer_private.tournament_sessions(uuid,uuid),volunteer_private.read_team_draft(uuid,uuid),volunteer_private.save_team_draft(uuid,uuid,uuid,jsonb),public.admin_volunteer_team_draft(uuid,uuid),public.admin_save_volunteer_team_draft(uuid,uuid,uuid,jsonb) from public,anon,authenticated;
grant execute on function volunteer_private.read_team_draft(uuid,uuid),volunteer_private.save_team_draft(uuid,uuid,uuid,jsonb),public.admin_volunteer_team_draft(uuid,uuid),public.admin_save_volunteer_team_draft(uuid,uuid,uuid,jsonb) to authenticated;
