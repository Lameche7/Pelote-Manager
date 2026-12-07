import assert from "node:assert/strict";
import { test } from "node:test";
import { sealCredential } from "../.test-dist/supabase/functions/_shared/helloassoCredentialEnvelope.js";
import { createHelloAssoTournamentCheckoutDatabase } from "../.test-dist/supabase/functions/_shared/helloassoTournamentCheckoutDatabase.js";
import { startHelloAssoTournamentCheckout } from "../.test-dist/supabase/functions/_shared/helloassoTournamentCheckoutService.js";

const id = (n) =>
  `00000000-0000-0000-0000-${String(n).padStart(12, "0")}`;
const key = crypto.getRandomValues(new Uint8Array(32));
const attempt = {
  action: "create",
  attemptId: id(1),
  teamId: id(2),
  clubId: id(3),
  credentialRef: id(4),
  environment: "sandbox",
  organizationSlug: "ci-club-a",
  amountCents: 2000,
};
const actor = id(5);
const redirectUrl = "https://www.helloasso-sandbox.com/checkout/123";
const prepared = {
  action: "create",
  attempt_id: attempt.attemptId,
  team_id: attempt.teamId,
  club_id: attempt.clubId,
  credential_ref: attempt.credentialRef,
  environment: attempt.environment,
  organization_slug: attempt.organizationSlug,
  amount_cents: attempt.amountCents,
  currency: "eur",
  status: "creating",
};

async function encrypted(patch = {}) {
  const envelope = await sealCredential(
    JSON.stringify({
      accessToken: "fixture-access",
      refreshToken: "fixture-refresh",
    }),
    { ...attempt, keyVersion: "ci-v1", ...patch },
    key,
  );
  return {
    key_version: envelope.keyVersion,
    nonce: envelope.nonce,
    ciphertext: envelope.ciphertext,
  };
}

test("complete checkout uses private SQL parameters and scoped decrypted token", async () => {
  const envelope = await encrypted();
  const calls = [];
  const db = createHelloAssoTournamentCheckoutDatabase(
    async (sql, args) => {
      if (sql.includes("prepare_helloasso_tournament_checkout")) {
        calls.push("prepare");
        assert.deepEqual(args, [actor, attempt.teamId, "sandbox"]);
        return [{ value: prepared }];
      }
      if (sql.includes("load_helloasso_checkout_credential")) {
        calls.push("load");
        assert.deepEqual(args, [
          attempt.attemptId,
          attempt.clubId,
          "sandbox",
          attempt.organizationSlug,
          attempt.credentialRef,
        ]);
        return [{ value: envelope }];
      }
      if (sql.includes("save_helloasso_tournament_checkout")) {
        calls.push("save");
        assert.deepEqual(args, [
          attempt.attemptId,
          "sandbox",
          attempt.organizationSlug,
          123,
          redirectUrl,
        ]);
        return [{ value: true }];
      }
      assert.fail("Unexpected private SQL call");
    },
    async (version) => {
      assert.equal(version, "ci-v1");
      return key;
    },
  );
  const result = await startHelloAssoTournamentCheckout(actor, attempt.teamId, {
    ...db,
    enabled: true,
    environment: "sandbox",
    request: async (url, options) => {
      calls.push("request");
      assert.equal(
        url,
        "https://api.helloasso-sandbox.com/v5/organizations/ci-club-a/checkout-intents",
      );
      assert.equal(options.headers.Authorization, "Bearer fixture-access");
      assert.equal(JSON.parse(options.body).totalAmount, 2000);
      return Response.json({ id: 123, redirectUrl });
    },
  });
  assert.deepEqual(result, {
    status: "redirect",
    attemptId: attempt.attemptId,
    redirectUrl,
  });
  assert.deepEqual(calls, ["prepare", "load", "request", "save"]);
});

test("rejects encrypted credentials from another club, environment or reference", async () => {
  for (const patch of [
    { clubId: id(6) },
    { environment: "production" },
    { organizationSlug: "ci-club-b" },
    { credentialRef: id(7) },
  ]) {
    const envelope = await encrypted(patch);
    const db = createHelloAssoTournamentCheckoutDatabase(
      async () => [{ value: envelope }],
      async () => key,
    );
    await assert.rejects(
      db.openAccessToken(attempt),
      /Checkout credential unavailable/,
    );
  }
});

test("malformed preparation and mismatched team or environment fail closed", async () => {
  for (const patch of [
    { team_id: id(6) },
    { environment: "production" },
    { amount_cents: -1 },
    { currency: "usd" },
    { club_id: "invalid" },
    { status: "paid" },
  ]) {
    const db = createHelloAssoTournamentCheckoutDatabase(
      async () => [{ value: { ...prepared, ...patch } }],
      async () => key,
    );
    await assert.rejects(db.prepare(actor, attempt.teamId, "sandbox"));
  }
});

test("missing or ambiguous credential rows cannot authorize a checkout", async () => {
  const envelope = await encrypted();
  for (const rows of [
    [],
    [{ value: null }],
    [{ value: envelope }, { value: envelope }],
  ]) {
    const db = createHelloAssoTournamentCheckoutDatabase(
      async () => rows,
      async () => key,
    );
    await assert.rejects(
      db.openAccessToken(attempt),
      /Checkout credential unavailable/,
    );
  }
});
