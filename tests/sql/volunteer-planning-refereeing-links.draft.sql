-- Ownership of the exact official row written by this bridge. A subsequent
-- manual change of referee or assignment timestamps takes precedence.
create table volunteer_private.referee_links (
  official_id uuid primary key references public.referee_slot_assignments(id) on delete cascade,
  club_id uuid not null,event_id uuid not null,shift_id uuid not null,
  profile_id uuid not null,assignment_version uuid not null,
  grant_id uuid not null references volunteer_private.access_grants(id) on delete cascade,
  resource_id uuid not null,starts_at timestamptz not null,ends_at timestamptz not null,
  assigned_at timestamptz not null,updated_at timestamptz not null,
  foreign key(club_id,shift_id) references volunteer_private.shifts(club_id,id) on delete cascade,
  foreign key(shift_id,profile_id) references volunteer_private.assignments(shift_id,profile_id) on delete cascade,
  foreign key(club_id,event_id) references volunteer_private.events(club_id,id) on delete cascade
);
alter table volunteer_private.referee_links enable row level security;
revoke all on volunteer_private.referee_links from public,anon,authenticated;
create index volunteer_referee_links_shift_idx on volunteer_private.referee_links(shift_id,profile_id);
create index volunteer_referee_links_event_idx on volunteer_private.referee_links(club_id,event_id);
create index volunteer_referee_links_grant_idx on volunteer_private.referee_links(grant_id);

create function volunteer_private.owns_referee(l volunteer_private.referee_links,r public.referee_slot_assignments)
returns boolean language sql stable set search_path='' as $$
  select l.official_id=r.id and l.club_id=r.club_id and l.profile_id=r.referee_profile_id and l.resource_id=r.resource_id and l.starts_at=r.starts_at and l.ends_at=r.ends_at and l.assigned_at=r.assigned_at and l.updated_at=r.updated_at;
$$;
create function volunteer_private.linked_referee_count(target_shift_id uuid,person uuid)
returns integer language sql stable set search_path='' as $$
  select count(*)::integer from volunteer_private.referee_links l join public.referee_slot_assignments r on r.id=l.official_id
  where l.shift_id=target_shift_id and l.profile_id=person and r.ends_at>now() and volunteer_private.owns_referee(l,r);
$$;
create function volunteer_private.event_linked_referee_count(target_club_id uuid,target_event_id uuid)
returns integer language sql stable set search_path='' as $$
  select count(*)::integer from volunteer_private.referee_links l join public.referee_slot_assignments r on r.id=l.official_id
  where l.club_id=target_club_id and l.event_id=target_event_id and r.starts_at>now() and volunteer_private.owns_referee(l,r);
$$;
-- Revoking or changing a volunteer grant cannot leave bridge-created future
-- score-entry permissions behind. Independent/manual official rows are never removed.
create function volunteer_private.release_revoked_referees()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if new.grant_version is distinct from old.grant_version or (old.revoked_at is null and new.revoked_at is not null) then
    delete from public.referee_slot_assignments r using volunteer_private.referee_links l
    where l.grant_id=old.id and r.id=l.official_id and r.starts_at>now() and volunteer_private.owns_referee(l,r);
  end if;
  return new;
end;
$$;
create trigger volunteer_grant_release_referees after update on volunteer_private.access_grants for each row execute function volunteer_private.release_revoked_referees();
revoke all on function volunteer_private.owns_referee(volunteer_private.referee_links,public.referee_slot_assignments),volunteer_private.linked_referee_count(uuid,uuid),volunteer_private.event_linked_referee_count(uuid,uuid),volunteer_private.release_revoked_referees() from public,anon,authenticated;
