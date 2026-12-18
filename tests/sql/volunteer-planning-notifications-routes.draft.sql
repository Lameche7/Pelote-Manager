-- Preserve the latest Network notification ownership and existing action links.
create or replace function public.list_my_notifications_v2()
returns table (
  delivery_id uuid,
  communication_id uuid,
  title text,
  body text,
  priority public.communication_priority,
  published_at timestamptz,
  expires_at timestamptz,
  read_at timestamptz,
  is_active boolean,
  action_url text
)
language sql stable security definer set search_path = ''
as $$
  select
    deliveries.id, communications.id, communications.title, communications.body,
    communications.priority, communications.published_at, communications.expires_at,
    deliveries.read_at,
    communications.status = 'published'
      and (communications.expires_at is null or communications.expires_at > now()),
    case
      when exists(select 1 from public.volunteer_notification_routes v where v.communication_id=communications.id) then '/mon-espace/missions'
      when championship_reminder.match_id is not null then
        format('/mon-espace/championnats?match=%s', championship_reminder.match_id)
      when payment_request.payment_id is not null then
        format('/reservations/paiement-part?paymentId=%s', payment_request.payment_id)
      when permanent_slot_reminder.occurrence_id is not null then '/mon-espace/creneaux-permanents'
      when reschedule_event.request_id is not null then '/mon-espace/tournois'
      when admin_event.tournament_id is not null then '/admin/tournois'
      when match_event.match_id is not null then format('/mon-espace/tournois?match=%s', match_event.match_id)
      when tournament_event.event_kind = 'planning_published' then '/mon-espace/tournois'
      when tournament_event.tournament_id is not null then format('/tournois/%s#inscription', tournament_event.tournament_id)
      when communications.title like 'Créneau libéré · %' then '/reservations'
      else null
    end
  from public.communication_deliveries as deliveries
  join public.club_communications as communications
    on communications.id = deliveries.communication_id and communications.club_id = deliveries.club_id
  left join public.championship_match_reminder_events as championship_reminder
    on championship_reminder.communication_id = communications.id
  left join public.reservation_payment_notification_events as payment_request
    on payment_request.communication_id = communications.id
  left join public.permanent_slot_reminder_events as permanent_slot_reminder
    on permanent_slot_reminder.communication_id = communications.id
  left join public.tournament_notification_events as tournament_event
    on tournament_event.communication_id = communications.id
  left join public.tournament_match_reminder_events as match_event
    on match_event.communication_id = communications.id
  left join public.tournament_admin_reminder_events as admin_event
    on admin_event.communication_id = communications.id
  left join public.tournament_reschedule_notification_events as reschedule_event
    on reschedule_event.communication_id = communications.id
  where (
      deliveries.profile_id_at_publication = auth.uid()
      or (
        deliveries.club_member_id is not null
        and deliveries.club_member_id =
          public.profile_club_member_id(auth.uid(), deliveries.club_id)
      )
    )
    and deliveries.deleted_at is null
    and communications.status in ('published', 'archived')
  order by communications.published_at desc nulls last, communications.id desc;
$$;

revoke all on function public.list_my_notifications_v2() from public, anon;
grant execute on function public.list_my_notifications_v2() to authenticated;

