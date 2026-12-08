import assert from "node:assert/strict";
import { test } from "node:test";
import { verifySandboxHelloAssoTournamentPayment as verify } from "../.test-dist/supabase/functions/_shared/helloassoTournamentPaymentVerification.js";
import { createHelloAssoPaymentVerificationDatabase } from "../.test-dist/supabase/functions/_shared/helloassoTournamentPaymentVerificationDatabase.js";

const ids = Array.from(
  { length: 4 },
  (_, i) => `00000000-0000-0000-0000-00000000000${i + 1}`,
);
const [attemptId, claimId, teamId, clubId] = ids;
const claim = { attemptId, claimId, generation: 3 };
const row = {
  attempt_id: attemptId,
  team_id: teamId,
  club_id: clubId,
  environment: "sandbox",
  organization_slug: "ci-club",
  checkout_intent_id: 456,
  amount_cents: 3000,
};
const payment = {
  id: 789,
  amount: 3000,
  paymentMeans: "Card",
  type: "Credit",
  state: "AuthorizedPreprod",
  refundOperations: [],
  cashOutState: "Transfered",
  amountTip: 0,
  installmentNumber: 1,
};
const order = {
  id: 123,
  checkoutIntentId: 456,
  organizationSlug: "ci-club",
  formType: "Checkout",
  payments: [payment],
};

function fixture({ loaded = row, confirmed = true, payload = order } = {}) {
  const calls = [];
  const db = createHelloAssoPaymentVerificationDatabase(async (sql, args) => {
    if (sql.includes("load_sandbox_helloasso_verification_attempt")) {
      calls.push("load");
      assert.deepEqual(args, [attemptId, 3, claimId]);
      return [{ value: loaded }];
    }
    assert.match(sql, /record_helloasso_verified_payment/);
    calls.push("confirm");
    assert.deepEqual(args, [
      attemptId,
      teamId,
      clubId,
      "sandbox",
      "ci-club",
      456,
      123,
      789,
      3000,
      3,
      claimId,
    ]);
    return [{ value: confirmed }];
  });
  return {
    calls,
    deps: {
      enabled: true,
      ...db,
      inspect: async () => {
        calls.push("inspect");
        return { orderId: 123 };
      },
      readOrder: async () => {
        calls.push("order");
        return payload;
      },
    },
  };
}

test("complete requires durable scoped financial confirmation", async () => {
  const { calls, deps } = fixture();
  assert.equal(await verify(claim, "sandbox", deps), "complete");
  assert.deepEqual(calls, ["load", "inspect", "order", "confirm"]);
});

test("stale claim or production scope never reaches provider", async () => {
  for (const loaded of [null, { ...row, environment: "production" }]) {
    const { calls, deps } = fixture({ loaded });
    assert.equal(await verify(claim, "sandbox", deps), "retry");
    assert.deepEqual(calls, ["load"]);
  }
  const { calls, deps } = fixture();
  assert.equal(await verify(claim, "production", deps), "retry");
  assert.equal(
    await verify(claim, "sandbox", { ...deps, enabled: false }),
    "retry",
  );
  assert.deepEqual(calls, []);
});

test("incorrect financial evidence never reaches confirmation", async () => {
  for (const payload of [
    { ...order, organizationSlug: "another-club" },
    { ...order, payments: [{ ...payment, amount: 2999 }] },
    { ...order, payments: [{ ...payment, state: "Authorized" }] },
  ]) {
    const { calls, deps } = fixture({ payload });
    assert.equal(await verify(claim, "sandbox", deps), "retry");
    assert.deepEqual(calls, ["load", "inspect", "order"]);
  }
});

test("replaced lease during verification preserves the queue task", async () => {
  const { calls, deps } = fixture({ confirmed: false });
  assert.equal(await verify(claim, "sandbox", deps), "retry");
  assert.deepEqual(calls, ["load", "inspect", "order", "confirm"]);
});
