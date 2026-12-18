-- Draft for an isolated PostgreSQL fixture. Do not install on production yet.
-- No changes to profiles.role, club_memberships or existing refereeing rights.
create schema volunteer_private;
revoke all on schema volunteer_private from public, anon, authenticated;
grant usage on schema volunteer_private to authenticated;

create table volunteer_private.events (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references public.clubs(id) on delete cascade,
  tournament_id uuid references public.tournaments(id) on delete restrict,
  title text not null check (length(btrim(title)) between 1 and 120),
  starts_on date not null,
  ends_on date not null check (ends_on >= starts_on),
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  unique (club_id, id),
  unique (club_id, tournament_id)
);
create table volunteer_private.access_grants (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references public.clubs(id) on delete cascade,
  profile_id uuid not null references public.profiles(id) on delete cascade,
  event_id uuid,
  posts text[] not null default '{}',
  granted_by uuid references public.profiles(id) on delete set null,
  granted_at timestamptz not null default now(),
  grant_version uuid not null default gen_random_uuid(),
  revoked_at timestamptz,
  revoked_by uuid references public.profiles(id) on delete set null,
  foreign key (club_id, event_id) references volunteer_private.events(club_id, id) on delete cascade,
  unique nulls not distinct (club_id, profile_id, event_id)
);
create index volunteer_events_club_idx on volunteer_private.events(club_id, ends_on);
create index volunteer_access_profile_idx on volunteer_private.access_grants(profile_id, club_id) where revoked_at is null;
alter table volunteer_private.events enable row level security;
alter table volunteer_private.access_grants enable row level security;
revoke all on all tables in schema volunteer_private from public, anon, authenticated;

-- An explicitly delegated club settings manager, never a global account role.
create function volunteer_private.require_admin(target_club_id uuid)
returns void language plpgsql stable security invoker set search_path = '' as $$
begin
  if auth.uid() is null or target_club_id is null
     or not coalesce(public.my_club_has_permission(target_club_id, 'settings.manage'), false) then
    raise exception 'Accès administrateur requis pour ce club' using errcode = '42501';
  end if;
end;
$$;

create function volunteer_private.is_local_profile(target_club_id uuid, target_profile_id uuid)
returns boolean language sql stable security invoker set search_path = '' as $$
  select exists (
    select 1 from public.profiles p
      join public.club_members m on m.club_id = target_club_id
      and ((p.sport_player_id is not null and p.sport_player_id = m.sport_player_id) or p.member_id = m.id)
    where p.id = target_profile_id
  ) or exists (
    select 1 from public.club_memberships m
    where m.club_id = target_club_id and m.profile_id = target_profile_id
  );
$$;

-- A local administrator may list local accounts and their own designated roster,
-- not browse the global Pilotoki directory.
create function volunteer_private.admin_workspace(target_club_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform volunteer_private.require_admin(target_club_id);
  return jsonb_build_object(
    'candidates', coalesce((select jsonb_agg(jsonb_build_object(
      'id', p.id, 'name', coalesce(nullif(btrim(concat_ws(' ', p.first_name, p.last_name)), ''), nullif(p.display_name, ''), u.email), 'email', u.email
    ) order by p.last_name, p.first_name, u.email)
      from public.profiles p join auth.users u on u.id = p.id
      where u.email_confirmed_at is not null and u.email is not null
        and volunteer_private.is_local_profile(target_club_id, p.id)), '[]'::jsonb),
    'tournaments', coalesce((select jsonb_agg(jsonb_build_object(
      'id', t.id, 'name', t.name, 'starts_on', t.starts_on, 'ends_on', t.ends_on
    ) order by t.starts_on, t.name) from public.tournaments t
    where t.club_id = target_club_id and t.status not in ('archived', 'cancelled')), '[]'::jsonb),
    'events', coalesce((select jsonb_agg(jsonb_build_object(
      'id', e.id, 'title', e.title, 'starts_on', e.starts_on, 'ends_on', e.ends_on, 'tournament_id', e.tournament_id,
      'expired', e.ends_on < (now() at time zone 'Europe/Paris')::date
    ) order by e.starts_on, e.title) from volunteer_private.events e
    where e.club_id = target_club_id), '[]'::jsonb),
    'grants', coalesce((select jsonb_agg(jsonb_build_object(
      'id', g.id, 'profile_id', g.profile_id, 'name', coalesce(nullif(btrim(concat_ws(' ', p.first_name, p.last_name)), ''), nullif(p.display_name, ''), 'Bénévole'),
      'event_id', g.event_id, 'event_title', e.title, 'posts', g.posts,
      'active', g.revoked_at is null and (e.id is null or e.ends_on >= (now() at time zone 'Europe/Paris')::date)
    ) order by g.granted_at desc) from volunteer_private.access_grants g
    join public.profiles p on p.id = g.profile_id
    left join volunteer_private.events e on e.id = g.event_id and e.club_id = g.club_id
    where g.club_id = target_club_id), '[]'::jsonb)
  );
end;
$$;

create function volunteer_private.create_event(target_club_id uuid, target_tournament_id uuid, event_title text, from_date date, to_date date)
returns uuid language plpgsql security definer set search_path = '' as $$
declare new_id uuid;
begin
  perform volunteer_private.require_admin(target_club_id);
  if target_tournament_id is not null then
    select t.starts_on,t.ends_on into from_date,to_date from public.tournaments t
    where t.id=target_tournament_id and t.club_id=target_club_id and t.status not in ('archived','cancelled');
    if not found then raise exception 'Tournoi non autorisé' using errcode='42501'; end if;
  end if;
  if event_title is null or length(btrim(event_title)) not between 1 and 120
    or from_date is null or to_date is null or to_date < from_date
    or to_date < (now() at time zone 'Europe/Paris')::date then
    raise exception 'Dates ou intitulé invalides' using errcode = '22023';
  end if;
  insert into volunteer_private.events(club_id,tournament_id,title,starts_on,ends_on,created_by)
    values(target_club_id,target_tournament_id,btrim(event_title),from_date,to_date,auth.uid()) returning id into new_id;
  return new_id;
end;
$$;

-- Addition by known, verified auth email (exact match only) permits unlicensed
-- volunteers, without exposing a global search or trusting editable profile.email.
create function volunteer_private.set_grant(target_club_id uuid, target_profile_id uuid, target_email text, target_event_id uuid, allowed_posts text[])
returns uuid language plpgsql security definer set search_path = '' as $$
declare selected_profile uuid; new_id uuid; normalized_posts text[];
begin
  perform volunteer_private.require_admin(target_club_id);
  if (target_profile_id is null) = (target_email is null) then
    raise exception 'Sélectionnez un seul compte' using errcode = '22023';
  end if;
  if allowed_posts is null or cardinality(allowed_posts) not between 1 and 12 or exists (
    select 1 from unnest(allowed_posts) p where p is null or length(btrim(p)) not between 1 and 60
  ) then raise exception 'Postes invalides' using errcode = '22023'; end if;
  select array_agg(distinct btrim(p) order by btrim(p)) into normalized_posts from unnest(allowed_posts) p;
  if target_event_id is not null and not exists (
    select 1 from volunteer_private.events e where e.club_id = target_club_id and e.id = target_event_id
      and e.ends_on >= (now() at time zone 'Europe/Paris')::date
  ) then raise exception 'Manifestation non autorisée ou terminée' using errcode = '42501'; end if;
  if target_profile_id is not null then
    if not volunteer_private.is_local_profile(target_club_id, target_profile_id) and not exists (
      select 1 from volunteer_private.access_grants g where g.club_id = target_club_id and g.profile_id = target_profile_id
    ) then raise exception 'Compte non autorisé' using errcode = '42501'; end if;
    select p.id into selected_profile from public.profiles p join auth.users u on u.id = p.id
      where p.id = target_profile_id and u.email_confirmed_at is not null and u.email is not null;
  else
    if length(btrim(target_email)) not between 3 and 254 or strpos(target_email, '@') = 0 then
      raise exception 'Adresse e-mail invalide' using errcode = '22023';
    end if;
    select (array_agg(p.id))[1] into selected_profile
    from public.profiles p join auth.users u on u.id = p.id
    where lower(u.email) = lower(btrim(target_email)) and u.email_confirmed_at is not null
      having count(*) = 1;
  end if;
  if selected_profile is null then raise exception 'Compte Pilotoki confirmé introuvable' using errcode = '22023'; end if;
  insert into volunteer_private.access_grants(club_id, profile_id, event_id, posts, granted_at, granted_by)
    values(target_club_id, selected_profile, target_event_id, normalized_posts, now(), auth.uid())
    on conflict (club_id, profile_id, event_id) do update set
      posts = excluded.posts, granted_at = now(), granted_by = auth.uid(), grant_version = gen_random_uuid(), revoked_at = null, revoked_by = null
    returning id into new_id;
  return new_id;
end;
$$;

create function volunteer_private.revoke_grant(target_club_id uuid, grant_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform volunteer_private.require_admin(target_club_id);
  update volunteer_private.access_grants g set revoked_at = coalesce(g.revoked_at, now()), revoked_by = coalesce(g.revoked_by, auth.uid())
    where g.club_id = target_club_id and g.id = grant_id;
  if not found then raise exception 'Habilitation non autorisée' using errcode = '42501'; end if;
end;
$$;

create function volunteer_private.my_access()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', g.id, 'club_id', g.club_id, 'club_name', c.name, 'event_id', e.id,
    'event_title', e.title, 'ends_on', e.ends_on, 'posts', g.posts
  ) order by c.name, e.ends_on nulls first), '[]'::jsonb)
  from volunteer_private.access_grants g join public.clubs c on c.id = g.club_id
  left join volunteer_private.events e on e.id = g.event_id and e.club_id = g.club_id
  where auth.uid() is not null and g.profile_id = auth.uid() and g.revoked_at is null
    and (g.event_id is null or e.ends_on >= (now() at time zone 'Europe/Paris')::date);
$$;

-- Exposed RPCs are invokers; the checked privileged implementations are isolated
-- in a dedicated non-exposed schema. No browser table privileges.
create function public.admin_volunteer_workspace(target_club_id uuid)
returns jsonb language sql stable security invoker set search_path = '' as $$ select volunteer_private.admin_workspace(target_club_id) $$;
create function public.admin_create_volunteer_event(target_club_id uuid, target_tournament_id uuid, event_title text, from_date date, to_date date)
returns uuid language sql security invoker set search_path = '' as $$ select volunteer_private.create_event(target_club_id,target_tournament_id,event_title,from_date,to_date) $$;
create function public.admin_set_volunteer_grant(target_club_id uuid, target_profile_id uuid, target_email text, target_event_id uuid, allowed_posts text[])
returns uuid language sql security invoker set search_path = '' as $$ select volunteer_private.set_grant(target_club_id,target_profile_id,target_email,target_event_id,allowed_posts) $$;
create function public.admin_revoke_volunteer_grant(target_club_id uuid, grant_id uuid)
returns void language sql security invoker set search_path = '' as $$ select volunteer_private.revoke_grant(target_club_id,grant_id) $$;
create function public.my_volunteer_access()
returns jsonb language sql stable security invoker set search_path = '' as $$ select volunteer_private.my_access() $$;

revoke all on all functions in schema volunteer_private from public, anon, authenticated;
grant execute on function volunteer_private.admin_workspace(uuid), volunteer_private.create_event(uuid,uuid,text,date,date), volunteer_private.set_grant(uuid,uuid,text,uuid,text[]), volunteer_private.revoke_grant(uuid,uuid), volunteer_private.my_access() to authenticated;
revoke all on function public.admin_volunteer_workspace(uuid), public.admin_create_volunteer_event(uuid,uuid,text,date,date), public.admin_set_volunteer_grant(uuid,uuid,text,uuid,text[]), public.admin_revoke_volunteer_grant(uuid,uuid), public.my_volunteer_access() from public, anon, authenticated;
grant execute on function public.admin_volunteer_workspace(uuid), public.admin_create_volunteer_event(uuid,uuid,text,date,date), public.admin_set_volunteer_grant(uuid,uuid,text,uuid,text[]), public.admin_revoke_volunteer_grant(uuid,uuid), public.my_volunteer_access() to authenticated;
