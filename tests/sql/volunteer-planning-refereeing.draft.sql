-- Bridge to the SAME official slot table used by the refereeing workspace,
-- scores and TV calendar. No new sport permission or match schedule is written.
create function volunteer_private.require_referee_admin(target_club_id uuid)
returns void language plpgsql stable set search_path='' as $$
begin
  perform volunteer_private.require_admin(target_club_id);
  if not coalesce(public.my_club_has_permission(target_club_id,'championships.manage'),false) then
    raise exception 'Le droit de gestion de l’arbitrage est requis' using errcode='42501';
  end if;
end;
$$;

-- Exactly the existing official tournament referee eligibility, not just
-- an arbitrary account granted access to the volunteer space.
create function volunteer_private.official_referee_eligible(person uuid,target_club_id uuid,target_tournament_id uuid)
returns boolean language sql stable set search_path='' as $$
 select exists(select 1 from public.club_memberships cm where cm.profile_id=person and cm.club_id=target_club_id)
 or exists(select 1 from public.profiles p join public.club_members m on m.sport_player_id=p.sport_player_id where p.id=person and p.sport_player_id is not null and m.club_id=target_club_id and m.is_active)
 or public.is_verified_tournament_player(person,target_tournament_id);
$$;

-- The browser requests server-derived batches of at most six distinct start
-- times. No time is invented; each simultaneous set stays together.
create function volunteer_private.referee_batches(target_club_id uuid,target_event_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare e volunteer_private.events; enabled boolean; batches jsonb;
begin
  perform volunteer_private.require_referee_admin(target_club_id);
  select * into e from volunteer_private.events where id=target_event_id and club_id=target_club_id and tournament_id is not null;
  if e.id is null then raise exception 'Tournoi non autorisé' using errcode='42501'; end if;
  select t.refereeing_enabled and t.status not in ('archived','cancelled') and e.ends_on >= (now() at time zone 'Europe/Paris')::date into enabled from public.tournaments t where t.id=e.tournament_id and t.club_id=e.club_id;
  if not coalesce(enabled,false) then return jsonb_build_object('enabled',false,'batches','[]'::jsonb,'linked',volunteer_private.event_linked_referee_count(target_club_id,target_event_id)); end if;
  if (select count(*) from volunteer_private.published_tournament_windows() v where v.club_id=e.club_id and v.tournament_id=e.tournament_id and v.starts_at>now())>2000 then raise exception 'Trop de parties à traiter en une fois' using errcode='22023'; end if;
  with times as (
    select v.starts_at,count(*) matches from volunteer_private.published_tournament_windows() v
    where v.club_id=e.club_id and v.tournament_id=e.tournament_id and v.starts_at>now()
    group by v.starts_at
  ), numbered as (
    select starts_at,matches,(row_number() over(order by starts_at)-1)/6 part from times
  ), counted as (
    select starts_at,part,sum(matches) over(partition by part) total_matches from numbered
  ), batch_groups as (
    select min(starts_at) first_start,jsonb_agg(starts_at order by starts_at) starts
    from counted group by part,case when total_matches>30 then starts_at else null end
  )
  select coalesce(jsonb_agg(starts order by first_start),'[]'::jsonb) into batches from batch_groups;
  return jsonb_build_object('enabled',true,'batches',batches,'linked',volunteer_private.event_linked_referee_count(target_club_id,target_event_id));
end;
$$;

-- Preview and apply run the same deterministic, least-assigned algorithm.
-- Preview is read-only. Apply recomputes under the event/profile/slot locks.
-- A parallel match needs a different referee. Every existing official row wins.
create function volunteer_private.referee_plan(target_club_id uuid,target_event_id uuid,apply_plan boolean,batch_starts timestamptz[] default null,prior_preview jsonb default '[]'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare e volunteer_private.events; w record; person record; a volunteer_private.assignments; s volunteer_private.shifts;
  official public.referee_slot_assignments; chosen jsonb:='[]'; rows jsonb:='[]'; state text; proposed uuid; proposed_name text;
  candidate_shift uuid; created_count integer:=0; linked_count integer; enabled boolean; actual boolean;
begin
  perform volunteer_private.require_referee_admin(target_club_id);
  select * into e from volunteer_private.events where id=target_event_id and club_id=target_club_id and tournament_id is not null;
  if e.id is null then raise exception 'Tournoi non autorisé' using errcode='42501'; end if;
  select t.refereeing_enabled and t.status not in ('archived','cancelled') and e.ends_on >= (now() at time zone 'Europe/Paris')::date into enabled from public.tournaments t where t.id=e.tournament_id and t.club_id=target_club_id;
  if not coalesce(enabled,false) then return jsonb_build_object('enabled',false,'rows','[]'::jsonb,'created',0,'linked',volunteer_private.event_linked_referee_count(target_club_id,target_event_id)); end if;
  if apply_plan is null then raise exception 'Action invalide' using errcode='22023'; end if;
  -- Prior preview rows only constrain a read-only proposal; they can never
  -- authorize a write. Application always consults actual official rows.
  if not apply_plan then
    if prior_preview is null or jsonb_typeof(prior_preview)<>'array' or jsonb_array_length(prior_preview)>2000 or pg_column_size(prior_preview)>500000 then
      raise exception 'Prévisualisation précédente invalide' using errcode='22023';
    end if;
    chosen:=prior_preview;
  end if;
  if batch_starts is not null and (cardinality(batch_starts) not between 1 and 6 or array_position(batch_starts,null) is not null) then
    raise exception 'Lot de créneaux invalide' using errcode='22023';
  end if;
  if (select count(*) from volunteer_private.published_tournament_windows() v where v.club_id=e.club_id and v.tournament_id=e.tournament_id and v.starts_at>now() and (batch_starts is null or v.starts_at=any(batch_starts)))>30 then
    raise exception 'Lot trop important : actualisez le découpage du calendrier' using errcode='22023';
  end if;
  if apply_plan then
    perform 1 from volunteer_private.events where id=e.id and club_id=e.club_id for update;
    perform 1 from volunteer_private.availability_campaigns where club_id=e.club_id and event_id=e.id for update;
    for person in select distinct a0.profile_id from volunteer_private.assignments a0 join volunteer_private.shifts s0 on s0.id=a0.shift_id and s0.club_id=a0.club_id where s0.club_id=e.club_id and s0.event_id=e.id and lower(btrim(s0.post))='arbitrage' and s0.published_at is not null and s0.cancelled_at is null and s0.ends_at>now() and volunteer_private.valid_assignment(a0,s0) order by a0.profile_id loop
      perform pg_advisory_xact_lock(hashtextextended(person.profile_id::text,717));
    end loop;
    perform 1 from volunteer_private.access_grants g where g.club_id=e.club_id and (g.event_id is null or g.event_id=e.id) order by g.id for update;
  end if;
  if (select count(*) from volunteer_private.published_tournament_windows() v where v.club_id=e.club_id and v.tournament_id=e.tournament_id and v.starts_at>now())>2000 then raise exception 'Trop de parties à traiter en une fois' using errcode='22023'; end if;
  for w in
    with all_windows as materialized (
      select v.*,count(*) over(partition by v.resource_id,v.starts_at) competing_slots,count(*) over(partition by v.match_id) competing_matches
      from volunteer_private.published_tournament_windows() v
      where v.club_id=e.club_id and v.tournament_id=e.tournament_id and v.starts_at>now()
    )
    select * from all_windows v where batch_starts is null or v.starts_at=any(batch_starts)
    order by v.starts_at,v.resource_id,v.match_id
  loop
    proposed:=null; proposed_name:=null; candidate_shift:=null; state:='uncovered'; actual:=false;
    if w.competing_slots<>1 or w.competing_matches<>1
      or (select count(*) from public.refereeing_current_match_slot('tournament',w.match_id))<>1
      or not exists(select 1 from public.refereeing_current_match_slot('tournament',w.match_id) c where c.club_id=e.club_id and c.resource_id=w.resource_id and c.starts_at=w.starts_at and c.ends_at=w.ends_at) then
      state:='ambiguous';
    elsif exists(select 1 from public.tournament_match_results tr where tr.match_id=w.match_id) then
      state:='finished';
    else
      if apply_plan then
        perform pg_advisory_xact_lock(hashtextextended(w.resource_id::text||w.starts_at::text,0));
      end if;
      select * into official from public.referee_slot_assignments r where r.resource_id=w.resource_id and r.starts_at=w.starts_at;
      if official.id is not null then
        if official.club_id=e.club_id and official.ends_at=w.ends_at then
          state:='existing'; proposed:=official.referee_profile_id; proposed_name:=volunteer_private.exchange_name(proposed);
        else state:='ambiguous'; end if;
      else
        select a0.profile_id,s0.id into proposed,candidate_shift
        from volunteer_private.shifts s0 join volunteer_private.assignments a0 on a0.shift_id=s0.id and a0.club_id=s0.club_id
        where s0.club_id=e.club_id and s0.event_id=e.id and s0.published_at is not null and lower(btrim(s0.post))='arbitrage'
          and s0.starts_at<=w.starts_at and s0.ends_at>=w.ends_at and volunteer_private.valid_assignment(a0,s0)
          and not volunteer_private.tournament_mission_review(a0,s0)
          and volunteer_private.official_referee_eligible(a0.profile_id,e.club_id,e.tournament_id)
          and cardinality(volunteer_private.busy_sources(a0.profile_id,w.starts_at,w.ends_at,e.id))=0
          and not exists(select 1 from public.referee_slot_assignments r where r.referee_profile_id=a0.profile_id and r.starts_at<w.ends_at and r.ends_at>w.starts_at)
          and not exists(select 1 from jsonb_array_elements(chosen) x where x->>'profile_id'=a0.profile_id::text and (x->>'starts_at')::timestamptz<w.ends_at and (x->>'ends_at')::timestamptz>w.starts_at)
        order by
          (select count(*) from public.referee_slot_assignments r where r.referee_profile_id=a0.profile_id and r.club_id=e.club_id and r.starts_at>now())
          + case when apply_plan then 0 else (select count(*) from jsonb_array_elements(chosen) x where x->>'profile_id'=a0.profile_id::text) end,
          a0.profile_id,s0.id limit 1;
        if proposed is not null then
          proposed_name:=volunteer_private.exchange_name(proposed);
          if apply_plan then
            -- A concurrent claim of this slot wins. Do not update existing rows.
            select * into a from volunteer_private.assignments a0 where a0.shift_id=candidate_shift and a0.profile_id=proposed;
            select * into s from volunteer_private.shifts where id=candidate_shift;
            if not volunteer_private.valid_assignment(a,s) or volunteer_private.tournament_mission_review(a,s)
              or not volunteer_private.official_referee_eligible(proposed,e.club_id,e.tournament_id)
              or not exists(select 1 from public.refereeing_current_match_slot('tournament',w.match_id) c where c.club_id=e.club_id and c.resource_id=w.resource_id and c.starts_at=w.starts_at and c.ends_at=w.ends_at)
              or not exists(select 1 from volunteer_private.published_tournament_windows() v where v.match_id=w.match_id and v.club_id=e.club_id and v.tournament_id=e.tournament_id and v.resource_id=w.resource_id and v.starts_at=w.starts_at and v.ends_at=w.ends_at)
              or exists(select 1 from public.tournament_match_results tr where tr.match_id=w.match_id)
              or cardinality(volunteer_private.busy_sources(proposed,w.starts_at,w.ends_at,e.id))>0
              or exists(select 1 from public.referee_slot_assignments r where r.referee_profile_id=proposed and r.starts_at<w.ends_at and r.ends_at>w.starts_at) then
              state:='uncovered'; proposed:=null; proposed_name:=null;
            else
              insert into public.referee_slot_assignments(club_id,resource_id,starts_at,ends_at,referee_profile_id,assigned_by)
                values(e.club_id,w.resource_id,w.starts_at,w.ends_at,proposed,auth.uid())
                on conflict(resource_id,starts_at) do nothing returning * into official;
              if official.id is not null then
                insert into volunteer_private.referee_links(official_id,club_id,event_id,shift_id,profile_id,assignment_version,grant_id,resource_id,starts_at,ends_at,assigned_at,updated_at)
                values(official.id,e.club_id,e.id,a.shift_id,a.profile_id,a.assignment_version,a.grant_id,official.resource_id,official.starts_at,official.ends_at,official.assigned_at,official.updated_at);
                created_count:=created_count+1; state:='created'; actual:=true;
              else
                state:='changed'; proposed:=null; proposed_name:=null;
              end if;
            end if;
          else state:='proposed'; actual:=true; end if;
          if actual then chosen:=chosen||jsonb_build_array(jsonb_build_object('profile_id',proposed,'starts_at',w.starts_at,'ends_at',w.ends_at)); end if;
        end if;
      end if;
    end if;
    rows:=rows||jsonb_build_array(jsonb_build_object('match_id',w.match_id,'resource_id',w.resource_id,'resource_name',(select rr.name from public.reservable_resources rr where rr.id=w.resource_id and rr.club_id=e.club_id),'starts_at',w.starts_at,'ends_at',w.ends_at,'status',state,'referee_name',proposed_name,'referee_profile_id',proposed));
  end loop;
  linked_count:=volunteer_private.event_linked_referee_count(target_club_id,target_event_id);
  return jsonb_build_object('enabled',true,'rows',rows,'created',created_count,'linked',linked_count);
end;
$$;

create function volunteer_private.release_referee_plan(target_club_id uuid,target_event_id uuid)
returns integer language plpgsql security definer set search_path='' as $$
declare result integer;
begin
  perform volunteer_private.require_referee_admin(target_club_id);
  perform 1 from volunteer_private.events where id=target_event_id and club_id=target_club_id and tournament_id is not null for update;
  if not found then raise exception 'Tournoi non autorisé' using errcode='42501'; end if;
  delete from public.referee_slot_assignments r using volunteer_private.referee_links l
  where l.club_id=target_club_id and l.event_id=target_event_id and r.id=l.official_id and r.starts_at>now() and volunteer_private.owns_referee(l,r);
  get diagnostics result=row_count;
  return result;
end;
$$;

create function public.admin_volunteer_referee_batches(target_club_id uuid,target_event_id uuid)
returns jsonb language sql stable security invoker set search_path='' as $$ select volunteer_private.referee_batches(target_club_id,target_event_id) $$;
create function public.admin_volunteer_referee_plan(target_club_id uuid,target_event_id uuid,apply_plan boolean default false,batch_starts timestamptz[] default null,prior_preview jsonb default '[]'::jsonb)
returns jsonb language sql security invoker set search_path='' as $$ select volunteer_private.referee_plan(target_club_id,target_event_id,apply_plan,batch_starts,prior_preview) $$;
create function public.admin_release_volunteer_referees(target_club_id uuid,target_event_id uuid)
returns integer language sql security invoker set search_path='' as $$ select volunteer_private.release_referee_plan(target_club_id,target_event_id) $$;
revoke all on function volunteer_private.require_referee_admin(uuid),volunteer_private.official_referee_eligible(uuid,uuid,uuid),volunteer_private.referee_batches(uuid,uuid),volunteer_private.referee_plan(uuid,uuid,boolean,timestamptz[],jsonb),volunteer_private.release_referee_plan(uuid,uuid),public.admin_volunteer_referee_batches(uuid,uuid),public.admin_volunteer_referee_plan(uuid,uuid,boolean,timestamptz[],jsonb),public.admin_release_volunteer_referees(uuid,uuid) from public,anon,authenticated;
grant execute on function volunteer_private.referee_batches(uuid,uuid),volunteer_private.referee_plan(uuid,uuid,boolean,timestamptz[],jsonb),volunteer_private.release_referee_plan(uuid,uuid),public.admin_volunteer_referee_batches(uuid,uuid),public.admin_volunteer_referee_plan(uuid,uuid,boolean,timestamptz[],jsonb),public.admin_release_volunteer_referees(uuid,uuid) to authenticated;
