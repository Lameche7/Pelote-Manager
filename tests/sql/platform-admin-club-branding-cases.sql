-- Contract test: install the draft first. All temporary fixtures are rolled back.
begin;
-- Rollback-only contract test, synthetic users/clubs (no actual uploaded bytes).
insert into auth.users(id,email) values ('f34746a6-68f4-4ba0-9c01-c80ca1000001','platform-branding-test@example.invalid'),('f34746a6-68f4-4ba0-9c01-c80ca1000002','platform-branding-test2@example.invalid');
insert into public.clubs(id,name,slug) values
 ('f34746a6-68f4-4ba0-9c01-c80ca2000001','Temporary branding test A','temporary-branding-test-a'),
 ('f34746a6-68f4-4ba0-9c01-c80ca2000002','Temporary branding test B','temporary-branding-test-b');
insert into pilotoki_private.platform_admin_leases(business_user_id,club_id,expires_at) values
 ('f34746a6-68f4-4ba0-9c01-c80ca1000001','f34746a6-68f4-4ba0-9c01-c80ca2000001',now()+interval '4 minutes');
set local role authenticated;
select set_config('request.jwt.claim.sub','f34746a6-68f4-4ba0-9c01-c80ca1000001',true);
select set_config('request.jwt.claim.role','authenticated',true);
do $test$
begin
  begin
    perform public.platform_admin_set_club_branding_image('f34746a6-68f4-4ba0-9c01-c80ca2000002','logo',null,null);
    raise exception 'cross-club mutation accepted';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.platform_admin_set_club_branding_image('f34746a6-68f4-4ba0-9c01-c80ca2000001','logo','f34746a6-68f4-4ba0-9c01-c80ca2000001/dotation/platform-branding-logo-f34746a6-68f4-4ba0-9c01-c80ca3000001.png','https://kuvwagoshhxibhwxknij.supabase.co/storage/v1/object/public/club-media/f34746a6-68f4-4ba0-9c01-c80ca2000001/dotation/platform-branding-logo-f34746a6-68f4-4ba0-9c01-c80ca3000001.png');
    raise exception 'missing object accepted';
  exception when invalid_parameter_value then null;
  end;
  if public.platform_admin_set_club_branding_image('f34746a6-68f4-4ba0-9c01-c80ca2000001','logo',null,null)->>'id'
    is distinct from 'f34746a6-68f4-4ba0-9c01-c80ca2000001' then
    raise exception 'valid lease failed';
  end if;
  -- RLS policy test uses rollback-only placeholder metadata for an imaginary file.
  insert into storage.objects(bucket_id,name,owner_id,metadata) values
  ('club-media','f34746a6-68f4-4ba0-9c01-c80ca2000001/dotation/platform-branding-logo-f34746a6-68f4-4ba0-9c01-c80ca3000001.png','f34746a6-68f4-4ba0-9c01-c80ca1000001','{"mimetype":"image/png","size":1000}');
  begin
    insert into storage.objects(bucket_id,name,owner_id,metadata) values
    ('club-media','f34746a6-68f4-4ba0-9c01-c80ca2000002/dotation/platform-branding-logo-f34746a6-68f4-4ba0-9c01-c80ca3000002.png','f34746a6-68f4-4ba0-9c01-c80ca1000001','{"mimetype":"image/png","size":1000}');
    raise exception 'cross-club storage insert accepted';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into storage.objects(bucket_id,name,owner_id,metadata) values
    ('club-media','f34746a6-68f4-4ba0-9c01-c80ca2000001/partner/unsafe.png','f34746a6-68f4-4ba0-9c01-c80ca1000001','{"mimetype":"image/png","size":1000}');
    raise exception 'generic media insert accepted';
  exception when insufficient_privilege then null;
  end;
  if public.platform_admin_set_club_branding_image('f34746a6-68f4-4ba0-9c01-c80ca2000001','logo','f34746a6-68f4-4ba0-9c01-c80ca2000001/dotation/platform-branding-logo-f34746a6-68f4-4ba0-9c01-c80ca3000001.png','https://kuvwagoshhxibhwxknij.supabase.co/storage/v1/object/public/club-media/f34746a6-68f4-4ba0-9c01-c80ca2000001/dotation/platform-branding-logo-f34746a6-68f4-4ba0-9c01-c80ca3000001.png')->>'logo_url' is null then raise exception 'valid image not applied'; end if;
end $test$;
select set_config('request.jwt.claim.sub','f34746a6-68f4-4ba0-9c01-c80ca1000002',true);
do $test$ begin
  begin
    perform public.platform_admin_set_club_branding_image('f34746a6-68f4-4ba0-9c01-c80ca2000001','logo',null,null);
    raise exception 'other user inherited permission';
  exception when insufficient_privilege then null;
  end;
end $test$;
reset role;
update pilotoki_private.platform_admin_leases set expires_at=now()-interval '1 second' where business_user_id='f34746a6-68f4-4ba0-9c01-c80ca1000001';
set local role authenticated;
select set_config('request.jwt.claim.sub','f34746a6-68f4-4ba0-9c01-c80ca1000001',true);
do $test$ begin
  begin
    perform public.platform_admin_set_club_branding_image('f34746a6-68f4-4ba0-9c01-c80ca2000001','logo',null,null);
    raise exception 'expired lease accepted';
  exception when insufficient_privilege then null;
  end;
end $test$;
reset role;
rollback;
