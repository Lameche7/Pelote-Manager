-- Reduced compile-time dependencies for candidate 04. Real volunteer
-- behavior remains exercised separately by the full volunteer workflow.
create table volunteer_private.events(id uuid primary key,club_id uuid,title text,ends_on date);
create table volunteer_private.shifts(id uuid primary key,club_id uuid,event_id uuid,post text,cancelled_at timestamptz,published_at timestamptz,starts_at timestamptz,ends_at timestamptz);
create table volunteer_private.assignments(id uuid primary key,grant_id uuid,grant_version bigint,profile_id uuid,revoked_at timestamptz);
create table volunteer_private.access_grants(id uuid primary key,club_id uuid,profile_id uuid,event_id uuid,posts text[],revoked_at timestamptz,grant_version bigint);
create table volunteer_private.availability_campaigns(club_id uuid,event_id uuid,closes_at timestamptz);
create table volunteer_private.availability_responses(club_id uuid,event_id uuid,profile_id uuid,starts_at timestamptz,ends_at timestamptz,available boolean,grant_id uuid,grant_version bigint,answered_at timestamptz,primary key(club_id,event_id,profile_id,starts_at,ends_at));
create table volunteer_private.notice_queue(communication_id uuid,club_id uuid,event_id uuid,profile_id uuid,delivered_at timestamptz,superseded_at timestamptz);
create table public.volunteer_notification_routes(communication_id uuid);
create table public.club_communications(id uuid primary key,club_id uuid,status text,expires_at timestamptz);
create function volunteer_private.tournament_sessions(uuid,uuid) returns table(starts_at timestamptz,ends_at timestamptz) language sql stable as $$select null::timestamptz,null::timestamptz where false$$;
create function volunteer_private.campaign_open(volunteer_private.availability_campaigns) returns boolean language sql stable as $$select false$$;
create function volunteer_private.response_valid(volunteer_private.availability_responses) returns boolean language sql stable as $$select false$$;
