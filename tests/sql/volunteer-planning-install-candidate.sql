-- ISOLATED TEST ONLY. No scheduler, webhook activation or production migration.
-- All dependencies (including explicit club permission guard) must be present.
\set ON_ERROR_STOP on
begin;
do $$
begin
  if to_regprocedure('public.my_club_has_permission(uuid,text)') is null then
    raise exception 'Missing explicit club permission guard';
  end if;
  if not exists (
    select 1 from pg_proc where oid=to_regprocedure('public.list_my_notifications_v2()')
    and md5(prosrc)='ddce4f105b18e433fce3b014d20ca1b7'
  ) then
    raise exception 'Notification route baseline missing or changed; review first';
  end if;
end $$;
\ir volunteer-access.draft.sql
\ir volunteer-planning.draft.sql
\ir volunteer-planning-tournament.draft.sql
\ir volunteer-planning-availability.draft.sql
\ir volunteer-planning-refereeing-links.draft.sql
\ir volunteer-planning-conflicts.draft.sql
\ir volunteer-planning-publication.draft.sql
\ir volunteer-planning-notifications.draft.sql
\ir volunteer-planning-notifications-routes.draft.sql
\ir volunteer-planning-exchanges.draft.sql
\ir volunteer-planning-refereeing.draft.sql
\ir volunteer-planning-print.draft.sql
commit;
