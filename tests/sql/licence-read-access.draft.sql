-- Licence consultation is separate from all administrator roles and permissions.
create schema if not exists licence_read_private;
revoke all on schema licence_read_private from public, anon, authenticated;
grant usage on schema licence_read_private to authenticated;

create table if not exists licence_read_private.grants (
  club_id uuid not null references public.clubs(id) on delete cascade,
  profile_id uuid not null references public.profiles(id) on delete cascade,
  granted_by uuid not null,
  granted_at timestamptz not null default now(),
  revoked_by uuid,
  revoked_at timestamptz,
  primary key (club_id, profile_id)
);
alter table licence_read_private.grants enable row level security;
revoke all on table licence_read_private.grants from public, anon, authenticated;
create index if not exists licence_read_active_profile_idx
  on licence_read_private.grants(profile_id, club_id) where revoked_at is null;

create or replace function licence_read_private.module_enabled(target_club_id uuid)
returns boolean language sql stable set search_path = '' as $$
  select coalesce(
    pilotoki_private.shared_club_module_enabled(target_club_id, 'licences')
    and coalesce((select (modules->>'licences')::boolean
      from pilotoki_private.club_module_profiles where club_id=target_club_id), true),
    false
  );
$$;

create or replace function licence_read_private.can_manage(target_club_id uuid)
returns boolean language sql stable set search_path = '' as $$
  select auth.uid() is not null
    and licence_read_private.module_enabled(target_club_id)
    and (
      (
        public.has_club_permission(target_club_id,'settings.manage')
        and public.has_club_permission(target_club_id,'members.manage')
        and exists (
          select 1 from public.club_memberships m
          join public.club_roles r on r.id=m.role_id and r.club_id=m.club_id
          where m.club_id=target_club_id and m.profile_id=auth.uid()
            and r.key::text='administrator'
        )
      )
      or pilotoki_private.platform_licences_allowed(target_club_id)
    );
$$;

create or replace function licence_read_private.admin_list(target_club_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not coalesce(licence_read_private.can_manage(target_club_id),false) then
    raise exception 'Accès refusé' using errcode='42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'profileId', g.profile_id, 'name', concat_ws(' ',p.first_name,p.last_name),
      'email', u.email
    ) order by p.last_name,p.first_name,g.profile_id)
    from licence_read_private.grants g
    join public.profiles p on p.id=g.profile_id
    join auth.users u on u.id=g.profile_id
    where g.club_id=target_club_id and g.revoked_at is null
  ),'[]'::jsonb);
end;
$$;

-- Exact match against the confirmed auth email, not user-editable profile email.
create or replace function licence_read_private.find_user(target_club_id uuid, target_email text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare result jsonb;
begin
  if not coalesce(licence_read_private.can_manage(target_club_id),false) then
    raise exception 'Accès refusé' using errcode='42501';
  end if;
  select case when count(*)=1 then jsonb_agg(jsonb_build_object(
    'profileId',p.id,'name',concat_ws(' ',p.first_name,p.last_name),'email',u.email
  ))->0 else null end into result
  from auth.users u join public.profiles p on p.id=u.id
  where u.email_confirmed_at is not null
    and lower(u.email)=lower(btrim(target_email))
    and length(btrim(target_email)) between 3 and 320;
  return result;
end;
$$;

create or replace function licence_read_private.set_grant(
  target_club_id uuid, target_profile_id uuid, enabled boolean
)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not coalesce(licence_read_private.can_manage(target_club_id),false) then
    raise exception 'Accès refusé' using errcode='42501';
  end if;
  if enabled is null or target_profile_id is null then
    raise exception 'Compte requis' using errcode='22023';
  end if;
  if enabled then
    if not exists (
      select 1 from auth.users u join public.profiles p on p.id=u.id
      where u.id=target_profile_id and u.email_confirmed_at is not null
    ) then
      raise exception 'Compte confirmé introuvable' using errcode='22023';
    end if;
    insert into licence_read_private.grants(club_id,profile_id,granted_by)
    values (target_club_id,target_profile_id,auth.uid())
    on conflict (club_id,profile_id) do update
      set granted_by=excluded.granted_by,granted_at=now(),
        revoked_by=null,revoked_at=null;
  else
    update licence_read_private.grants
      set revoked_by=auth.uid(),revoked_at=now()
      where club_id=target_club_id and profile_id=target_profile_id
        and revoked_at is null;
  end if;
end;
$$;

create or replace function licence_read_private.my_access()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'clubId',c.id,'clubName',c.name,'seasons',coalesce((
      select jsonb_agg(jsonb_build_object('id',s.id,'name',s.name)
        order by s.starts_on desc,s.id)
      from public.club_seasons s
      where s.club_id=c.id and exists (
        select 1 from public.licence_campaigns lc
        where lc.club_id=c.id and lc.club_season_id=s.id
      )
    ),'[]'::jsonb)
  ) order by c.name,c.id),'[]'::jsonb)
  from licence_read_private.grants g
  join public.clubs c on c.id=g.club_id
  where auth.uid() is not null and g.profile_id=auth.uid()
    and g.revoked_at is null and licence_read_private.module_enabled(c.id);
$$;

create or replace function licence_read_private.paid_list(target_club_id uuid,target_season_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.uid() is null
    or not licence_read_private.module_enabled(target_club_id)
    or not exists (
      select 1 from licence_read_private.grants g
      where g.club_id=target_club_id and g.profile_id=auth.uid() and g.revoked_at is null
    )
    or not exists (
      select 1 from public.club_seasons s
      where s.club_id=target_club_id and s.id=target_season_id
    )
  then
    raise exception 'Accès refusé' using errcode='42501';
  end if;

  -- Return only the minimum fields. Never expose a request id, path, document,
  -- medical information, rejection reason, email, phone or payment detail.
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'firstName',r.first_name,'lastName',r.last_name,'licenceNumber',m.licence_number,
      'type',r.request_type,
      'documentStatus',case
        when r.status='document_rejected' then 'rejected'
        when nullif(btrim(r.document_path),'') is not null
          and r.document_uploaded_at is not null then 'received'
        else 'missing' end
    ) order by r.last_name,r.first_name,r.id)
    from public.licence_requests r
    left join public.club_members m on m.id=r.club_member_id and m.club_id=r.club_id
    where r.club_id=target_club_id and r.club_season_id=target_season_id
      and r.status<>'cancelled'
      and exists (
        select 1 from public.payments p where p.licence_request_id=r.id
          and p.payment_context='licence' and p.status='paid'
          and p.provider::text in ('helloasso','stripe') and p.refunded_at is null
      )
  ),'[]'::jsonb);
end;
$$;

-- Invoker API wrappers; private definers enforce permissions independently.
create or replace function public.admin_list_licence_readers(target_club_id uuid)
returns jsonb language sql stable set search_path='' as $$
  select licence_read_private.admin_list(target_club_id);
$$;
create or replace function public.admin_find_licence_reader(target_club_id uuid,target_email text)
returns jsonb language sql stable set search_path='' as $$
  select licence_read_private.find_user(target_club_id,target_email);
$$;
create or replace function public.admin_set_licence_reader(target_club_id uuid,target_profile_id uuid,enabled boolean)
returns void language sql set search_path='' as $$
  select licence_read_private.set_grant(target_club_id,target_profile_id,enabled);
$$;
create or replace function public.my_licence_read_access()
returns jsonb language sql stable set search_path='' as $$
  select licence_read_private.my_access();
$$;
create or replace function public.my_paid_licence_read_list(target_club_id uuid,target_season_id uuid)
returns jsonb language sql stable set search_path='' as $$
  select licence_read_private.paid_list(target_club_id,target_season_id);
$$;

revoke all on all functions in schema licence_read_private from public,anon,authenticated;
grant execute on function licence_read_private.admin_list(uuid),
  licence_read_private.find_user(uuid,text),licence_read_private.set_grant(uuid,uuid,boolean),
  licence_read_private.my_access(),licence_read_private.paid_list(uuid,uuid) to authenticated;
revoke all on function public.admin_list_licence_readers(uuid),
  public.admin_find_licence_reader(uuid,text),public.admin_set_licence_reader(uuid,uuid,boolean),
  public.my_licence_read_access(),public.my_paid_licence_read_list(uuid,uuid) from public,anon,authenticated;
grant execute on function public.admin_list_licence_readers(uuid),
  public.admin_find_licence_reader(uuid,text),public.admin_set_licence_reader(uuid,uuid,boolean),
  public.my_licence_read_access(),public.my_paid_licence_read_list(uuid,uuid) to authenticated;
