import assert from "node:assert/strict";
import { test } from "node:test";
import { sealCredential } from "../.test-dist/supabase/functions/_shared/helloassoCredentialEnvelope.js";
import { runSandboxHelloAssoVerificationWorker as run } from "../.test-dist/supabase/functions/_shared/helloassoTournamentVerificationWorker.js";

const id = (n) => `00000000-0000-0000-0000-${String(n).padStart(12, "0")}`;

async function fixture(swap = false) {
  const clubs = await Promise.all(
    [1, 2].map(async (n) => {
      const row = {
        attempt_id: id(n),
        team_id: id(n + 10),
        club_id: id(n + 20),
        environment: "sandbox",
        organization_slug: `ci-club-${n}`,
        checkout_intent_id: 100 + n,
        amount_cents: 3000 * n,
        credential_ref: id(n + 30),
      };
      const key = new Uint8Array(32).fill(n);
      const envelope = await sealCredential(
        JSON.stringify({ accessToken: `fixture-token-${n}` }),
        {
          clubId: row.club_id,
          environment: "sandbox",
          organizationSlug: row.organization_slug,
          credentialRef: row.credential_ref,
          keyVersion: `ci-key-${n}`,
        },
        key,
      );
      return {
        n,
        row,
        key,
        envelope,
        claim: {
          attempt_id: row.attempt_id,
          generation: 1,
          claim_id: id(n + 40),
        },
      };
    }),
  );
  const reads = [];
  const confirmations = [];
  const finished = [];
  const config = {
    enabled: true,
    limit: 2,
    resolveKey: async (version) => {
      const club = clubs.find((c) => c.envelope.keyVersion === version);
      assert.ok(club);
      return club.key;
    },
    query: async (sql, args) => {
      if (sql.includes("claim_helloasso_tournament_verification")) {
        assert.deepEqual(args, ["sandbox", 2]);
        return [{ value: clubs.map((c) => c.claim) }];
      }
      const c = clubs.find((club) => club.row.attempt_id === args[0]);
      assert.ok(c);
      if (sql.includes("load_sandbox_helloasso_verification_attempt")) {
        assert.deepEqual(args, [c.row.attempt_id, 1, c.claim.claim_id]);
        return [{ value: c.row }];
      }
      if (sql.includes("load_sandbox_helloasso_verification_credential")) {
        assert.deepEqual(args, [c.row.attempt_id, 1, c.claim.claim_id]);
        const envelope = swap && c.n === 1 ? clubs[1].envelope : c.envelope;
        return [
          {
            value: {
              club_id: c.row.club_id,
              organization_slug: c.row.organization_slug,
              credential_ref: c.row.credential_ref,
              environment: "sandbox",
              key_version: envelope.keyVersion,
              nonce: envelope.nonce,
              ciphertext: envelope.ciphertext,
            },
          },
        ];
      }
      if (sql.includes("record_helloasso_verified_payment")) {
        assert.deepEqual(args, [
          c.row.attempt_id,
          c.row.team_id,
          c.row.club_id,
          "sandbox",
          c.row.organization_slug,
          c.row.checkout_intent_id,
          200 + c.n,
          300 + c.n,
          c.row.amount_cents,
          1,
          c.claim.claim_id,
        ]);
        confirmations.push(c.n);
        return [{ value: true }];
      }
      assert.match(sql, /finish_helloasso_tournament_verification/);
      assert.deepEqual(args.slice(0, 3), [
        c.row.attempt_id,
        1,
        c.claim.claim_id,
      ]);
      finished.push([c.n, args[3]]);
      return [{ value: true }];
    },
    request: async (url, options) => {
      const c = clubs.find(
        (club) =>
          options.headers.Authorization === `Bearer fixture-token-${club.n}`,
      );
      assert.ok(c);
      assert.equal(options.method, "GET");
      assert.equal(options.redirect, "error");
      const order = {
        id: 200 + c.n,
        checkoutIntentId: c.row.checkout_intent_id,
        organizationSlug: c.row.organization_slug,
        formType: "Checkout",
        payments: [
          {
            id: 300 + c.n,
            amount: c.row.amount_cents,
            paymentMeans: "Card",
            type: "Credit",
            state: "AuthorizedPreprod",
            refundOperations: [],
            cashOutState: "Transfered",
            amountTip: 0,
            installmentNumber: 1,
          },
        ],
      };
      reads.push(c.n);
      if (url.includes("checkout-intents")) {
        assert.equal(
          url,
          `https://api.helloasso-sandbox.com/v5/organizations/${c.row.organization_slug}/checkout-intents/${c.row.checkout_intent_id}`,
        );
        return Response.json({
          id: c.row.checkout_intent_id,
          metadata: { pilotokiTournamentAttemptId: c.row.attempt_id },
          order,
        });
      }
      assert.equal(
        url,
        `https://api.helloasso-sandbox.com/v5/orders/${order.id}`,
      );
      return Response.json(order);
    },
  };
  return { config, reads, confirmations, finished };
}

test("two clubs independently verify using distinct encrypted credentials", async () => {
  const { config, reads, confirmations, finished } = await fixture();
  const result = await run(config);
  assert.equal(result.counts.completed, 2);
  assert.equal(result.processed, 2);
  assert.deepEqual(reads.sort(), [1, 1, 2, 2]);
  assert.deepEqual(confirmations.sort(), [1, 2]);
  assert.deepEqual(finished.sort(), [
    [1, "true"],
    [2, "true"],
  ]);
});

test("swapped encrypted credential blocks only the affected club", async () => {
  const { config, reads, confirmations, finished } = await fixture(true);
  const result = await run(config);
  assert.equal(result.counts.completed, 1);
  assert.equal(result.counts.deferred, 1);
  assert.deepEqual(reads, [2, 2]);
  assert.deepEqual(confirmations, [2]);
  assert.deepEqual(finished.sort(), [
    [1, "false"],
    [2, "true"],
  ]);
});

test("disabled worker never accesses database, secrets or provider", async () => {
  const result = await run({
    enabled: false,
    limit: 2,
    query: async () => assert.fail("Unexpected query"),
    resolveKey: async () => assert.fail("Unexpected key"),
    request: async () => assert.fail("Unexpected request"),
  });
  assert.equal(result.processed, 0);
  assert.equal(result.enabled, false);
});
