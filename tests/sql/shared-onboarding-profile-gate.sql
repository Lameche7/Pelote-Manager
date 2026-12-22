\set ON_ERROR_STOP on
-- Reduced profile schema already has sport_player_id from refereeing tests.
-- Reproduce the hosted self-profile RLS and the original trigger coverage.
create type public.membership_status as enum ('pending','active','expired');
alter table public.profiles add column member_id uuid,
 add column membership_status public.membership_status not null default 'pending',
 add column membership_valid_until date, add column membership_validated_at timestamptz,
 add column membership_validated_by uuid;
create function public.protect_profile_membership() returns trigger
language plpgsql security definer as $body$begin return new; end$body$;
create trigger protect_profile_membership before insert or update of membership_status,membership_valid_until,membership_validated_at,membership_validated_by on public.profiles for each row execute function public.protect_profile_membership();
alter table public.profiles enable row level security;
create policy fixture_profile_read on public.profiles for select to authenticated using(id=auth.uid());
create policy fixture_profile_insert on public.profiles for insert to authenticated with check(id=auth.uid());
create policy fixture_profile_update on public.profiles for update to authenticated using(id=auth.uid()) with check(id=auth.uid());
grant select,insert,update on public.profiles to authenticated;
grant usage on schema auth to authenticated;
grant execute on function auth.uid(),auth.role() to authenticated;
\ir ../../supabase/onboarding/14_business_shared_profile_gate.draft.sql
\ir ../../supabase/onboarding/14_business_shared_profile_gate.draft.sql
begin;
insert into auth.users values ('00000000-0000-0000-0000-000000000016','profile-fixture@example.invalid',now());
set local role authenticated;
set local request.jwt.claim.role='authenticated';
set local request.jwt.claim.sub='00000000-0000-0000-0000-000000000016';
do $test$
begin
  begin
    insert into public.profiles(id,email,member_id) values(auth.uid(),'profile-fixture@example.invalid',gen_random_uuid());
    raise exception 'Unverified member link on profile creation';
  exception when insufficient_privilege then null; end;
  begin
    insert into public.profiles(id,email,sport_player_id) values(auth.uid(),'profile-fixture@example.invalid',gen_random_uuid());
    raise exception 'Unverified sport player link on profile creation';
  exception when insufficient_privilege then null; end;
  begin
    insert into public.profiles(id,email,membership_status) values(auth.uid(),'profile-fixture@example.invalid','active');
    raise exception 'Self validation on profile creation';
  exception when insufficient_privilege then null; end;
  insert into public.profiles(id,email) values(auth.uid(),'profile-fixture@example.invalid');
  update public.profiles set display_name='Normal profile update' where id=auth.uid();
  if not found then raise exception 'Normal profile update failed'; end if;
end
$test$;
-- Both historical and new local admins must use verified linking.
do $test$
declare actor uuid; affected integer;
begin
  foreach actor in array array['00000000-0000-0000-0000-000000000011'::uuid,'00000000-0000-0000-0000-000000000012'::uuid] loop
    perform set_config('request.jwt.claim.sub',actor::text,true);
    begin update public.profiles set member_id=gen_random_uuid() where id=actor;
      raise exception 'Direct member link allowed'; exception when insufficient_privilege then null; end;
    begin update public.profiles set sport_player_id=gen_random_uuid() where id=actor;
      raise exception 'Direct player link allowed'; exception when insufficient_privilege then null; end;
    begin update public.profiles set membership_status='active' where id=actor;
      raise exception 'Direct licence validation allowed'; exception when insufficient_privilege then null; end;
    update public.profiles set display_name='Local profile' where id=actor;
    get diagnostics affected=row_count;
    if affected<>1 then raise exception 'Ordinary profile edit refused'; end if;
    update public.profiles set display_name='Forbidden' where id='00000000-0000-0000-0000-000000000016';
    get diagnostics affected=row_count;
    if affected<>0 then raise exception 'Foreign profile edited'; end if;
  end loop;
end
$test$;
reset role;
-- Simulate the flags set by the already-authorized real linking RPCs.
-- This tests trigger compatibility, not the full identity matching workflow.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000016',true);
select set_config('app.allow_profile_member_link','on',true);
select set_config('app.allow_profile_sport_player_link','on',true);
update public.profiles set member_id=gen_random_uuid(),sport_player_id=gen_random_uuid()
where id=auth.uid();
do $test$
begin
 if not exists(select 1 from public.profiles where id=auth.uid() and member_id is not null and sport_player_id is not null) then raise exception 'Verified linking trigger rejected'; end if;
end
$test$;
rollback;
