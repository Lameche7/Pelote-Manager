-- The registration-access guard takes SELECT FOR SHARE to serialize code changes.
-- PostgREST executes STABLE RPCs in read-only transactions, so this RPC must be
-- VOLATILE even though it does not modify tournament data. Keep the guard, row
-- lock, function body, and existing privileges intact.
alter function public.tournament_registration_busy_dates_v2(uuid, uuid, uuid, text) volatile;
notify pgrst, 'reload schema';
