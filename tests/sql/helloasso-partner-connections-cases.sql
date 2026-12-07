-- PostgreSQL éphémère uniquement. Aucun identifiant réel.
begin;
set local role service_role;
do $check$
declare
  a uuid := '00000000-0000-0000-0000-000000000001';
  b uuid := '00000000-0000-0000-0000-000000000002';
begin
  insert into pilotoki_payment_private.helloasso_connections
    (club_id, environment, organization_slug, credential_ref)
  values
    (a, 'sandbox', 'ci-club-a', gen_random_uuid()),
    (a, 'production', 'ci-club-a', gen_random_uuid()),
    (b, 'production', 'ci-club-b', gen_random_uuid());

  begin
    update pilotoki_payment_private.helloasso_connections
      set organization_slug = 'ci-club-a'
      where club_id = b and environment = 'production';
    raise exception 'Shared beneficiary accepted' using errcode = 'XX000';
  exception when unique_violation then null; end;

  begin
    insert into pilotoki_payment_private.helloasso_connections
      (club_id, environment, organization_slug, credential_ref)
    values (a, 'production', 'ci-alternative', gen_random_uuid());
    raise exception 'Duplicate club connection accepted' using errcode = 'XX000';
  exception when unique_violation then null; end;

  begin
    update pilotoki_payment_private.helloasso_connections
      set charges_enabled = true where club_id = a and environment = 'production';
    raise exception 'Unverified charges enabled' using errcode = 'XX000';
  exception when check_violation then null; end;

  begin
    update pilotoki_payment_private.helloasso_connections
      set refunds_enabled = true where club_id = a and environment = 'production';
    raise exception 'Unverified refunds enabled' using errcode = 'XX000';
  exception when check_violation then null; end;

  update pilotoki_payment_private.helloasso_connections
    set verified_at = now(), charges_enabled = true
    where club_id = a and environment = 'production';

  begin
    update pilotoki_payment_private.helloasso_connections
      set disconnected_at = now() where club_id = a and environment = 'production';
    raise exception 'Disconnected account still enabled' using errcode = 'XX000';
  exception when check_violation then null; end;

  if exists (select 1 from pilotoki_payment_private.helloasso_connections
    where club_id = a and environment = 'sandbox' and charges_enabled) then
    raise exception 'Production enabled sandbox';
  end if;

  insert into pilotoki_payment_private.activity_preferences
    (club_id, environment, activity, provider)
  values
    (a, 'production', 'licence', 'helloasso'),
    (a, 'production', 'tournament', 'stripe'),
    (b, 'production', 'tournament', 'helloasso'),
    (a, 'sandbox', 'tournament', 'helloasso');

  if (select count(*) from pilotoki_payment_private.activity_preferences) <> 4 then
    raise exception 'Independent preferences not retained';
  end if;

  begin
    insert into pilotoki_payment_private.activity_preferences
      (club_id, environment, activity, provider)
    values (a, 'production', 'tournament', 'helloasso');
    raise exception 'Ambiguous provider accepted' using errcode = 'XX000';
  exception when unique_violation then null; end;

  begin
    insert into pilotoki_payment_private.activity_preferences
      (club_id, environment, activity, provider)
    values (b, 'production', 'reservation', 'unknown');
    raise exception 'Unknown provider accepted' using errcode = 'XX000';
  exception when check_violation then null; end;
end;
$check$;
reset role;

do $check$
declare
  actor text;
  relation text;
  privilege text;
begin
  foreach actor in array array['anon', 'authenticated'] loop
    if has_schema_privilege(actor, 'pilotoki_payment_private', 'USAGE') then
      raise exception 'Private schema exposed to %', actor;
    end if;
    foreach relation in array array[
      'pilotoki_payment_private.helloasso_connections',
      'pilotoki_payment_private.activity_preferences'
    ] loop
      foreach privilege in array array['SELECT', 'INSERT', 'UPDATE', 'DELETE'] loop
        if has_table_privilege(actor, relation, privilege) then
          raise exception 'Unexpected % access for % on %', privilege, actor, relation;
        end if;
      end loop;
    end loop;
  end loop;
end;
$check$;

set local role authenticated;
do $check$
begin
  begin
    perform 1 from pilotoki_payment_private.helloasso_connections;
    raise exception 'Authenticated direct read permitted' using errcode = 'XX000';
  exception when insufficient_privilege then null; end;
  begin
    update pilotoki_payment_private.activity_preferences set provider = 'stripe';
    raise exception 'Authenticated direct write permitted' using errcode = 'XX000';
  exception when insufficient_privilege then null; end;
end;
$check$;
reset role;
rollback;
