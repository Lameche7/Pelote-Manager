-- Complete administrative licence roster, without creating any dossiers.
begin;
create function licence_read_private.admin_members_without_licence_request(
  target_club_id uuid, target_season_id uuid
)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.uid() is null or not coalesce(pilotoki_private.can_manage_manual_licences(target_club_id),false) then
    raise exception 'Accès refusé' using errcode='42501';
  end if;
  if not exists (select 1 from public.club_seasons s where s.club_id=target_club_id and s.id=target_season_id) then
    raise exception 'Saison introuvable' using errcode='P0002';
  end if;
  return (
    with previous_season as (
      select ps.id from public.club_seasons ps
      join public.club_seasons s on s.id=target_season_id and s.club_id=target_club_id
      where ps.club_id=target_club_id and ps.starts_on<s.starts_on
      order by ps.starts_on desc,ps.id limit 1
    ), season_cohort as (
      select ms.club_member_id,
        bool_or(ms.club_season_id=target_season_id) as registered
      from public.club_member_seasons ms
      where ms.club_id=target_club_id and ms.is_licensed
        and (ms.club_season_id=target_season_id or ms.club_season_id in (select id from previous_season))
      group by ms.club_member_id
    )
    select coalesce(jsonb_agg(jsonb_build_object(
      'id',m.id,'firstName',m.first_name,'lastName',m.last_name,
      'licenceNumber',m.licence_number,'isActive',m.is_active,
      'registered',coalesce(c.registered,false)
    ) order by m.last_name,m.first_name,m.id),'[]'::jsonb)
    from public.club_members m
    left join season_cohort c on c.club_member_id=m.id
    where m.club_id=target_club_id and (m.is_active or c.club_member_id is not null)
      and not exists (
        select 1 from public.licence_requests r
        where r.club_id=target_club_id and r.club_season_id=target_season_id and r.club_member_id=m.id
      )
  );
end;
$$;

create function public.admin_list_members_without_licence_request(target_club_id uuid,target_season_id uuid)
returns jsonb language sql stable security invoker set search_path = '' as $$
  select licence_read_private.admin_members_without_licence_request(target_club_id,target_season_id);
$$;
revoke all on function licence_read_private.admin_members_without_licence_request(uuid,uuid),
  public.admin_list_members_without_licence_request(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function licence_read_private.admin_members_without_licence_request(uuid,uuid),
  public.admin_list_members_without_licence_request(uuid,uuid) to authenticated;
commit;
