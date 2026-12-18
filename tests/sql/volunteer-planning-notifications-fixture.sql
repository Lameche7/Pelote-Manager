-- Minimal isolated communication contract, including network profile ownership.
create role service_role nologin;
create type public.communication_priority as enum ('normal','important','urgent');
create type public.communication_status as enum ('draft','published','archived');
create type public.communication_email_status as enum ('unavailable','not_configured','pending','sent','failed');
create table public.club_communications(id uuid primary key default gen_random_uuid(),club_id uuid not null references public.clubs(id),title text not null,body text not null,priority public.communication_priority not null default 'normal',status public.communication_status not null default 'draft',show_on_home boolean not null default false,published_at timestamptz,expires_at timestamptz,archived_at timestamptz,updated_at timestamptz not null default now());
create table public.communication_deliveries(id uuid primary key default gen_random_uuid(),communication_id uuid not null references public.club_communications(id) on delete cascade,club_id uuid not null references public.clubs(id),club_member_id uuid references public.club_members(id),profile_id_at_publication uuid references public.profiles(id),email_snapshot text,email_status public.communication_email_status not null default 'unavailable',read_at timestamptz,deleted_at timestamptz);
create table public.communication_audit_log(id bigint generated always as identity primary key,club_id uuid not null,communication_id uuid not null,action text not null,actor_id uuid,new_data jsonb);
create table public.championship_match_reminder_events(communication_id uuid,match_id uuid);
create table public.reservation_payment_notification_events(communication_id uuid,payment_id uuid);
create table public.permanent_slot_reminder_events(communication_id uuid,occurrence_id uuid);
create table public.tournament_notification_events(communication_id uuid,event_kind text,tournament_id uuid);
create table public.tournament_match_reminder_events(communication_id uuid,match_id uuid);
create table public.tournament_admin_reminder_events(communication_id uuid,tournament_id uuid);
create table public.tournament_reschedule_notification_events(communication_id uuid,request_id uuid);
create function public.profile_club_member_id(target_profile uuid,target_club uuid) returns uuid language sql stable set search_path='' as $$ select m.id from public.club_members m join public.profiles p on p.member_id=m.id where p.id=target_profile and m.club_id=target_club limit 1 $$;

-- Production write-target constraints, defaults and uniqueness (no credentials,
-- webhook configuration or real data). No outbound webhook is installed.
alter table public.club_communications
  add column created_by uuid references public.profiles(id),
  add column updated_by uuid references public.profiles(id),
  add column created_at timestamptz not null default now(),
  add constraint club_communications_body_check check(btrim(body)<>''),
  add constraint club_communications_title_check check(btrim(title)<>''),
  add constraint club_communications_check check((status='draft')=((published_at is null) and (archived_at is null))),
  add constraint club_communications_check1 check((status='published')=((published_at is not null) and (archived_at is null))),
  add constraint club_communications_check2 check(status<>'archived' or archived_at is not null),
  add constraint club_communications_check3 check(expires_at is null or published_at is null or expires_at>published_at);
alter table public.communication_deliveries
  add column created_at timestamptz not null default now(),
  add column updated_at timestamptz not null default now(),
  add constraint communication_deliveries_recipient_check check(club_member_id is not null or profile_id_at_publication is not null),
  add constraint communication_deliveries_communication_id_club_member_id_key unique(communication_id,club_member_id);
create unique index communication_deliveries_external_profile_unique on public.communication_deliveries(communication_id,profile_id_at_publication) where club_member_id is null and profile_id_at_publication is not null;
alter table public.communication_audit_log
  add column previous_data jsonb,
  add column created_at timestamptz not null default now(),
  add constraint communication_audit_log_action_check check(action in ('created','updated','published','archived'));
alter table public.club_communications enable row level security;
alter table public.communication_deliveries enable row level security;
alter table public.communication_audit_log enable row level security;

-- Actual pre-existing function body, checked without reading notification rows.
CREATE OR REPLACE FUNCTION public.list_my_notifications_v2()
 RETURNS TABLE(delivery_id uuid, communication_id uuid, title text, body text, priority communication_priority, published_at timestamp with time zone, expires_at timestamp with time zone, read_at timestamp with time zone, is_active boolean, action_url text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select
    deliveries.id, communications.id, communications.title, communications.body,
    communications.priority, communications.published_at, communications.expires_at,
    deliveries.read_at,
    communications.status = 'published'
      and (communications.expires_at is null or communications.expires_at > now()),
    case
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
$function$;
revoke all on function public.list_my_notifications_v2() from public,anon;
grant execute on function public.list_my_notifications_v2() to authenticated,service_role;
