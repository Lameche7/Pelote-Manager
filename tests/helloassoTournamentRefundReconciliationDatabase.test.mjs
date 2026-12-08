import assert from "node:assert/strict";
import { test } from "node:test";
import { sealCredential } from "../.test-dist/supabase/functions/_shared/helloassoCredentialEnvelope.js";
import { createHelloAssoTournamentRefundReconciliationDatabase as database } from "../.test-dist/supabase/functions/_shared/helloassoTournamentRefundReconciliationDatabase.js";
import { reconcileHelloAssoTournamentRefund as reconcile } from "../.test-dist/supabase/functions/_shared/helloassoTournamentRefundReconciliation.js";

const id = (n) => `00000000-0000-0000-0000-${String(n).padStart(12, "0")}`;
const row = {
  refund_id: id(1),
  submission_id: id(2),
  club_id: id(3),
  credential_ref: id(4),
  environment: "sandbox",
  organization_slug: "ci-club",
  order_id: 123,
  payment_id: 456,
  amount_cents: 3000,
};
const key = crypto.getRandomValues(new Uint8Array(32));
const now = Date.parse("2026-12-07T10:00:00Z");
const refund = { id: 789, amount: 3000, amountTip: 0, status: "Processed" };
const payment = {
  id: 456,
  amount: 3000,
  state: "Refunded",
  type: "Credit",
  paymentMeans: "Card",
  refundOperations: [refund],
};
const order = {
  id: 123,
  organizationSlug: "ci-club",
  formType: "Checkout",
  payments: [payment],
};

async function fixture(options = {}) {
  const envelope = await sealCredential(
    JSON.stringify({ accessToken: "fixture-access" }),
    {
      clubId: row.club_id,
      credentialRef: row.credential_ref,
      organizationSlug: row.organization_slug,
      environment: row.environment,
      keyVersion: "ci-v1",
      ...options.context,
    },
    key,
  );
  const calls = [];
  const db = database(
    async (sql, args) => {
      if (sql.includes("load_helloasso_refund_reconciliation_credential")) {
        calls.push("credential");
        assert.deepEqual(args, [
          row.refund_id,
          row.submission_id,
          row.club_id,
          "sandbox",
          "ci-club",
          row.credential_ref,
          123,
          456,
          3000,
        ]);
        return [
          {
            value: {
              key_version: envelope.keyVersion,
              nonce: envelope.nonce,
              ciphertext: envelope.ciphertext,
            },
          },
        ];
      }
      if (sql.includes("load_helloasso_refund_reconciliation")) {
        calls.push("load");
        assert.deepEqual(args, [row.refund_id, row.club_id, "sandbox"]);
        return [{ value: { ...row, ...options.row } }];
      }
      assert.match(sql, /record_helloasso_verified_refund/);
      calls.push("confirm");
      assert.deepEqual(args, [
        row.refund_id,
        row.submission_id,
        row.club_id,
        "sandbox",
        "ci-club",
        456,
        789,
        3000,
        new Date(now).toISOString(),
      ]);
      return [{ value: options.confirm !== false }];
    },
    async () => key,
  );
  const deps = {
    ...db,
    enabled: true,
    environment: "sandbox",
    now: () => now,
    request: async (url, init) => {
      assert.equal(init.method, "GET");
      if (url.endsWith("/payments/456")) {
        calls.push("payment");
        return Response.json(options.payment ?? payment);
      }
      assert.equal(url, "https://api.helloasso-sandbox.com/v5/orders/123");
      calls.push("order");
      return Response.json(options.order ?? order);
    },
  };
  return { calls, deps };
}

test("two concordant reads confirm the original refund exactly once per invocation", async () => {
  const { calls, deps } = await fixture();
  assert.equal(await reconcile(row.refund_id, row.club_id, deps), "confirmed");
  assert.deepEqual(calls, [
    "load",
    "credential",
    "payment",
    "order",
    "confirm",
  ]);
});

test("inconsistent evidence cannot mutate financial records", async () => {
  for (const options of [
    { payment: { ...payment, state: "Refunding" } },
    { order: { ...order, organizationSlug: "other-club" } },
    { order: { ...order, payments: [{ ...payment, amount: 2999 }] } },
    { context: { clubId: id(9) } },
    { context: { environment: "production" } },
    { row: { club_id: id(9) } },
  ]) {
    const { calls, deps } = await fixture(options);
    assert.equal(await reconcile(row.refund_id, row.club_id, deps), "review");
    assert.equal(calls.includes("confirm"), false);
  }
});

test("disabled service, rejected persistence and stale evidence fail closed", async () => {
  const { calls, deps } = await fixture({ confirm: false });
  assert.equal(
    await reconcile(row.refund_id, row.club_id, { ...deps, enabled: false }),
    "disabled",
  );
  assert.deepEqual(calls, []);
  assert.equal(await reconcile(row.refund_id, row.club_id, deps), "review");
  const stale = await fixture();
  let tick = 0;
  assert.equal(
    await reconcile(row.refund_id, row.club_id, {
      ...stale.deps,
      now: () => now + tick++ * 31000,
    }),
    "review",
  );
  assert.equal(stale.calls.includes("confirm"), false);
});
