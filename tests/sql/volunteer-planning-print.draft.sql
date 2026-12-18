-- Read-only printable snapshot. This is deliberately separate from the team
-- draft/rotation: only effective published assignments belong in a handout.
create function volunteer_private.print_snapshot(target_club_id uuid,target_event_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare e volunteer_private.events; result jsonb; official jsonb:=null;
begin
  perform volunteer_private.require_admin(target_club_id);
  select * into e from volunteer_private.events where id=target_event_id and club_id=target_club_id and tournament_id is not null;
  if e.id is null then raise exception 'Tournoi non autorisé' using errcode='42501'; end if;

  -- Sports names and assignments are exposed only to the same explicitly
  -- authorized refereeing administrators; no prospective referee is exported.
  if coalesce(public.my_club_has_permission(target_club_id,'championships.manage'),false) and
    exists(select 1 from public.tournaments t where t.id=e.tournament_id and t.club_id=e.club_id and t.refereeing_enabled and t.status not in ('archived','cancelled')) then
    with windows as (
      select w.*,count(*) over(partition by w.resource_id,w.starts_at) competing_slots,count(*) over(partition by w.match_id) competing_matches
      from volunteer_private.published_tournament_windows() w where w.club_id=e.club_id and w.tournament_id=e.tournament_id
    ), checked as (
      select w.*,rr.name resource_name,r.referee_profile_id,
        w.competing_slots=1 and w.competing_matches=1
        and (select count(*) from public.refereeing_current_match_slot('tournament',w.match_id))=1
        and exists(select 1 from public.refereeing_current_match_slot('tournament',w.match_id) c where c.club_id=e.club_id and c.resource_id=w.resource_id and c.starts_at=w.starts_at and c.ends_at=w.ends_at)
        and (r.id is null or (r.club_id=e.club_id and r.ends_at=w.ends_at)) as unambiguous,
        exists(select 1 from public.tournament_match_results tr where tr.match_id=w.match_id) has_result
      from windows w join public.reservable_resources rr on rr.id=w.resource_id and rr.club_id=e.club_id
      left join public.referee_slot_assignments r on r.resource_id=w.resource_id and r.starts_at=w.starts_at
    )
    select coalesce(jsonb_agg(jsonb_build_object('match_id',c.match_id,'resource_id',c.resource_id,'resource_name',c.resource_name,'starts_at',c.starts_at,'ends_at',c.ends_at,
      'referee_name',case when c.unambiguous then volunteer_private.exchange_name(c.referee_profile_id) end,
      'status',case when not c.unambiguous then 'ambiguous' when c.referee_profile_id is not null then 'covered' when c.has_result then 'finished' else 'uncovered' end)
      order by c.starts_at,c.resource_id,c.match_id),'[]'::jsonb) into official from checked c;
  end if;

  with sessions as materialized (
    select * from volunteer_private.tournament_sessions(e.club_id,e.id)
  ), published as materialized (
    select s.* from volunteer_private.shifts s where s.club_id=e.club_id and s.event_id=e.id and s.cancelled_at is null and s.published_at is not null
  ), rows as (
    select s.id,s.post,s.starts_at,s.ends_at,s.team_name,s.required_count,
      coalesce(a.members,'[]'::jsonb) members,
      not exists(select 1 from sessions w where w.starts_at=s.starts_at and w.ends_at=s.ends_at) calendar_changed,
      (coalesce(a.assigned_count,0)<s.required_count or coalesce(a.review,false)) needs_review
    from published s left join lateral (
      select jsonb_agg(volunteer_private.exchange_name(a0.profile_id) order by volunteer_private.exchange_name(a0.profile_id),a0.profile_id)
          filter(where volunteer_private.valid_assignment(a0,s)) members,
        count(*) filter(where volunteer_private.valid_assignment(a0,s)) assigned_count,
        bool_or(not volunteer_private.valid_assignment(a0,s) or volunteer_private.tournament_mission_review(a0,s)) review
      from volunteer_private.assignments a0 where a0.shift_id=s.id and a0.club_id=s.club_id and a0.revoked_at is null
    ) a on true
  )
  select jsonb_build_object('club_name',(select c.name from public.clubs c where c.id=e.club_id),'event_title',e.title,
    'generated_at',statement_timestamp(),'published_at',(select max(p.published_at) from published p),
    'shifts',coalesce((select jsonb_agg(to_jsonb(r) order by r.starts_at,lower(r.post),r.id) from rows r),'[]'::jsonb),
    'gaps',coalesce((select jsonb_agg(to_jsonb(w) order by w.starts_at) from sessions w where w.ends_at>now() and not exists(select 1 from published p where p.starts_at=w.starts_at and p.ends_at=w.ends_at)),'[]'::jsonb),
    'official_referees',official) into result;
  return result;
end;
$$;
create function public.admin_volunteer_print_snapshot(target_club_id uuid,target_event_id uuid)
returns jsonb language sql stable security invoker set search_path='' as $$ select volunteer_private.print_snapshot(target_club_id,target_event_id) $$;
revoke all on function volunteer_private.print_snapshot(uuid,uuid),public.admin_volunteer_print_snapshot(uuid,uuid) from public,anon,authenticated;
grant execute on function volunteer_private.print_snapshot(uuid,uuid),public.admin_volunteer_print_snapshot(uuid,uuid) to authenticated;
