import assert from "node:assert/strict";
import { test } from "node:test";
import { sealCredential } from "../.test-dist/supabase/functions/_shared/helloassoCredentialEnvelope.js";
import { createHelloAssoTournamentRecoveryDatabase } from "../.test-dist/supabase/functions/_shared/helloassoTournamentRecoveryDatabase.js";
import { reviewHelloAssoTournamentCheckout } from "../.test-dist/supabase/functions/_shared/helloassoTournamentCheckoutRecoveryService.js";

const id = (n) => `00000000-0000-0000-0000-${String(n).padStart(12, "0")}`;
const actor = id(1);
const team = id(2);
const row = {
  attempt_id: id(3),
  team_id: team,
  club_id: id(4),
  credential_ref: id(5),
  organization_slug: "ci-original-club",
  environment: "production",
  checkout_intent_id: 123,
  status: "open",
  created_at: "2026-01-01T10:00:00Z",
};
const key = crypto.getRandomValues(new Uint8Array(32));

async function encrypted(patch = {}) {
  const envelope = await sealCredential(
    JSON.stringify({ accessToken: "fixture-inspection-token" }),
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

test("recovery uses original beneficiary and read-only provider request", async () => {
  const envelope = await encrypted();
  const calls = [];
  const db = createHelloAssoTournamentRecoveryDatabase(
    async (sql, args) => {
      if (sql.includes("load_helloasso_recovery_attempt")) {
        calls.push("attempt");
        assert.deepEqual(args, [actor, team, "production"]);
        return [{ value: row }];
      }
      assert.match(sql, /load_helloasso_inspection_credential/);
      calls.push("credential");
      assert.deepEqual(args, [
        row.attempt_id,
        row.club_id,
        row.environment,
        row.organization_slug,
        row.credential_ref,
        123,
      ]);
      return [{ value: envelope }];
    },
    async (version) => {
      assert.equal(version, "ci-v1");
      return key;
    },
  );
  const result = await reviewHelloAssoTournamentCheckout(actor, team, {
    ...db,
    enabled: true,
    environment: "production",
    now: () => Date.parse("2026-01-01T11:00:00Z"),
    request: async (url, options) => {
      calls.push("get");
      assert.equal(options.method, "GET");
      assert.equal(
        options.headers.Authorization,
        "Bearer fixture-inspection-token",
      );
      assert.match(
        url,
        /organizations\/ci-original-club\/checkout-intents\/123$/,
      );
      return Response.json({
        id: 123,
        metadata: { pilotokiTournamentAttemptId: row.attempt_id },
        order: null,
      });
    },
  });
  assert.deepEqual(result, {
    status: "review_abandoned",
    attemptId: row.attempt_id,
  });
  assert.deepEqual(calls, ["attempt", "credential", "get"]);
});

test("wrong encrypted beneficiary never releases an inspection token", async () => {
  for (const patch of [
    { clubId: id(6) },
    { credentialRef: id(7) },
    { organizationSlug: "ci-other-club" },
    { environment: "sandbox" },
  ]) {
    const envelope = await encrypted(patch);
    const db = createHelloAssoTournamentRecoveryDatabase(
      async (sql) => [
        {
          value: sql.includes("load_helloasso_recovery_attempt")
            ? row
            : envelope,
        },
      ],
      async () => key,
    );
    const attempt = await db.loadAuthorizedAttempt(actor, team, "production");
    await assert.rejects(
      db.openInspectionToken(attempt),
      /Inspection credential unavailable/,
    );
  }
});

test("missing attempt and malformed private rows fail closed", async () => {
  const db = createHelloAssoTournamentRecoveryDatabase(
    async () => [{ value: null }],
    async () => key,
  );
  assert.equal(await db.loadAuthorizedAttempt(actor, team, "production"), null);
  for (const patch of [
    { team_id: id(8) },
    { environment: "sandbox" },
    { created_at: "invalid" },
    { checkout_intent_id: -1 },
    { checkout_intent_id: "123" },
    { status: "unknown" },
    { club_id: "invalid" },
  ]) {
    const invalid = createHelloAssoTournamentRecoveryDatabase(
      async () => [{ value: { ...row, ...patch } }],
      async () => key,
    );
    await assert.rejects(
      invalid.loadAuthorizedAttempt(actor, team, "production"),
    );
  }
});
