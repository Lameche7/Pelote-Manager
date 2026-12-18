-- Draft: apply after volunteer-access.draft.sql, isolated database only.
create table volunteer_private.shifts (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null,
  event_id uuid not null,
  post text not null check (length(btrim(post)) between 1 and 60),
  starts_at timestamp with time zone not null,
  ends_at timestamp with time zone not null check (ends_at > starts_at),
  required_count integer not null check (required_count between 1 and 50),
  created_by uuid references public.profiles(id) on delete set null,
  cancelled_at timestamptz,
  foreign key (club_id,event_id) references volunteer_private.events(club_id,id) on delete cascade,
  unique (club_id,id)
);
create table volunteer_private.assignments (
  club_id uuid not null,
  shift_id uuid not null,
  profile_id uuid not null references public.profiles(id) on delete cascade,
  grant_id uuid not null references volunteer_private.access_grants(id) on delete cascade,
  grant_version uuid not null,
  assigned_by uuid references public.profiles(id) on delete set null,
  assigned_at timestamptz not null default now(),
  assignment_version uuid not null default gen_random_uuid(),
  revoked_at timestamptz,
  foreign key (club_id,shift_id) references volunteer_private.shifts(club_id,id) on delete cascade,
  primary key (shift_id,profile_id)
);
create index volunteer_shift_event_idx on volunteer_private.shifts(club_id,event_id,starts_at);
create index volunteer_assignment_profile_idx on volunteer_private.assignments(profile_id) where revoked_at is null;
alter table volunteer_private.shifts enable row level security;
alter table volunteer_private.assignments enable row level security;
revoke all on volunteer_private.shifts,volunteer_private.assignments from public,anon,authenticated;

-- A changed or withdrawn grant invalidates that assignment until an administrator
-- explicitly reassigns it; reactivating a grant never resurrects old assignments.
create function volunteer_private.valid_assignment(a volunteer_private.assignments, s volunteer_private.shifts)
returns boolean language sql stable security invoker set search_path = '' as $$
  select a.revoked_at is null and s.cancelled_at is null and exists (
    select 1 from volunteer_private.access_grants g
    where g.id=a.grant_id and g.grant_version=a.grant_version and g.revoked_at is null
      and g.profile_id=a.profile_id and g.club_id=s.club_id
      and (g.event_id is null or g.event_id=s.event_id)
      and exists(select 1 from unnest(g.posts) p where lower(btrim(p))=lower(btrim(s.post)))
  );
$$;

create function volunteer_private.create_shift(target_club_id uuid,target_event_id uuid,post_name text,local_start timestamp,local_end timestamp,needed integer)
returns uuid language plpgsql security definer set search_path = '' as $$
declare e volunteer_private.events; new_id uuid;
begin
  perform volunteer_private.require_admin(target_club_id);
  select * into e from volunteer_private.events where club_id=target_club_id and id=target_event_id;
  if e.id is null then raise exception 'Manifestation non autorisée' using errcode='42501'; end if;
  if e.tournament_id is not null then raise exception 'Utilisez le calendrier publié du tournoi' using errcode='22023'; end if;
  if post_name is null or length(btrim(post_name)) not between 1 and 60 or needed is null or needed not between 1 and 50
    or local_start is null or local_end is null or local_end<=local_start or local_start::date<e.starts_on
    or local_end>(e.ends_on+1)::timestamp or (local_end at time zone 'Europe/Paris')<=now()
    or ((local_start at time zone 'Europe/Paris') at time zone 'Europe/Paris')<>local_start
    or ((local_end at time zone 'Europe/Paris') at time zone 'Europe/Paris')<>local_end then
    raise exception 'Créneau invalide ou hors manifestation' using errcode='22023'; end if;
  insert into volunteer_private.shifts(club_id,event_id,post,starts_at,ends_at,required_count,created_by)
    values(target_club_id,target_event_id,btrim(post_name),local_start at time zone 'Europe/Paris',local_end at time zone 'Europe/Paris',needed,auth.uid()) returning id into new_id;
  return new_id;
end;
$$;

create function volunteer_private.assign_shift(target_club_id uuid,target_shift_id uuid,target_profile_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare s volunteer_private.shifts; g volunteer_private.access_grants;
begin
  perform volunteer_private.require_admin(target_club_id);
  if target_profile_id is null then raise exception 'Compte requis' using errcode='22023'; end if;
  -- Serialize assignments for the same person even across clubs, then protect capacity.
  perform pg_advisory_xact_lock(hashtextextended(target_profile_id::text, 717));
  select * into s from volunteer_private.shifts where club_id=target_club_id and id=target_shift_id for update;
  if s.id is null or s.cancelled_at is not null then raise exception 'Créneau non autorisé' using errcode='42501'; end if;
  if s.ends_at<=now() then raise exception 'Créneau terminé' using errcode='22023'; end if;
  select grant_row.* into g from volunteer_private.access_grants grant_row
    where grant_row.club_id=target_club_id and grant_row.profile_id=target_profile_id and grant_row.revoked_at is null
      and (grant_row.event_id is null or grant_row.event_id=s.event_id)
      and exists(select 1 from unnest(grant_row.posts) p where lower(btrim(p))=lower(btrim(s.post)))
    order by grant_row.event_id nulls last,grant_row.id limit 1 for update;
  if g.id is null then raise exception 'Bénévole non habilité pour ce poste' using errcode='42501'; end if;
  if exists(select 1 from volunteer_private.assignments a where a.shift_id=s.id and a.profile_id=target_profile_id and volunteer_private.valid_assignment(a,s)) then return; end if;
  if (select count(*) from volunteer_private.assignments a where a.shift_id=s.id and volunteer_private.valid_assignment(a,s))>=s.required_count then
    raise exception 'Créneau complet' using errcode='23514'; end if;
  if exists(select 1 from volunteer_private.assignments a join volunteer_private.shifts other on other.id=a.shift_id and other.club_id=a.club_id
    where a.profile_id=target_profile_id and other.id<>s.id and volunteer_private.valid_assignment(a,other)
      and other.starts_at<s.ends_at and other.ends_at>s.starts_at) then
    raise exception 'Ce bénévole est déjà affecté pendant ce créneau' using errcode='23514'; end if;
  insert into volunteer_private.assignments(club_id,shift_id,profile_id,grant_id,grant_version,assigned_by)
    values(target_club_id,s.id,target_profile_id,g.id,g.grant_version,auth.uid())
    on conflict(shift_id,profile_id) do update set grant_id=excluded.grant_id,grant_version=excluded.grant_version,assigned_by=auth.uid(),assigned_at=now(),assignment_version=gen_random_uuid(),revoked_at=null;
end;
$$;

create function volunteer_private.remove_assignment(target_club_id uuid,target_shift_id uuid,target_profile_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform volunteer_private.require_admin(target_club_id);
  if exists(select 1 from volunteer_private.shifts s join volunteer_private.events e on e.club_id=s.club_id and e.id=s.event_id where s.club_id=target_club_id and s.id=target_shift_id and e.tournament_id is not null) then raise exception 'Modifiez le brouillon puis republiez le tournoi' using errcode='22023'; end if;
  if target_profile_id is null then raise exception 'Compte requis' using errcode='22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended(target_profile_id::text, 717));
  update volunteer_private.assignments set revoked_at=coalesce(revoked_at,now())
    where club_id=target_club_id and shift_id=target_shift_id and profile_id=target_profile_id;
  if not found then raise exception 'Affectation non autorisée' using errcode='42501'; end if;
end;
$$;

create function volunteer_private.cancel_shift(target_club_id uuid,target_shift_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform volunteer_private.require_admin(target_club_id);
  if exists(select 1 from volunteer_private.shifts s join volunteer_private.events e on e.club_id=s.club_id and e.id=s.event_id where s.club_id=target_club_id and s.id=target_shift_id and e.tournament_id is not null) then raise exception 'Modifiez le brouillon puis republiez le tournoi' using errcode='22023'; end if;
  update volunteer_private.shifts set cancelled_at=coalesce(cancelled_at,now()) where club_id=target_club_id and id=target_shift_id;
  if not found then raise exception 'Créneau non autorisé' using errcode='42501'; end if;
end;
$$;

create function volunteer_private.admin_planning(target_club_id uuid,target_event_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform volunteer_private.require_admin(target_club_id);
  if not exists(select 1 from volunteer_private.events where club_id=target_club_id and id=target_event_id) then
    raise exception 'Manifestation non autorisée' using errcode='42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
    'id',s.id,'post',s.post,'starts_at',s.starts_at,'ends_at',s.ends_at,'required_count',s.required_count,
    'cancelled',s.cancelled_at is not null,
    'assignments',coalesce((select jsonb_agg(jsonb_build_object('profile_id',a.profile_id,
      'name',coalesce(nullif(btrim(concat_ws(' ',p.first_name,p.last_name)),''),nullif(p.display_name,''),'Bénévole'),
      'valid',volunteer_private.valid_assignment(a,s))) from volunteer_private.assignments a join public.profiles p on p.id=a.profile_id
      where a.club_id=s.club_id and a.shift_id=s.id and a.revoked_at is null),'[]'::jsonb)
  ) order by s.starts_at,s.post) from volunteer_private.shifts s where s.club_id=target_club_id and s.event_id=target_event_id),'[]'::jsonb);
end;
$$;

create function volunteer_private.my_missions()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'club_name',c.name,'event_title',e.title,
    'post',s.post,'starts_at',s.starts_at,'ends_at',s.ends_at) order by s.starts_at),'[]'::jsonb)
    from volunteer_private.assignments a join volunteer_private.shifts s on s.id=a.shift_id and s.club_id=a.club_id
    join volunteer_private.events e on e.id=s.event_id and e.club_id=s.club_id join public.clubs c on c.id=s.club_id
    where auth.uid() is not null and a.profile_id=auth.uid() and volunteer_private.valid_assignment(a,s)
      and e.ends_on >= (now() at time zone 'Europe/Paris')::date;
$$;

create function public.admin_create_volunteer_shift(target_club_id uuid,target_event_id uuid,post_name text,local_start timestamp,local_end timestamp,needed integer)
returns uuid language sql security invoker set search_path = '' as $$ select volunteer_private.create_shift(target_club_id,target_event_id,post_name,local_start,local_end,needed) $$;
create function public.admin_assign_volunteer_shift(target_club_id uuid,target_shift_id uuid,target_profile_id uuid)
returns void language sql security invoker set search_path = '' as $$ select volunteer_private.assign_shift(target_club_id,target_shift_id,target_profile_id) $$;
create function public.admin_remove_volunteer_assignment(target_club_id uuid,target_shift_id uuid,target_profile_id uuid)
returns void language sql security invoker set search_path = '' as $$ select volunteer_private.remove_assignment(target_club_id,target_shift_id,target_profile_id) $$;
create function public.admin_cancel_volunteer_shift(target_club_id uuid,target_shift_id uuid)
returns void language sql security invoker set search_path = '' as $$ select volunteer_private.cancel_shift(target_club_id,target_shift_id) $$;
create function public.admin_volunteer_planning(target_club_id uuid,target_event_id uuid)
returns jsonb language sql stable security invoker set search_path = '' as $$ select volunteer_private.admin_planning(target_club_id,target_event_id) $$;
create function public.my_volunteer_missions()
returns jsonb language sql stable security invoker set search_path = '' as $$ select volunteer_private.my_missions() $$;

revoke all on function volunteer_private.valid_assignment(volunteer_private.assignments,volunteer_private.shifts),volunteer_private.create_shift(uuid,uuid,text,timestamp,timestamp,integer),volunteer_private.assign_shift(uuid,uuid,uuid),volunteer_private.remove_assignment(uuid,uuid,uuid),volunteer_private.cancel_shift(uuid,uuid),volunteer_private.admin_planning(uuid,uuid),volunteer_private.my_missions() from public,anon,authenticated;
grant execute on function volunteer_private.create_shift(uuid,uuid,text,timestamp,timestamp,integer),volunteer_private.assign_shift(uuid,uuid,uuid),volunteer_private.remove_assignment(uuid,uuid,uuid),volunteer_private.cancel_shift(uuid,uuid),volunteer_private.admin_planning(uuid,uuid),volunteer_private.my_missions() to authenticated;
revoke all on function public.admin_create_volunteer_shift(uuid,uuid,text,timestamp,timestamp,integer),public.admin_assign_volunteer_shift(uuid,uuid,uuid),public.admin_remove_volunteer_assignment(uuid,uuid,uuid),public.admin_cancel_volunteer_shift(uuid,uuid),public.admin_volunteer_planning(uuid,uuid),public.my_volunteer_missions() from public,anon,authenticated;
grant execute on function public.admin_create_volunteer_shift(uuid,uuid,text,timestamp,timestamp,integer),public.admin_assign_volunteer_shift(uuid,uuid,uuid),public.admin_remove_volunteer_assignment(uuid,uuid,uuid),public.admin_cancel_volunteer_shift(uuid,uuid),public.admin_volunteer_planning(uuid,uuid),public.my_volunteer_missions() to authenticated;
