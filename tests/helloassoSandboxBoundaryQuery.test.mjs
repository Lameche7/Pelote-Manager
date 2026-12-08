import assert from "node:assert/strict";
import { test } from "node:test";
import { createSandboxBoundaryQuery as create } from "../.test-dist/supabase/functions/_shared/helloassoSandboxBoundaryQuery.js";
import { sandboxTournamentStatements as catalog } from "../.test-dist/supabase/functions/_shared/helloassoSandboxOperationCatalog.js";

// Independent expected target names and positions of fixed arguments.
const expected = {
  user: [
    ["user_sandbox_ha_route"],
    ["user_sandbox_ha_dispatch"],
    ["user_sandbox_ha_return"],
    ["user_sandbox_ha_preferences", [2, "sandbox"]],
    ["user_sandbox_ha_select", [2, "tournament"], [3, "helloasso"]],
    ["user_sandbox_ha_clear"],
    ["user_sandbox_ha_prepare", [2, "sandbox"]],
    ["user_sandbox_ha_checkout_key", [2, "sandbox"]],
    ["user_sandbox_ha_save", [1, "sandbox"]],
    ["user_sandbox_ha_uncertain", [1, "sandbox"]],
    ["user_sandbox_ha_recovery", [2, "sandbox"]],
    ["user_sandbox_ha_inspection_key", [2, "sandbox"]],
    ["user_sandbox_ha_prepare_refund", [5, "sandbox"]],
    ["user_sandbox_ha_refund_sources"],
    ["user_sandbox_ha_refund_history"],
    ["user_sandbox_ha_claim_refund", [3, "sandbox"]],
    ["user_sandbox_ha_refund_key", [4, "sandbox"]],
    ["user_sandbox_ha_refund_outcome", [3, "sandbox"]],
  ],
  webhook: [["enqueue_sandbox_helloasso_webhook", [1, "sandbox"]]],
  maintenance: [
    ["claim_sandbox_ha_payment_checks", [0, "sandbox"]],
    ["finish_sandbox_ha_payment_check"],
    ["read_sandbox_ha_payment_check"],
    ["confirm_sandbox_ha_payment", [3, "sandbox"]],
    ["read_sandbox_ha_payment_key"],
    ["read_sandbox_ha_refund_check", [2, "sandbox"]],
    ["read_sandbox_ha_refund_key", [3, "sandbox"]],
    ["confirm_sandbox_ha_refund", [3, "sandbox"]],
    ["claim_sandbox_ha_refund_checks"],
  ],
};

for (const [scope, cases] of Object.entries(expected)) {
  test(
    scope + " translates every operation with exact argument order",
    async () => {
      assert.equal(catalog[scope].length, cases.length);
      for (const [i, [name, ...constants]] of cases.entries()) {
        const statement = catalog[scope][i];
        const types = [...statement.matchAll(/\$\d+::([a-z]+)/g)].map(
          (match) => match[1],
        );
        const args = types.map((_, index) => "fixture-" + index);
        for (const [index, value] of constants) args[index] = value;
        const kept = types
          .map((type, index) => ({ type, index }))
          .filter(({ index }) => !constants.some(([i]) => i === index));
        const signature = kept
          .map(({ type }, index) => "$" + (index + 1) + "::" + type)
          .join(",");
        const call = "pilotoki_payment_private." + name + "(" + signature + ")";
        const target = statement.startsWith("select coalesce")
          ? "select coalesce(jsonb_agg(to_jsonb(c)), '[]'::jsonb) as value from " +
            call +
            " c"
          : "select " + call + " as value";
        let calls = 0;
        const query = create({
          enabled: true,
          environment: "sandbox",
          scope,
          execute: async (sql, params) => {
            calls++;
            assert.equal(sql, target);
            assert.deepEqual(
              params,
              kept.map(({ index }) => args[index]),
            );
            return [{ value: "fixture" }];
          },
        });
        assert.deepEqual(await query(statement, args), [{ value: "fixture" }]);
        for (const [index] of constants) {
          const invalid = [...args];
          invalid[index] = "production";
          await assert.rejects(query(statement, invalid));
        }
        assert.equal(calls, 1);
      }
    },
  );
}

test("all scopes reject other catalogs and disabled or production access", async () => {
  for (const scope of Object.keys(expected)) {
    const config = {
      enabled: true,
      environment: "sandbox",
      scope,
      execute: async () => assert.fail("Unexpected SQL execution"),
    };
    const query = create(config);
    for (const [other, statements] of Object.entries(catalog)) {
      if (other === scope) continue;
      for (const statement of statements) {
        await assert.rejects(
          query(
            statement,
            [...statement.matchAll(/\$\d+::/g)].map(() => null),
          ),
        );
      }
    }
    for (const patch of [{ enabled: false }, { environment: "production" }]) {
      const blocked = create({ ...config, ...patch });
      await assert.rejects(blocked(catalog[scope][0], []));
    }
  }
});
