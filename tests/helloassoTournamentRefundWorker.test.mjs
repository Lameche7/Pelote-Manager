import assert from "node:assert/strict";
import { test } from "node:test";
import { sealCredential } from "../.test-dist/supabase/functions/_shared/helloassoCredentialEnvelope.js";
import { runSandboxHelloAssoRefundWorker as run } from "../.test-dist/supabase/functions/_shared/helloassoTournamentRefundWorker.js";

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
  const query = async (sql, args) => {
    if (sql.includes("claim_sandbox_helloasso_refund_checks")) {
      calls.push("claim");
      assert.deepEqual(args, [2]);
      return [
        {
          value: options.claims ?? [
            { refund_id: row.refund_id, club_id: row.club_id },
          ],
        },
      ];
    }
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
  };
  const deps = {
    query,
    resolveKey: async () => key,
    enabled: true,
    limit: 2,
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

test("worker confirms only after two matching provider reads", async () => {
  const { calls, deps } = await fixture();
  assert.deepEqual(await run(deps), {
    enabled: true,
    processed: 1,
    counts: { confirmed: 1, review: 0 },
  });
  assert.deepEqual(calls, [
    "claim",
    "load",
    "credential",
    "payment",
    "order",
    "confirm",
  ]);
});

test("inconsistent evidence leaves refund awaiting review", async () => {
  const { calls, deps } = await fixture({
    order: { ...order, organizationSlug: "other-club" },
  });
  assert.deepEqual((await run(deps)).counts, { confirmed: 0, review: 1 });
  assert.equal(calls.includes("confirm"), false);
});

test("disabled or invalid worker never claims a refund", async () => {
  const { calls, deps } = await fixture();
  assert.equal((await run({ ...deps, enabled: false })).processed, 0);
  await assert.rejects(run({ ...deps, limit: 11 }));
  assert.deepEqual(calls, []);
});

test("duplicate claim is rejected before provider access", async () => {
  const claim = { refund_id: row.refund_id, club_id: row.club_id };
  const { calls, deps } = await fixture({ claims: [claim, claim] });
  await assert.rejects(run(deps));
  assert.deepEqual(calls, ["claim"]);
});
