-- Guard admin finals notices at the common dispatch boundary, including retries.
begin;

create or replace function public.notify_tournament_final_admin_auto_outcome(
  target_match_id uuid
)
returns void language plpgsql security definer set search_path=''
as $function$
declare
  target record;
  final_state text;
  message_id uuid;
  recipient_count integer;
begin
  select m.*,t.club_id,t.name tournament_name,s.name series_name,
    p.play_date,p.starts_at,p.source planning_source,r.name resource_name,
    r.timezone resource_timezone,t.timezone tournament_timezone,t.finals_ends_on,
    e.match_id is not null as published
  into target
  from public.tournament_matches m
  join public.tournaments t on t.id=m.tournament_id
  join public.tournament_series s on s.id=m.series_id
  left join public.tournament_match_planning p on p.match_id=m.id
  left join public.reservable_resources r on r.id=p.resource_id
  left join public.tournament_match_events e on e.match_id=m.id
  where m.id=target_match_id and m.phase='finals'
    and m.team_a_id is not null and m.team_b_id is not null
    and t.status in ('planning_published','in_progress')
    and not exists (
      select 1 from public.tournament_match_results result
      where result.match_id=m.id and result.status='validated'
    );
  if not found then return; end if;
  -- Never send a scheduling notice for a completed or elapsed fixture.
  -- Published events must have a concrete future slot.
  if target.play_date is not null and (
    target.starts_at is null or target.resource_timezone is null or
    public.tournament_planning_starts_at(
      target.play_date,target.starts_at,target.resource_timezone
    )<=now()
  ) then return; end if;
  if target.published and target.play_date is null then return; end if;
  if target.finals_ends_on is not null
    and target.finals_ends_on<(now() at time zone target.tournament_timezone)::date
    then return; end if;
  final_state:=case when target.published then 'scheduled' else 'blocked' end;

  if exists(select 1 from public.tournament_final_admin_auto_outcomes o
    where o.match_id=target_match_id and o.outcome=final_state) then return; end if;

  insert into public.tournament_final_admin_auto_outcomes(match_id,outcome)
  values(target_match_id,final_state) on conflict do nothing;
  if not found then return; end if;

  -- An admin must receive the message even if the players have already
  -- received their own (separate) match publication notification.
  insert into public.club_communications(
    club_id,title,body,priority,status,show_on_home,expires_at,created_by,updated_by
  ) values(
    target.club_id,
    case when final_state='scheduled'
      then 'Phase finale programmée : ' else 'Phase finale à programmer : ' end
      ||target.series_name,
    concat(
      target.tournament_name,' · ',
      public.tournament_team_public_label(target.team_a_id),' contre ',
      public.tournament_team_public_label(target.team_b_id),
      case when final_state='scheduled'
        then concat(' : partie ',
          case when target.planning_source='generated' then 'automatiquement ' else '' end,
          'programmée le ',
          to_char(target.play_date,'DD/MM/YYYY'),' à ',
          to_char(target.starts_at,'HH24:MI'),' sur ',target.resource_name,'.')
        else ' : aucun créneau compatible confirmé. Intervention administrateur requise.'
      end
    ),
    'important','draft',false,now()+interval '20 days',null,null
  ) returning id into message_id;

  with recipients as (
    select distinct membership.profile_id,
      member.id club_member_id,
      coalesce(nullif(btrim(member.email),''),nullif(btrim(profile.email),'')) email_snapshot
    from public.club_memberships membership
    join public.club_role_permissions permission
      on permission.role_id=membership.role_id
      and permission.permission_key='tournaments.manage'
    join public.profiles profile on profile.id=membership.profile_id
    left join public.club_members member
      on member.id=profile.member_id and member.club_id=target.club_id
      and member.is_active
    where membership.club_id=target.club_id
  )
  insert into public.communication_deliveries(
    communication_id,club_id,club_member_id,
    profile_id_at_publication,email_snapshot,email_status
  )
  select message_id,target.club_id,club_member_id,profile_id,email_snapshot,
    case when email_snapshot is null then 'unavailable'::public.communication_email_status
      else 'not_configured'::public.communication_email_status end
  from recipients
  on conflict do nothing;
  get diagnostics recipient_count=row_count;
  if recipient_count=0 then
    delete from public.tournament_final_admin_auto_outcomes
      where match_id=target_match_id and outcome=final_state;
    delete from public.club_communications where id=message_id;
    return;
  end if;

  update public.tournament_final_admin_auto_outcomes
  set communication_id=message_id
  where match_id=target_match_id and outcome=final_state;
  update public.club_communications
  set status='published',published_at=now(),updated_at=now()
  where id=message_id;
end;
$function$;
revoke all on function public.notify_tournament_final_admin_auto_outcome(uuid)
from public,anon,authenticated;

-- A blocked fixture may later be published by an administrator. Resolve the
-- notice at publication, not at the next result validation. Defer until the
-- transaction has written the planning row and all related data.
create or replace function public.notify_final_admin_after_match_publication()
returns trigger language plpgsql security definer set search_path=''
as $function$
begin
  if exists (
    select 1 from public.tournament_final_admin_auto_outcomes notice
    where notice.match_id=new.match_id and notice.outcome='blocked'
  ) and exists (
    select 1 from public.tournament_match_events linked
    where linked.match_id=new.match_id and linked.event_id=new.event_id
  ) then
    begin
      perform public.notify_tournament_final_admin_auto_outcome(new.match_id);
    exception when others then
      raise warning 'Unable to notify admins for finals publication %: %',
        new.match_id,sqlerrm;
    end;
  end if;
  return new;
end;
$function$;
revoke all on function public.notify_final_admin_after_match_publication()
from public,anon,authenticated;

create constraint trigger tournament_final_admin_notice_after_publication
after insert on public.tournament_match_events
deferrable initially deferred for each row
execute function public.notify_final_admin_after_match_publication();

commit;
