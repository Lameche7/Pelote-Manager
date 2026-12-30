-- Both views share the same data projection. The original reader authorization
-- remains unchanged; the preview has its own existing club-admin/lease guard.
begin;

create or replace function licence_read_private.followup_rows(target_club_id uuid,target_season_id uuid)
returns jsonb language plpgsql stable security invoker set search_path = '' as $$
begin
  -- Same previous-season cohort as the club's licence administration summary.
  -- Add current registered members and first applications even before a licence
  -- number is assigned. No account IDs, dates of birth, files or payment details.
  return (
    with previous_season as (
      select ps.id from public.club_seasons ps
      join public.club_seasons s on s.id=target_season_id and s.club_id=target_club_id
      where ps.club_id=target_club_id and ps.starts_on<s.starts_on
      order by ps.starts_on desc,ps.id limit 1
    ), cohort as (
      select ms.club_member_id,
        bool_or(ms.club_season_id=target_season_id) as registered,
        bool_or(ms.club_season_id<>target_season_id) as previously_licensed
      from public.club_member_seasons ms
      where ms.club_id=target_club_id and ms.is_licensed
        and (ms.club_season_id=target_season_id or ms.club_season_id in (select id from previous_season))
      group by ms.club_member_id
    ), requests as (
      select r.id,r.first_name,r.last_name,r.request_type::text as type,r.created_at,
        m.id as member_id,
        exists (
          select 1 from public.payments p where p.licence_request_id=r.id
            and p.payment_context='licence' and p.status='paid'
            and p.provider::text in ('helloasso','stripe') and p.refunded_at is null
            and p.metadata->>'simulated' is distinct from 'true'
            and p.provider_checkout_intent_id is not null
        ) as paid,
        case
          when r.status='document_rejected' then 'rejected'
          when nullif(btrim(r.document_path),'') is not null
            and r.document_uploaded_at is not null then 'received'
          else 'missing' end as document_status
      from public.licence_requests r
      left join public.club_members m on m.id=r.club_member_id and m.club_id=r.club_id
      where r.club_id=target_club_id and r.club_season_id=target_season_id
        and r.status<>'cancelled'
    ), member_ids as (
      select club_member_id from cohort
      union select member_id from requests where member_id is not null
    ), rows as (
      select m.first_name,m.last_name,m.licence_number,
        coalesce(r.type,case when coalesce(c.previously_licensed,false) then 'renewal' else 'unknown' end) as type,
        (r.id is not null) as started,
        coalesce(r.paid,false) as paid,
        coalesce(r.document_status,'not_recorded') as document_status,
        coalesce(c.registered,false) as registered
      from member_ids ids
      join public.club_members m on m.id=ids.club_member_id and m.club_id=target_club_id
      left join cohort c on c.club_member_id=m.id
      left join lateral (
        select x.* from requests x where x.member_id=m.id
        order by x.paid desc,x.created_at desc,x.id limit 1
      ) r on true
      union all
      select r.first_name,r.last_name,null::text,r.type,true,r.paid,r.document_status,false
      from requests r where r.member_id is null
    )
    select coalesce(jsonb_agg(jsonb_build_object(
      'firstName',first_name,'lastName',last_name,'licenceNumber',licence_number,
      'type',type,'started',started,'paid',paid,'documentStatus',document_status,
      'registered',registered
    ) order by last_name,first_name,licence_number),'[]'::jsonb) from rows
  );
end;
$$;

revoke all on function licence_read_private.followup_rows(uuid,uuid) from public,anon,authenticated;

create or replace function licence_read_private.followup_list(target_club_id uuid,target_season_id uuid)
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

  return licence_read_private.followup_rows(target_club_id,target_season_id);
end;
$$;

create or replace function licence_read_private.admin_preview_followup_list(target_club_id uuid,target_season_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not coalesce(licence_read_private.can_manage(target_club_id),false)
    or not exists (
      select 1 from public.club_seasons s
      join public.licence_campaigns lc on lc.club_id=s.club_id and lc.club_season_id=s.id
      where s.club_id=target_club_id and s.id=target_season_id
    )
  then
    raise exception 'Accès refusé' using errcode='42501';
  end if;
  return licence_read_private.followup_rows(target_club_id,target_season_id);
end;
$$;

create or replace function public.admin_preview_licence_read_list(target_club_id uuid,target_season_id uuid)
returns jsonb language sql stable set search_path='' as $$
  select licence_read_private.admin_preview_followup_list(target_club_id,target_season_id);
$$;

revoke all on function licence_read_private.admin_preview_followup_list(uuid,uuid),
  public.admin_preview_licence_read_list(uuid,uuid) from public,anon,authenticated;
grant execute on function licence_read_private.admin_preview_followup_list(uuid,uuid),
  public.admin_preview_licence_read_list(uuid,uuid) to authenticated;

commit;
