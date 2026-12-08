import assert from "node:assert/strict";
import { test } from "node:test";
import { runSandboxHelloAssoMaintenance as run } from "../.test-dist/supabase/functions/_shared/helloassoTournamentMaintenance.js";

function fixture(failure = "") {
  const calls = [];
  return {
    calls,
    config: {
      enabled: true,
      environment: "sandbox",
      now: () => 0,
      resolveKey: async () => assert.fail("Unexpected credential access"),
      request: async () => assert.fail("Unexpected provider access"),
      query: async (sql, args) => {
        if (sql.includes("claim_helloasso_tournament_verification")) {
          calls.push("payments");
          assert.deepEqual(args, ["sandbox", 5]);
          if (failure === "payments") throw new Error("private fixture");
        } else {
          assert.match(sql, /claim_sandbox_helloasso_refund_checks/);
          calls.push("refunds");
          assert.deepEqual(args, [5]);
          if (failure === "refunds") throw new Error("private fixture");
        }
        return [{ value: [] }];
      },
    },
  };
}

test("maintenance runs two sequential bounded sandbox batches", async () => {
  const { config, calls } = fixture();
  const result = await run(config);
  assert.deepEqual(calls, ["payments", "refunds"]);
  assert.equal(result.enabled, true);
  assert.equal(result.payments.processed, 0);
  assert.equal(result.refunds.processed, 0);
});

test("one failed batch does not suppress the other", async () => {
  for (const failed of ["payments", "refunds"]) {
    const { config, calls } = fixture(failed);
    const result = await run(config);
    assert.deepEqual(calls, ["payments", "refunds"]);
    assert.deepEqual(result[failed], { status: "unavailable" });
    const other = failed === "payments" ? "refunds" : "payments";
    assert.equal(result[other].status, "processed");
  }
});

test("disabled or non-sandbox maintenance makes no calls", async () => {
  for (const patch of [{ enabled: false }, { environment: "production" }]) {
    const { config, calls } = fixture();
    assert.deepEqual(await run({ ...config, ...patch }), {
      enabled: false,
      payments: null,
      refunds: null,
    });
    assert.deepEqual(calls, []);
  }
});
