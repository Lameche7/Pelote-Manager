import assert from "node:assert/strict";
import { test } from "node:test";
import { sealCredential } from "../.test-dist/supabase/functions/_shared/helloassoCredentialEnvelope.js";
import { createHelloAssoTournamentRefundDatabase } from "../.test-dist/supabase/functions/_shared/helloassoTournamentRefundDatabase.js";
import { executeHelloAssoTournamentRefund as execute } from "../.test-dist/supabase/functions/_shared/helloassoTournamentRefundService.js";

const id = (n) => `00000000-0000-0000-0000-${String(n).padStart(12, "0")}`;
const actor = id(1);
const row = {
  refund_id: id(2),
  submission_id: id(3),
  attempt_id: id(4),
  club_id: id(5),
  credential_ref: id(6),
  environment: "sandbox",
  organization_slug: "ci-refund-club",
  payment_id: 123,
  amount_cents: 3000,
};
const key = crypto.getRandomValues(new Uint8Array(32));

async function fixture(patch = {}) {
  const envelope = await sealCredential(
    JSON.stringify({ accessToken: "fixture-refund-token" }),
    {
      clubId: row.club_id,
      credentialRef: row.credential_ref,
      organizationSlug: row.organization_slug,
      environment: row.environment,
      keyVersion: "ci-v1",
      ...patch,
    },
    key,
  );
  return {
    key_version: envelope.keyVersion,
    nonce: envelope.nonce,
    ciphertext: envelope.ciphertext,
  };
}

test("one durable refund claim permits one simulated submission", async () => {
  const envelope = await fixture();
  const outcomes = [];
  let claimed = false;
  let requests = 0;
  const db = createHelloAssoTournamentRefundDatabase(
    async (sql, args) => {
      if (sql.includes("claim_helloasso_refund_submission")) {
        assert.deepEqual(args, [row.refund_id, actor, row.club_id, "sandbox"]);
        if (claimed) return [{ value: null }];
        claimed = true;
        return [{ value: row }];
      }
      if (sql.includes("load_helloasso_refund_submission_credential")) {
        assert.deepEqual(args, [
          row.refund_id,
          row.submission_id,
          actor,
          row.club_id,
          "sandbox",
        ]);
        return [{ value: envelope }];
      }
      assert.match(sql, /save_helloasso_refund_submission_outcome/);
      outcomes.push(args);
      return [{ value: true }];
    },
    async () => key,
  );
  const deps = {
    ...db,
    enabled: true,
    environment: "sandbox",
    request: async (url, options) => {
      requests++;
      assert.equal(new URL(url).pathname, "/v5/payments/123/refund");
      assert.equal(new URL(url).searchParams.has("amount"), false);
      assert.equal(
        options.headers.Authorization,
        "Bearer fixture-refund-token",
      );
      return new Response(null, { status: 200 });
    },
  };
  assert.equal(
    await execute(actor, row.refund_id, row.club_id, deps),
    "pending",
  );
  assert.equal(
    await execute(actor, row.refund_id, row.club_id, deps),
    "reconcile",
  );
  assert.equal(requests, 1);
  assert.deepEqual(outcomes, [
    [row.refund_id, row.submission_id, row.club_id, "sandbox", "pending"],
  ]);
});

test("wrong encrypted beneficiary never permits provider transmission", async () => {
  for (const patch of [
    { clubId: id(7) },
    { credentialRef: id(8) },
    { organizationSlug: "other-club" },
    { environment: "production" },
  ]) {
    const envelope = await fixture(patch);
    let saved = false;
    const db = createHelloAssoTournamentRefundDatabase(
      async (sql, args) => {
        if (sql.includes("claim_helloasso_refund_submission")) {
          return [{ value: row }];
        }
        if (sql.includes("load_helloasso_refund_submission_credential")) {
          return [{ value: envelope }];
        }
        assert.equal(args[4], "uncertain");
        saved = true;
        return [{ value: true }];
      },
      async () => key,
    );
    let requests = 0;
    assert.equal(
      await execute(actor, row.refund_id, row.club_id, {
        ...db,
        enabled: true,
        environment: "sandbox",
        request: async () => {
          requests++;
          return new Response(null, { status: 200 });
        },
      }),
      "uncertain",
    );
    assert.equal(requests, 0);
    assert.equal(saved, true);
  }
});

test("invalid private claim rows are rejected", async () => {
  for (const patch of [
    { club_id: id(9) },
    { environment: "production" },
    { amount_cents: -1 },
    { payment_id: "123" },
    { submission_id: "invalid" },
  ]) {
    const db = createHelloAssoTournamentRefundDatabase(
      async () => [{ value: { ...row, ...patch } }],
      async () => key,
    );
    await assert.rejects(
      db.claim(row.refund_id, actor, row.club_id, "sandbox"),
    );
  }
});

test("network ambiguity and persistence failure never retry the POST", async () => {
  const envelope = await fixture();
  let requests = 0;
  let claimed = false;
  const db = createHelloAssoTournamentRefundDatabase(
    async (sql) => {
      if (sql.includes("claim_helloasso_refund_submission")) {
        if (claimed) return [{ value: null }];
        claimed = true;
        return [{ value: row }];
      }
      if (sql.includes("load_helloasso_refund_submission_credential")) {
        return [{ value: envelope }];
      }
      throw new Error("fixture database unavailable");
    },
    async () => key,
  );
  const deps = {
    ...db,
    enabled: true,
    environment: "sandbox",
    request: async () => {
      requests++;
      throw new Error("fixture network unavailable");
    },
  };
  assert.equal(
    await execute(actor, row.refund_id, row.club_id, deps),
    "reconcile",
  );
  assert.equal(
    await execute(actor, row.refund_id, row.club_id, deps),
    "reconcile",
  );
  assert.equal(requests, 1);
});
