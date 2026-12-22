\set ON_ERROR_STOP on
-- Disposable synthetic fixture. Column types/defaults and enums match the
-- hosted schema at review time. It is not a full constraint/trigger/RLS dump.
create role anon;
create role authenticated;
create role service_role;
create schema auth;
create schema pilotoki_private;
create schema extensions;
create extension unaccent with schema extensions;
create function auth.uid() returns uuid language sql stable as $$
 select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
create function public.admin_current_club_id() returns uuid language sql stable as $$
 select case when auth.uid()='10000000-0000-0000-0000-000000000001' then '00000000-0000-0000-0000-000000000001'::uuid end
$$;
create function public.has_club_permission(uuid,text) returns boolean language sql stable as $$
 select coalesce(auth.uid()='10000000-0000-0000-0000-000000000001' and $1='00000000-0000-0000-0000-000000000001',false)
$$;
create type public.membership_status as enum ('pending','active','expired','suspended');
create type public.tournament_goal_average_mode as enum ('point_difference','point_difference_per_match');
create type public.tournament_match_format as enum ('single_game','best_of_three_sets');
create type public.tournament_player_role as enum ('front','back');
create type public.tournament_ranking_mode as enum ('total_points','points_per_match');
create type public.tournament_status as enum ('preparation','configuration','registrations_open','registrations_closed','pools_generated','pools_validated','planning_generated','planning_published','in_progress','completed','archived','cancelled');
create type public.tournament_team_status as enum ('pending','accepted','rejected','withdrawn');
create type public.user_role as enum ('visitor','user','member','admin');
create table public.club_members (
  "id" uuid default gen_random_uuid() not null primary key,
  "licence_number" text not null,
  "last_name" text not null,
  "first_name" text not null,
  "birth_date" date not null,
  "email" text,
  "phone" text,
  "gender" text not null,
  "is_active" boolean default true not null,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null,
  "club_id" uuid not null,
  "licence_number_normalized" text not null,
  "last_name_normalized" text not null,
  "first_name_normalized" text not null,
  "sport_player_id" uuid
);
create table public.club_seasons (
  "id" uuid default gen_random_uuid() not null primary key,
  "club_id" uuid not null,
  "name" text not null,
  "starts_on" date not null,
  "ends_on" date not null,
  "is_active" boolean default false not null,
  "created_at" timestamp with time zone default now() not null
);
create table public.clubs (
  "id" uuid default gen_random_uuid() not null primary key,
  "name" text not null,
  "slug" text not null,
  "logo_url" text,
  "address" text,
  "phone" text,
  "email" text,
  "website" text,
  "social_links" text,
  "affiliation_number" text,
  "notes" text,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null,
  "hero_image_url" text,
  "primary_color" text default '#0F3D2E'::text not null,
  "secondary_color" text default '#1E5AA8'::text not null,
  "accent_color" text default '#B22525'::text not null,
  "neutral_color" text default '#6B7280'::text not null,
  "founded_year" text,
  "tagline" text,
  "presentation_title" text,
  "presentation_text" text
);
create table public.external_errebot_participants (
  "tournament_id" uuid not null,
  "profile_id" uuid not null,
  "external_team_id" text not null
);
create table public.external_errebot_tournaments (
  "id" uuid default gen_random_uuid() not null primary key,
  "club_id" uuid not null,
  "source_hash" text not null,
  "title" text not null,
  "venue_name" text not null,
  "content" jsonb not null,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null
);
create table public.profiles (
  "id" uuid not null primary key,
  "email" text not null,
  "first_name" text,
  "last_name" text,
  "display_name" text,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null,
  "role" user_role default 'visitor'::user_role not null,
  "membership_status" membership_status default 'pending'::membership_status not null,
  "membership_valid_until" date,
  "membership_validated_at" timestamp with time zone,
  "membership_validated_by" uuid,
  "member_id" uuid,
  "sport_player_id" uuid
);
create table public.reservable_resources (
  "id" uuid default gen_random_uuid() not null primary key,
  "name" text not null,
  "description" text,
  "timezone" text default 'Europe/Paris'::text not null,
  "is_active" boolean default true not null,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null,
  "club_id" uuid not null
);
create table public.tournament_audit_log (
  "id" uuid default gen_random_uuid() not null primary key,
  "tournament_id" uuid not null,
  "action" text not null,
  "before_status" tournament_status,
  "after_status" tournament_status,
  "payload" jsonb default '{}'::jsonb not null,
  "created_by" uuid,
  "created_at" timestamp with time zone default now() not null
);
create table public.tournament_external_player_identities (
  "id" uuid default gen_random_uuid() not null primary key,
  "source" text default 'errebot'::text not null,
  "first_name" text not null,
  "last_name" text not null,
  "phone" text default ''::text not null,
  "first_name_normalized" text not null,
  "last_name_normalized" text not null,
  "phone_normalized" text default ''::text not null,
  "profile_id" uuid,
  "member_id" uuid,
  "status" text default 'unmatched'::text not null,
  "verification_method" text,
  "verified_at" timestamp with time zone,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null,
  "verified_by" uuid
);
create table public.tournament_import_fixture_refs (
  "import_id" uuid not null,
  "match_id" uuid not null,
  "series_name" text not null,
  "external_pool_name" text not null,
  "team_a_external_id" text not null,
  "team_b_external_id" text not null,
  "play_date" date not null,
  "starts_at" time without time zone not null,
  "source_score_a" integer,
  "source_score_b" integer,
  "created_at" timestamp with time zone default now() not null
);
create table public.tournament_import_pool_refs (
  "import_id" uuid not null,
  "pool_id" uuid not null,
  "series_name" text not null,
  "external_pool_name" text not null,
  "created_at" timestamp with time zone default now() not null
);
create table public.tournament_import_team_refs (
  "import_id" uuid not null,
  "team_id" uuid not null,
  "external_team_id" text not null,
  "created_at" timestamp with time zone default now() not null
);
create table public.tournament_imports (
  "id" uuid default gen_random_uuid() not null primary key,
  "club_id" uuid not null,
  "tournament_id" uuid,
  "source" text default 'errebot'::text not null,
  "source_file_name" text not null,
  "source_file_size" bigint default 0 not null,
  "source_file_hash" text not null,
  "parser_version" text default 'errebot-pdf-v1'::text not null,
  "status" text default 'draft'::text not null,
  "summary" jsonb default '{}'::jsonb not null,
  "error_message" text,
  "created_by" uuid default auth.uid(),
  "created_at" timestamp with time zone default now() not null,
  "validated_at" timestamp with time zone,
  "imported_at" timestamp with time zone
);
create table public.tournament_match_planning (
  "match_id" uuid not null,
  "tournament_id" uuid not null,
  "resource_id" uuid not null,
  "play_date" date not null,
  "starts_at" time without time zone not null,
  "ends_at" time without time zone not null,
  "source" text default 'generated'::text not null,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null
);
create table public.tournament_matches (
  "id" uuid default gen_random_uuid() not null primary key,
  "tournament_id" uuid not null,
  "pool_id" uuid,
  "series_id" uuid not null,
  "team_a_id" uuid not null,
  "team_b_id" uuid not null,
  "display_order" integer not null,
  "status" text default 'to_schedule'::text not null,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null,
  "phase" text default 'pools'::text not null,
  "final_round" text,
  "final_round_number" integer,
  "final_seed_a" integer,
  "final_seed_b" integer
);
create table public.tournament_play_windows (
  "id" uuid default gen_random_uuid() not null primary key,
  "tournament_id" uuid not null,
  "weekday" smallint not null,
  "opens_at" time without time zone not null,
  "closes_at" time without time zone not null,
  "display_order" integer default 0 not null,
  "created_at" timestamp with time zone default now() not null
);
create table public.tournament_pool_teams (
  "pool_id" uuid not null,
  "team_id" uuid not null,
  "display_order" integer not null,
  "is_locked" boolean default false not null,
  "created_at" timestamp with time zone default now() not null
);
create table public.tournament_pools (
  "id" uuid default gen_random_uuid() not null primary key,
  "tournament_id" uuid not null,
  "series_id" uuid not null,
  "display_order" integer not null,
  "target_size" smallint not null,
  "is_locked" boolean default false not null,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null
);
create table public.tournament_resources (
  "tournament_id" uuid not null,
  "resource_id" uuid not null,
  "display_order" integer default 0 not null
);
create table public.tournament_series (
  "id" uuid default gen_random_uuid() not null primary key,
  "tournament_id" uuid not null,
  "name" text not null,
  "display_order" integer default 0 not null,
  "capacity" integer default 0 not null,
  "enabled" boolean default true not null,
  "created_at" timestamp with time zone default now() not null,
  "color" text default '#2563EB'::text not null,
  "finals_qualifier_count" integer default 0 not null,
  "finals_cross_pools" boolean default false not null
);
create table public.tournament_sporting_rules (
  "tournament_id" uuid not null,
  "match_format" tournament_match_format default 'best_of_three_sets'::tournament_match_format not null,
  "single_game_points" integer default 35 not null,
  "main_set_points" integer default 20 not null,
  "deciding_set_points" integer default 10 not null,
  "base_win_points" integer default 3 not null,
  "base_loss_points" integer default 1 not null,
  "offensive_bonus_points" integer default 1 not null,
  "defensive_bonus_points" integer default 1 not null,
  "offensive_bonus_margin" integer default 10 not null,
  "defensive_bonus_margin" integer default 5 not null,
  "ranking_mode" tournament_ranking_mode default 'points_per_match'::tournament_ranking_mode not null,
  "goal_average_mode" tournament_goal_average_mode default 'point_difference_per_match'::tournament_goal_average_mode not null,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null,
  "specialty" text
);
create table public.tournament_team_players (
  "id" uuid default gen_random_uuid() not null primary key,
  "team_id" uuid not null,
  "tournament_id" uuid not null,
  "member_id" uuid,
  "role" tournament_player_role not null,
  "first_name" text not null,
  "last_name" text not null,
  "email" text default ''::text not null,
  "phone" text default ''::text not null,
  "display_order" smallint not null,
  "club_name" text default ''::text not null,
  "external_identity_id" uuid,
  "nickname" text default ''::text not null
);
create table public.tournament_teams (
  "id" uuid default gen_random_uuid() not null primary key,
  "tournament_id" uuid not null,
  "series_id" uuid not null,
  "status" tournament_team_status default 'pending'::tournament_team_status not null,
  "contact_email" text not null,
  "contact_phone" text default ''::text not null,
  "comments" text default ''::text not null,
  "submitted_by" uuid,
  "created_by" uuid,
  "validated_by" uuid,
  "registered_at" timestamp with time zone default now() not null,
  "validated_at" timestamp with time zone,
  "updated_at" timestamp with time zone default now() not null,
  "registration_price_cents" integer not null
);
create table public.tournaments (
  "id" uuid default gen_random_uuid() not null primary key,
  "club_id" uuid not null,
  "season_id" uuid not null,
  "name" text not null,
  "description" text default ''::text not null,
  "rules" text default ''::text not null,
  "starts_on" date not null,
  "ends_on" date not null,
  "registration_opens_at" timestamp with time zone not null,
  "registration_closes_at" timestamp with time zone not null,
  "status" tournament_status default 'preparation'::tournament_status not null,
  "timezone" text default 'Europe/Paris'::text not null,
  "created_by" uuid,
  "updated_by" uuid,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null,
  "minimum_availability_slots" integer default 65 not null,
  "minimum_weekend_availability_slots" integer default 0 not null,
  "slot_duration_minutes" integer default 60 not null,
  "pool_starts_on" date not null,
  "pool_ends_on" date not null,
  "finals_starts_on" date,
  "finals_ends_on" date,
  "minimum_finals_availability_slots" integer default 35 not null,
  "registration_fee_cents" integer default 0 not null,
  "refereeing_enabled" boolean default false not null,
  "finals_auto_advance_enabled" boolean default true not null,
  "audience" text default 'external'::text not null,
  "network_opening_notification" boolean default true not null,
  "audience_opening_managed" boolean default true not null
);
create table pilotoki_private.platform_admin_leases(business_user_id uuid, club_id uuid, revoked_at timestamptz, expires_at timestamptz);
create table pilotoki_private.club_module_profiles(club_id uuid primary key, modules jsonb);
create table pilotoki_private.shared_club_onboardings(club_id uuid primary key, access_paused boolean not null default false);
create unique index fixture_one_active_season on public.club_seasons(club_id) where is_active;
create unique index fixture_unique_season_name on public.club_seasons(club_id,name);
create unique index fixture_unique_resource_name on public.reservable_resources(lower(name)) where is_active;
create unique index fixture_errebot_import_key on public.tournament_imports(club_id,source,source_file_hash);
create unique index fixture_external_import_key on public.external_errebot_tournaments(club_id,source_hash);
create unique index fixture_external_participant_key on public.external_errebot_participants(tournament_id,profile_id,external_team_id);
create unique index fixture_identity_key on public.tournament_external_player_identities(source,last_name_normalized,first_name_normalized,phone_normalized) where phone_normalized<>'';
CREATE OR REPLACE FUNCTION public.club_member_profile_id(target_member_id uuid)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select profile.id
  from public.club_members as member
  join public.profiles as profile
    on (
      member.sport_player_id is not null
      and profile.sport_player_id = member.sport_player_id
    )
    or (
      profile.sport_player_id is null
      and profile.member_id = member.id
    )
  where member.id = target_member_id
  order by
    case when member.sport_player_id is not null
      and profile.sport_player_id = member.sport_player_id then 0 else 1 end,
    profile.updated_at desc,
    profile.id
  limit 1;
$function$;
CREATE OR REPLACE FUNCTION pilotoki_private.has_active_platform_lease(user_id uuid, target_club_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select user_id is not null and target_club_id is not null and exists (
    select 1 from pilotoki_private.platform_admin_leases lease
    where lease.business_user_id = user_id
      and lease.club_id = target_club_id
      and lease.revoked_at is null
      and lease.expires_at > now()
  );
$function$;
CREATE OR REPLACE FUNCTION public.normalize_member_identity(value text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE STRICT
 SET search_path TO ''
AS $function$ select upper(regexp_replace(extensions.unaccent(value), '[[:space:]''’\-]+', '', 'g')) $function$;
CREATE OR REPLACE FUNCTION public.normalize_member_licence(value text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE STRICT
 SET search_path TO ''
AS $function$ select upper(regexp_replace(btrim(value), '\s+', '', 'g')) $function$;
CREATE OR REPLACE FUNCTION public.normalize_tournament_phone(value text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  with cleaned as (
    select regexp_replace(coalesce(value, ''), '[^0-9]+', '', 'g') as digits
  )
  select case
    when digits = '' then ''
    when digits ~ '^0033[0-9]{9}$' then '+33' || substring(digits from 5)
    when digits ~ '^33[0-9]{9}$' then '+33' || substring(digits from 3)
    when digits ~ '^0[0-9]{9}$' then '+33' || substring(digits from 2)
    else '+' || digits
  end
  from cleaned;
$function$;
CREATE OR REPLACE FUNCTION pilotoki_private.shared_club_module_enabled(target_club_id uuid, module_key text)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select case
    when target_club_id is null or module_key is null
      or module_key not in ('tournaments','tournamentPlanning','registrations',
        'tournamentRefereeing','payments','communication','reservations',
        'championships','licences','tv','live','volunteers') then false
    when not exists (
      select 1 from pilotoki_private.shared_club_onboardings
      where club_id=target_club_id
    ) then true
    when exists(select 1 from pilotoki_private.shared_club_onboardings
      where club_id=target_club_id and access_paused) then false
    else coalesce((
      select modules->module_key = 'true'::jsonb
      from pilotoki_private.club_module_profiles where club_id=target_club_id
    ), false)
  end;
$function$;
CREATE OR REPLACE FUNCTION public.tournament_pools_are_complete(target_tournament_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select
    exists (
      select 1
      from public.tournaments as tournament
      where tournament.id = target_tournament_id
    )
    and not exists (
      select 1
      from public.tournament_pools as pool
      left join lateral (
        select count(*)::integer as team_count
        from public.tournament_pool_teams as assignment
        where assignment.pool_id = pool.id
      ) as stats on true
      where pool.tournament_id = target_tournament_id
        and (
          pool.target_size not in (3, 4, 5, 6)
          or stats.team_count <> pool.target_size
        )
    )
    and not exists (
      select 1
      from public.tournament_pool_teams as assignment
      join public.tournament_pools as pool on pool.id = assignment.pool_id
      join public.tournament_teams as team on team.id = assignment.team_id
      where pool.tournament_id = target_tournament_id
        and (
          team.tournament_id <> target_tournament_id
          or team.series_id <> pool.series_id
          or team.status <> 'accepted'
        )
    )
    and not exists (
      select 1
      from public.tournament_teams as team
      where team.tournament_id = target_tournament_id
        and team.status = 'accepted'
        and not exists (
          select 1
          from public.tournament_pool_teams as assignment
          join public.tournament_pools as pool on pool.id = assignment.pool_id
          where assignment.team_id = team.id
            and pool.tournament_id = target_tournament_id
        )
    )
    and not exists (
      select 1
      from public.tournament_pools as pool
      where pool.tournament_id = target_tournament_id
        and not exists (
          select 1
          from public.tournament_series as series
          where series.id = pool.series_id
            and series.tournament_id = target_tournament_id
            and series.enabled
        )
    );
$function$;
CREATE OR REPLACE FUNCTION public.capture_tournament_registration_price()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if tg_op='INSERT' then
    select coalesce(t.registration_fee_cents,0) into new.registration_price_cents
      from public.tournaments t where t.id=new.tournament_id for share;
    if not found then raise exception 'Tournament not found' using errcode='23503'; end if;
  elsif new.registration_price_cents is distinct from old.registration_price_cents
    or new.tournament_id is distinct from old.tournament_id then
    raise exception 'Registration price and tournament are immutable' using errcode='23514';
  end if;
  return new;
end;
$function$;
create trigger capture_tournament_registration_price before insert or update of registration_price_cents,tournament_id on public.tournament_teams for each row execute function public.capture_tournament_registration_price();
-- Reduced trigger equivalents used only by the synthetic test.
create function public.fixture_identity_normalize() returns trigger language plpgsql as $$
begin
 new.first_name_normalized:=public.normalize_member_identity(new.first_name);
 new.last_name_normalized:=public.normalize_member_identity(new.last_name);
 new.phone_normalized:=public.normalize_tournament_phone(new.phone);
 return new;
end $$;
create trigger fixture_identity_normalize before insert or update on public.tournament_external_player_identities for each row execute function public.fixture_identity_normalize();
create function public.fixture_sporting_rules() returns trigger language plpgsql as $$
begin insert into public.tournament_sporting_rules(tournament_id) values(new.id);return new;end $$;
create trigger fixture_sporting_rules after insert on public.tournaments for each row execute function public.fixture_sporting_rules();
insert into public.clubs(id,name,slug) values
 ('00000000-0000-0000-0000-000000000001','Lourdes fictif','a'),
 ('00000000-0000-0000-0000-000000000002','Ger fictif','b'),
 ('00000000-0000-0000-0000-000000000003','Autre fictif','c');
insert into pilotoki_private.club_module_profiles values
 ('00000000-0000-0000-0000-000000000002','{"tournaments":true}'),
 ('00000000-0000-0000-0000-000000000003','{"tournaments":false}');
insert into pilotoki_private.platform_admin_leases values
 ('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002',null,now()+interval '1 hour');
