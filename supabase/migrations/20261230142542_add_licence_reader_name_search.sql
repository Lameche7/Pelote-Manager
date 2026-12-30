-- Licence-reader account picker: search names within the club, with an
-- exact confirmed e-mail fallback for an external account. No global directory.
create or replace function licence_read_private.search_users(
  target_club_id uuid, search_text text
)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  input text := btrim(coalesce(search_text,''));
  needle text;
  exact_result jsonb;
begin
  if not coalesce(licence_read_private.can_manage(target_club_id),false) then
    raise exception 'Accès refusé' using errcode='42501';
  end if;
  if length(input)<2 or length(input)>320 then
    return '[]'::jsonb;
  end if;

  -- Preserve the deliberate external-account workflow, without permitting
  -- partial e-mail enumeration of users from other clubs.
  if position('@' in input)>0 then
    exact_result := licence_read_private.find_user(target_club_id,input);
    return case when exact_result is null then '[]'::jsonb
      else jsonb_build_array(exact_result) end;
  end if;

  needle := lower(extensions.unaccent(input));
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'profileId',matched.id,'name',matched.name,'email',matched.email
    ) order by matched.last_name,matched.first_name,matched.id)
    from (
      select p.id,u.email,
        coalesce(nullif(btrim(concat_ws(' ',m.first_name,m.last_name)),''),
          nullif(btrim(concat_ws(' ',p.first_name,p.last_name)),''),
          nullif(btrim(p.display_name),''),'Utilisateur') as name,
        coalesce(m.last_name,p.last_name,'') as last_name,
        coalesce(m.first_name,p.first_name,'') as first_name
      from public.profiles p
      join auth.users u on u.id=p.id
      left join public.club_members m
        on m.id=public.profile_club_member_id(p.id,target_club_id)
        and m.club_id=target_club_id
      where u.email_confirmed_at is not null and u.email is not null
        and (
          m.id is not null
          or exists(select 1 from public.club_memberships cm
            where cm.club_id=target_club_id and cm.profile_id=p.id)
          or exists(select 1 from public.licence_requests lr
            where lr.club_id=target_club_id and lr.profile_id=p.id
              and lr.status<>'cancelled')
        )
        and (
          position(needle in lower(extensions.unaccent(concat_ws(' ',p.first_name,p.last_name))))>0
          or position(needle in lower(extensions.unaccent(concat_ws(' ',p.last_name,p.first_name))))>0
          or position(needle in lower(extensions.unaccent(coalesce(p.display_name,''))))>0
          or position(needle in lower(extensions.unaccent(concat_ws(' ',m.first_name,m.last_name))))>0
          or position(needle in lower(extensions.unaccent(concat_ws(' ',m.last_name,m.first_name))))>0
        )
      order by last_name,first_name,p.id
      limit 25
    ) matched
  ),'[]'::jsonb);
end;
$$;

create or replace function public.admin_search_licence_readers(
  target_club_id uuid, search_text text
)
returns jsonb language sql stable set search_path = '' as $$
  select licence_read_private.search_users(target_club_id,search_text);
$$;

revoke all on function licence_read_private.search_users(uuid,text),
  public.admin_search_licence_readers(uuid,text) from public,anon,authenticated;
grant execute on function licence_read_private.search_users(uuid,text),
  public.admin_search_licence_readers(uuid,text) to authenticated;
