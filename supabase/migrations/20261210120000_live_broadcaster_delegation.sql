-- Explicit, club-scoped broadcasting delegation. No admin role is granted.
create table public.club_live_broadcasters (
  club_id uuid not null references public.clubs(id) on delete cascade,
  profile_id uuid not null references public.profiles(id) on delete cascade,
  member_id uuid not null references public.club_members(id) on delete cascade,
  granted_by uuid references public.profiles(id) on delete set null,
  starts_at timestamptz not null default now(),
  expires_at timestamptz,
  created_at timestamptz not null default now(),
  primary key (club_id, profile_id),
  check (expires_at is null or expires_at > starts_at)
);
alter table public.club_live_broadcasters enable row level security;
revoke all on public.club_live_broadcasters from public, anon, authenticated;

-- Only the current authenticated account, a matching active licence and a
-- currently valid explicit grant can authorize delegated broadcasting.
-- Keep the existing pilot-club limit; never grant Google configuration access.
create function public.get_my_live_broadcaster_access()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'club_id', b.club_id,
    'youtube_channel_id', c.channel_id,
    'connection_status', 'connected',
    'expires_at', b.expires_at
  )
  from public.club_live_broadcasters b
  join public.profiles p on p.id = b.profile_id and p.member_id = b.member_id
  join public.club_members m on m.id = b.member_id and m.club_id = b.club_id and m.is_active
  join public.pilotoki_live_youtube_channel c on c.id = true
  where b.profile_id = (select auth.uid())
    and b.club_id = '188029a8-3e6a-41cd-821f-01984a703552'::uuid
    and b.starts_at <= now()
    and (b.expires_at is null or b.expires_at > now())
    and exists (
      select 1 from public.pilotoki_live_google_credentials g
      where g.id = true and g.channel_id = c.channel_id
    )
$$;
revoke execute on function public.get_my_live_broadcaster_access() from public, anon, authenticated;
grant execute on function public.get_my_live_broadcaster_access() to authenticated;

-- List only active linked accounts of the selected club; no email, phone or
-- other personal data is needed to choose a broadcaster.
create function public.admin_list_live_broadcasters(p_club_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  if auth.uid() is null or not public.has_club_permission(p_club_id, 'settings.manage')
    or p_club_id is distinct from '188029a8-3e6a-41cd-821f-01984a703552'::uuid
  then raise exception 'Forbidden' using errcode = '42501'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'profile_id', p.id,
      'name', concat_ws(' ', m.first_name, m.last_name),
      'eligible', m.is_active and p.member_id = m.id,
      'granted', b.profile_id is not null,
      'starts_at', b.starts_at,
      'expires_at', b.expires_at
    ) order by m.last_name, m.first_name, p.id)
    from public.profiles p
    join public.club_members m on m.club_id = p_club_id
      and (m.id = p.member_id or exists (
        select 1 from public.club_live_broadcasters existing
        where existing.club_id = p_club_id and existing.profile_id = p.id and existing.member_id = m.id
      ))
    left join public.club_live_broadcasters b on b.club_id = p_club_id and b.profile_id = p.id
    where (m.is_active and p.member_id = m.id) or b.profile_id is not null
  ), '[]'::jsonb);
end
$$;
revoke execute on function public.admin_list_live_broadcasters(uuid) from public, anon, authenticated;
grant execute on function public.admin_list_live_broadcasters(uuid) to authenticated;

create function public.admin_set_live_broadcaster(
  p_club_id uuid, p_profile_id uuid, p_enabled boolean,
  p_starts_at timestamptz default now(), p_expires_at timestamptz default null
)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  target_member uuid;
begin
  if auth.uid() is null or not public.has_club_permission(p_club_id, 'settings.manage')
    or p_club_id is distinct from '188029a8-3e6a-41cd-821f-01984a703552'::uuid
  then raise exception 'Forbidden' using errcode = '42501'; end if;
  if p_enabled is false then
    delete from public.club_live_broadcasters
    where club_id = p_club_id and profile_id = p_profile_id;
    return;
  end if;
  if p_enabled is distinct from true or p_starts_at is null
    or not isfinite(p_starts_at)
    or (p_expires_at is not null and (
      not isfinite(p_expires_at) or p_expires_at <= greatest(p_starts_at, now())
    ))
  then raise exception 'Invalid validity period' using errcode = '22023'; end if;
  select m.id into target_member from public.profiles p
  join public.club_members m on m.id = p.member_id
  where p.id = p_profile_id and m.club_id = p_club_id and m.is_active;
  if target_member is null then raise exception 'Inactive or unrelated member' using errcode = '42501'; end if;
  insert into public.club_live_broadcasters
    (club_id, profile_id, member_id, granted_by, starts_at, expires_at)
  values (p_club_id, p_profile_id, target_member, auth.uid(), p_starts_at, p_expires_at)
  on conflict (club_id, profile_id) do update set
    member_id = excluded.member_id,
    granted_by = excluded.granted_by,
    starts_at = excluded.starts_at,
    expires_at = excluded.expires_at;
end
$$;
revoke execute on function public.admin_set_live_broadcaster(uuid, uuid, boolean, timestamptz, timestamptz) from public, anon, authenticated;
grant execute on function public.admin_set_live_broadcaster(uuid, uuid, boolean, timestamptz, timestamptz) to authenticated;
