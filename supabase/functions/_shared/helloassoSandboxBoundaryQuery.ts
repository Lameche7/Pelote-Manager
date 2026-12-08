// Fixed server-side translation to restricted sandbox database entry points.
// No SQL interpolation from browser input or provider payload.
import type { PrivateQuery } from "./helloassoPrivateDatabase.js";
import { createRestrictedHelloAssoQuery } from "./helloassoRestrictedQuery.js";
import { sandboxTournamentStatements } from "./helloassoSandboxOperationCatalog.js";

type Scope = keyof typeof sandboxTournamentStatements;
type Operation = {
  source: string;
  target: string;
  constants: readonly (readonly [number, string])[];
};

const operations: Record<Scope, readonly Operation[]> = {
  user: [
    {
      source:
        "select pilotoki_payment_private.resolve_sandbox_tournament_payment_route($1::uuid,$2::uuid) as value",
      target:
        "select pilotoki_payment_private.user_sandbox_ha_route($1::uuid,$2::uuid) as value",
      constants: [],
    },
    {
      source:
        "select pilotoki_payment_private.resolve_sandbox_tournament_payment_dispatch($1::uuid,$2::uuid) as value",
      target:
        "select pilotoki_payment_private.user_sandbox_ha_dispatch($1::uuid,$2::uuid) as value",
      constants: [],
    },
    {
      source:
        "select pilotoki_payment_private.get_sandbox_tournament_payment_return($1::uuid,$2::uuid) as value",
      target:
        "select pilotoki_payment_private.user_sandbox_ha_return($1::uuid,$2::uuid) as value",
      constants: [],
    },
    {
      source:
        "select pilotoki_payment_private.get_activity_payment_preferences($1::uuid,$2::uuid,$3::text) as value",
      target:
        "select pilotoki_payment_private.user_sandbox_ha_preferences($1::uuid,$2::uuid) as value",
      constants: [[2, "sandbox"]],
    },
    {
      source:
        "select pilotoki_payment_private.set_sandbox_activity_payment_preference($1::uuid,$2::uuid,$3::text,$4::text) as value",
      target:
        "select pilotoki_payment_private.user_sandbox_ha_select($1::uuid,$2::uuid) as value",
      constants: [
        [2, "tournament"],
        [3, "helloasso"],
      ],
    },
    {
      source:
        "select pilotoki_payment_private.clear_sandbox_tournament_helloasso_preference($1::uuid,$2::uuid) as value",
      target:
        "select pilotoki_payment_private.user_sandbox_ha_clear($1::uuid,$2::uuid) as value",
      constants: [],
    },
    {
      source:
        "select pilotoki_payment_private.prepare_helloasso_tournament_checkout($1::uuid,$2::uuid,$3::text) as value",
      target:
        "select pilotoki_payment_private.user_sandbox_ha_prepare($1::uuid,$2::uuid) as value",
      constants: [[2, "sandbox"]],
    },
    {
      source:
        "select pilotoki_payment_private.load_helloasso_checkout_credential($1::uuid,$2::uuid,$3::text,$4::text,$5::uuid) as value",
      target:
        "select pilotoki_payment_private.user_sandbox_ha_checkout_key($1::uuid,$2::uuid,$3::text,$4::uuid) as value",
      constants: [[2, "sandbox"]],
    },
    {
      source:
        "select pilotoki_payment_private.save_helloasso_tournament_checkout($1::uuid,$2::text,$3::text,$4::bigint,$5::text) as value",
      target:
        "select pilotoki_payment_private.user_sandbox_ha_save($1::uuid,$2::text,$3::bigint,$4::text) as value",
      constants: [[1, "sandbox"]],
    },
    {
      source:
        "select pilotoki_payment_private.mark_helloasso_checkout_uncertain($1::uuid,$2::text,$3::text) as value",
      target:
        "select pilotoki_payment_private.user_sandbox_ha_uncertain($1::uuid,$2::text) as value",
      constants: [[1, "sandbox"]],
    },
    {
      source:
        "select pilotoki_payment_private.load_helloasso_recovery_attempt($1::uuid,$2::uuid,$3::text) as value",
      target:
        "select pilotoki_payment_private.user_sandbox_ha_recovery($1::uuid,$2::uuid) as value",
      constants: [[2, "sandbox"]],
    },
    {
      source:
        "select pilotoki_payment_private.load_helloasso_inspection_credential($1::uuid,$2::uuid,$3::text,$4::text,$5::uuid,$6::bigint) as value",
      target:
        "select pilotoki_payment_private.user_sandbox_ha_inspection_key($1::uuid,$2::uuid,$3::text,$4::uuid,$5::bigint) as value",
      constants: [[2, "sandbox"]],
    },
    {
      source:
        "select pilotoki_payment_private.prepare_scoped_helloasso_tournament_refund($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::text) as value",
      target:
        "select pilotoki_payment_private.user_sandbox_ha_prepare_refund($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid) as value",
      constants: [[5, "sandbox"]],
    },
    {
      source:
        "select pilotoki_payment_private.list_sandbox_helloasso_refund_sources($1::uuid,$2::uuid,$3::uuid,$4::uuid) as value",
      target:
        "select pilotoki_payment_private.user_sandbox_ha_refund_sources($1::uuid,$2::uuid,$3::uuid,$4::uuid) as value",
      constants: [],
    },
    {
      source:
        "select pilotoki_payment_private.list_sandbox_helloasso_refund_history($1::uuid,$2::uuid,$3::uuid,$4::uuid) as value",
      target:
        "select pilotoki_payment_private.user_sandbox_ha_refund_history($1::uuid,$2::uuid,$3::uuid,$4::uuid) as value",
      constants: [],
    },
    {
      source:
        "select pilotoki_payment_private.claim_helloasso_refund_submission($1::uuid,$2::uuid,$3::uuid,$4::text) as value",
      target:
        "select pilotoki_payment_private.user_sandbox_ha_claim_refund($1::uuid,$2::uuid,$3::uuid) as value",
      constants: [[3, "sandbox"]],
    },
    {
      source:
        "select pilotoki_payment_private.load_helloasso_refund_submission_credential($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::text) as value",
      target:
        "select pilotoki_payment_private.user_sandbox_ha_refund_key($1::uuid,$2::uuid,$3::uuid,$4::uuid) as value",
      constants: [[4, "sandbox"]],
    },
    {
      source:
        "select pilotoki_payment_private.save_helloasso_refund_submission_outcome($1::uuid,$2::uuid,$3::uuid,$4::text,$5::text) as value",
      target:
        "select pilotoki_payment_private.user_sandbox_ha_refund_outcome($1::uuid,$2::uuid,$3::uuid,$4::text) as value",
      constants: [[3, "sandbox"]],
    },
  ],
  webhook: [
    {
      source:
        "select pilotoki_payment_private.enqueue_helloasso_tournament_verification($1::uuid,$2::text,$3::text) as value",
      target:
        "select pilotoki_payment_private.enqueue_sandbox_helloasso_webhook($1::uuid,$2::text) as value",
      constants: [[1, "sandbox"]],
    },
  ],
  maintenance: [
    {
      source:
        "select coalesce(jsonb_agg(to_jsonb(c)), '[]'::jsonb) as value from pilotoki_payment_private.claim_helloasso_tournament_verification($1::text,$2::integer) c",
      target:
        "select coalesce(jsonb_agg(to_jsonb(c)), '[]'::jsonb) as value from pilotoki_payment_private.claim_sandbox_ha_payment_checks($1::integer) c",
      constants: [[0, "sandbox"]],
    },
    {
      source:
        "select pilotoki_payment_private.finish_helloasso_tournament_verification($1::uuid,$2::bigint,$3::uuid,$4::boolean) as value",
      target:
        "select pilotoki_payment_private.finish_sandbox_ha_payment_check($1::uuid,$2::bigint,$3::uuid,$4::boolean) as value",
      constants: [],
    },
    {
      source:
        "select pilotoki_payment_private.load_sandbox_helloasso_verification_attempt($1::uuid,$2::bigint,$3::uuid) as value",
      target:
        "select pilotoki_payment_private.read_sandbox_ha_payment_check($1::uuid,$2::bigint,$3::uuid) as value",
      constants: [],
    },
    {
      source:
        "select pilotoki_payment_private.record_helloasso_verified_payment($1::uuid,$2::uuid,$3::uuid,$4::text,$5::text,$6::bigint,$7::bigint,$8::bigint,$9::integer,$10::bigint,$11::uuid) as value",
      target:
        "select pilotoki_payment_private.confirm_sandbox_ha_payment($1::uuid,$2::uuid,$3::uuid,$4::text,$5::bigint,$6::bigint,$7::bigint,$8::integer,$9::bigint,$10::uuid) as value",
      constants: [[3, "sandbox"]],
    },
    {
      source:
        "select pilotoki_payment_private.load_sandbox_helloasso_verification_credential($1::uuid,$2::bigint,$3::uuid) as value",
      target:
        "select pilotoki_payment_private.read_sandbox_ha_payment_key($1::uuid,$2::bigint,$3::uuid) as value",
      constants: [],
    },
    {
      source:
        "select pilotoki_payment_private.load_helloasso_refund_reconciliation($1::uuid,$2::uuid,$3::text) as value",
      target:
        "select pilotoki_payment_private.read_sandbox_ha_refund_check($1::uuid,$2::uuid) as value",
      constants: [[2, "sandbox"]],
    },
    {
      source:
        "select pilotoki_payment_private.load_helloasso_refund_reconciliation_credential($1::uuid,$2::uuid,$3::uuid,$4::text,$5::text,$6::uuid,$7::bigint,$8::bigint,$9::integer) as value",
      target:
        "select pilotoki_payment_private.read_sandbox_ha_refund_key($1::uuid,$2::uuid,$3::uuid,$4::text,$5::uuid,$6::bigint,$7::bigint,$8::integer) as value",
      constants: [[3, "sandbox"]],
    },
    {
      source:
        "select pilotoki_payment_private.record_helloasso_verified_refund($1::uuid,$2::uuid,$3::uuid,$4::text,$5::text,$6::bigint,$7::bigint,$8::integer,$9::timestamptz) as value",
      target:
        "select pilotoki_payment_private.confirm_sandbox_ha_refund($1::uuid,$2::uuid,$3::uuid,$4::text,$5::bigint,$6::bigint,$7::integer,$8::timestamptz) as value",
      constants: [[3, "sandbox"]],
    },
    {
      source:
        "select pilotoki_payment_private.claim_sandbox_helloasso_refund_checks($1::integer) as value",
      target:
        "select pilotoki_payment_private.claim_sandbox_ha_refund_checks($1::integer) as value",
      constants: [],
    },
  ],
};

export function createSandboxBoundaryQuery(config: {
  enabled: boolean;
  environment: "sandbox" | "production";
  scope: Scope;
  execute: PrivateQuery;
}): PrivateQuery {
  const entries = operations[config.scope];
  const bySource = new Map(entries.map((entry) => [entry.source, entry]));
  const execute = createRestrictedHelloAssoQuery({
    ...config,
    allowedStatements: entries.map((entry) => entry.target),
  });
  return createRestrictedHelloAssoQuery({
    ...config,
    allowedStatements: sandboxTournamentStatements[config.scope],
    execute: async (statement, parameters) => {
      const entry = bySource.get(statement);
      if (
        !entry ||
        entry.constants.some(([i, value]) => parameters[i] !== value)
      )
        throw new Error("Invalid sandbox operation scope");
      const args = parameters.filter(
        (_, i) => !entry.constants.some(([index]) => index === i),
      );
      return execute(entry.target, args);
    },
  });
}
