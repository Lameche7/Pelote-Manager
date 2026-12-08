// Experimental fixed operation catalog for sandbox tournament services.
// This catalog does not grant PostgreSQL privileges.

export const userStatements = Object.freeze([
  "select pilotoki_payment_private.resolve_sandbox_tournament_payment_route($1::uuid,$2::uuid) as value",
  "select pilotoki_payment_private.resolve_sandbox_tournament_payment_dispatch($1::uuid,$2::uuid) as value",
  "select pilotoki_payment_private.get_sandbox_tournament_payment_return($1::uuid,$2::uuid) as value",
  "select pilotoki_payment_private.get_activity_payment_preferences($1::uuid,$2::uuid,$3::text) as value",
  "select pilotoki_payment_private.set_sandbox_activity_payment_preference($1::uuid,$2::uuid,$3::text,$4::text) as value",
  "select pilotoki_payment_private.clear_sandbox_tournament_helloasso_preference($1::uuid,$2::uuid) as value",
  "select pilotoki_payment_private.prepare_helloasso_tournament_checkout($1::uuid,$2::uuid,$3::text) as value",
  "select pilotoki_payment_private.load_helloasso_checkout_credential($1::uuid,$2::uuid,$3::text,$4::text,$5::uuid) as value",
  "select pilotoki_payment_private.save_helloasso_tournament_checkout($1::uuid,$2::text,$3::text,$4::bigint,$5::text) as value",
  "select pilotoki_payment_private.mark_helloasso_checkout_uncertain($1::uuid,$2::text,$3::text) as value",
  "select pilotoki_payment_private.load_helloasso_recovery_attempt($1::uuid,$2::uuid,$3::text) as value",
  "select pilotoki_payment_private.load_helloasso_inspection_credential($1::uuid,$2::uuid,$3::text,$4::text,$5::uuid,$6::bigint) as value",
  "select pilotoki_payment_private.prepare_scoped_helloasso_tournament_refund($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::text) as value",
  "select pilotoki_payment_private.list_sandbox_helloasso_refund_sources($1::uuid,$2::uuid,$3::uuid,$4::uuid) as value",
  "select pilotoki_payment_private.list_sandbox_helloasso_refund_history($1::uuid,$2::uuid,$3::uuid,$4::uuid) as value",
  "select pilotoki_payment_private.claim_helloasso_refund_submission($1::uuid,$2::uuid,$3::uuid,$4::text) as value",
  "select pilotoki_payment_private.load_helloasso_refund_submission_credential($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::text) as value",
  "select pilotoki_payment_private.save_helloasso_refund_submission_outcome($1::uuid,$2::uuid,$3::uuid,$4::text,$5::text) as value",
]);

export const webhookStatements = Object.freeze([
  "select pilotoki_payment_private.enqueue_helloasso_tournament_verification($1::uuid,$2::text,$3::text) as value",
]);

export const maintenanceStatements = Object.freeze([
  "select coalesce(jsonb_agg(to_jsonb(c)), '[]'::jsonb) as value from pilotoki_payment_private.claim_helloasso_tournament_verification($1::text,$2::integer) c",
  "select pilotoki_payment_private.finish_helloasso_tournament_verification($1::uuid,$2::bigint,$3::uuid,$4::boolean) as value",
  "select pilotoki_payment_private.load_sandbox_helloasso_verification_attempt($1::uuid,$2::bigint,$3::uuid) as value",
  "select pilotoki_payment_private.record_helloasso_verified_payment($1::uuid,$2::uuid,$3::uuid,$4::text,$5::text,$6::bigint,$7::bigint,$8::bigint,$9::integer,$10::bigint,$11::uuid) as value",
  "select pilotoki_payment_private.load_sandbox_helloasso_verification_credential($1::uuid,$2::bigint,$3::uuid) as value",
  "select pilotoki_payment_private.load_helloasso_refund_reconciliation($1::uuid,$2::uuid,$3::text) as value",
  "select pilotoki_payment_private.load_helloasso_refund_reconciliation_credential($1::uuid,$2::uuid,$3::uuid,$4::text,$5::text,$6::uuid,$7::bigint,$8::bigint,$9::integer) as value",
  "select pilotoki_payment_private.record_helloasso_verified_refund($1::uuid,$2::uuid,$3::uuid,$4::text,$5::text,$6::bigint,$7::bigint,$8::integer,$9::timestamptz) as value",
  "select pilotoki_payment_private.claim_sandbox_helloasso_refund_checks($1::integer) as value",
]);

export const sandboxTournamentStatements = Object.freeze({
  user: userStatements,
  webhook: webhookStatements,
  maintenance: maintenanceStatements,
});
