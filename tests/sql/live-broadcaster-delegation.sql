-- Isolated PostgreSQL fixture: never run against the production project.
create role anon;
create role authenticated;
create schema auth;
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;
grant usage on schema auth to authenticated, anon;
create table public.clubs (id uuid primary key);
create table public.club_members (
  id uuid primary key, club_id uuid references public.clubs(id),
  first_name text, last_name text, is_active boolean not null
);
create table public.profiles (id uuid primary key, member_id uuid references public.club_members(id));
create table public.pilotoki_live_youtube_channel (id boolean primary key, channel_id text);
create table public.pilotoki_live_google_credentials (id boolean primary key, channel_id text);
create table public.club_admins (club_id uuid, profile_id uuid);
create function public.has_club_permission(target_club uuid, permission text)
returns boolean language sql stable security definer set search_path = '' as $$
  select permission = 'settings.manage' and exists(
    select 1 from public.club_admins where club_id = target_club and profile_id = auth.uid()
  )
$$;
insert into public.clubs values ('188029a8-3e6a-41cd-821f-01984a703552'), ('99999999-9999-4999-8999-999999999999');
insert into public.club_members values
  ('11111111-1111-4111-8111-111111111111','188029a8-3e6a-41cd-821f-01984a703552','A','Admin',true),
  ('22222222-2222-4222-8222-222222222222','188029a8-3e6a-41cd-821f-01984a703552','B','Bénévole',true),
  ('33333333-3333-4333-8333-333333333333','99999999-9999-4999-8999-999999999999','C','Autre',true),
  ('44444444-4444-4444-8444-444444444444','188029a8-3e6a-41cd-821f-01984a703552','D','Inactif',false);
insert into public.profiles select id,id from public.club_members;
insert into public.club_admins values
  ('188029a8-3e6a-41cd-821f-01984a703552','11111111-1111-4111-8111-111111111111'),
  ('99999999-9999-4999-8999-999999999999','33333333-3333-4333-8333-333333333333');
insert into public.pilotoki_live_youtube_channel values (true,'test-channel');
insert into public.pilotoki_live_google_credentials values (true,'test-channel');
\ir ../../supabase/migrations/20261210120000_live_broadcaster_delegation.sql

do $$
begin
  if has_table_privilege('authenticated','public.club_live_broadcasters','SELECT')
    or has_table_privilege('authenticated','public.club_live_broadcasters','INSERT')
    or has_function_privilege('anon','public.get_my_live_broadcaster_access()','EXECUTE')
    or has_function_privilege('anon','public.admin_list_live_broadcasters(uuid)','EXECUTE')
    or has_function_privilege('anon','public.admin_set_live_broadcaster(uuid,uuid,boolean,timestamptz,timestamptz)','EXECUTE')
  then raise exception 'Excessive privileges'; end if;
end $$;

set role authenticated;
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
do $$
begin
  if public.get_my_live_broadcaster_access() is not null then raise exception 'Unexpected implicit access'; end if;
  begin
    perform public.admin_set_live_broadcaster('188029a8-3e6a-41cd-821f-01984a703552','22222222-2222-4222-8222-222222222222',true);
    raise exception 'Self-grant was accepted';
  exception when insufficient_privilege then null; end;
  begin
    perform public.admin_list_live_broadcasters('188029a8-3e6a-41cd-821f-01984a703552');
    raise exception 'Operator can list accounts';
  exception when insufficient_privilege then null; end;
end $$;

select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
do $$
begin
  if jsonb_array_length(public.admin_list_live_broadcasters('188029a8-3e6a-41cd-821f-01984a703552')) <> 2 then
    raise exception 'Selector includes unrelated or inactive members';
  end if;
  begin
    perform public.admin_set_live_broadcaster('188029a8-3e6a-41cd-821f-01984a703552','33333333-3333-4333-8333-333333333333',true);
    raise exception 'Cross-club grant accepted';
  exception when insufficient_privilege then null; end;
  begin
    perform public.admin_set_live_broadcaster('188029a8-3e6a-41cd-821f-01984a703552','44444444-4444-4444-8444-444444444444',true);
    raise exception 'Inactive member grant accepted';
  exception when insufficient_privilege then null; end;
end $$;

select public.admin_set_live_broadcaster('188029a8-3e6a-41cd-821f-01984a703552','22222222-2222-4222-8222-222222222222',true,now()+interval '1 day',now()+interval '2 days');
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
do $$ begin
  if public.get_my_live_broadcaster_access() is not null then raise exception 'Future grant accepted'; end if;
end $$;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select public.admin_set_live_broadcaster('188029a8-3e6a-41cd-821f-01984a703552','22222222-2222-4222-8222-222222222222',true,now()-interval '1 hour',now()+interval '1 day');
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
do $$ begin
  if public.get_my_live_broadcaster_access()->>'club_id' is distinct from '188029a8-3e6a-41cd-821f-01984a703552' then raise exception 'Valid grant denied'; end if;
  if public.has_club_permission('188029a8-3e6a-41cd-821f-01984a703552','settings.manage') then raise exception 'Admin permission leaked'; end if;
end $$;
reset role;
update public.club_live_broadcasters set expires_at=now()-interval '1 minute';
set role authenticated;
do $$ begin
  if public.get_my_live_broadcaster_access() is not null then raise exception 'Expired grant accepted'; end if;
end $$;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select public.admin_set_live_broadcaster('188029a8-3e6a-41cd-821f-01984a703552','22222222-2222-4222-8222-222222222222',true);
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
do $$ begin
  if public.get_my_live_broadcaster_access() is null then raise exception 'Permanent grant denied'; end if;
end $$;
reset role;
update public.club_members set is_active=false where id='22222222-2222-4222-8222-222222222222';
set role authenticated;
do $$ begin
  if public.get_my_live_broadcaster_access() is not null then raise exception 'Inactive member retained access'; end if;
end $$;
reset role;
update public.club_members set is_active=true where id='22222222-2222-4222-8222-222222222222';
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select public.admin_set_live_broadcaster('188029a8-3e6a-41cd-821f-01984a703552','22222222-2222-4222-8222-222222222222',false);
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
do $$ begin
  if public.get_my_live_broadcaster_access() is not null then raise exception 'Revoked grant accepted'; end if;
end $$;
reset role;
