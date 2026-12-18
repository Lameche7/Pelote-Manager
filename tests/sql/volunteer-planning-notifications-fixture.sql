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
