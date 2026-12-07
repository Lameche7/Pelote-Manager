import assert from "node:assert/strict";
import { test } from "node:test";
import { startHelloAssoTournamentCheckout } from "../.test-dist/supabase/functions/_shared/helloassoTournamentCheckoutService.js";

const attempt = {
  action: "create",
  attemptId: "00000000-0000-0000-0000-000000000001",
  teamId: "team-a",
  clubId: "club-a",
  credentialRef: "credential-a",
  environment: "sandbox",
  organizationSlug: "club-a",
  amountCents: 2000,
};
const redirectUrl = "https://www.helloasso-sandbox.com/checkout/123";

function fixture(overrides = {}) {
  const calls = [];
  const deps = {
    enabled: true,
    environment: "sandbox",
    prepare: async (...args) => {
      calls.push("prepare");
      assert.deepEqual(args, ["actor-a", "team-a", "sandbox"]);
      return attempt;
    },
    openAccessToken: async (value) => {
      calls.push("token");
      assert.deepEqual(value, attempt);
      return "fixture-token";
    },
    request: async (url, options) => {
      calls.push("request");
      assert.equal(
        url,
        "https://api.helloasso-sandbox.com/v5/organizations/club-a/checkout-intents",
      );
      assert.equal(JSON.parse(options.body).totalAmount, 2000);
      return Response.json({ id: 123, redirectUrl });
    },
    save: async (value, result) => {
      calls.push("save");
      assert.deepEqual(value, attempt);
      assert.deepEqual(result, { checkoutIntentId: 123, redirectUrl });
      return true;
    },
    markUncertain: async () => {
      calls.push("uncertain");
      return true;
    },
    ...overrides,
  };
  return { calls, deps };
}

test("checkout is disabled without accessing the database or provider", async () => {
  const { calls, deps } = fixture({ enabled: false });
  assert.deepEqual(
    await startHelloAssoTournamentCheckout("actor-a", "team-a", deps),
    { status: "unavailable" },
  );
  assert.deepEqual(calls, []);
});

test("successful checkout is saved before returning a redirect", async () => {
  const { calls, deps } = fixture();
  assert.deepEqual(
    await startHelloAssoTournamentCheckout("actor-a", "team-a", deps),
    { status: "redirect", attemptId: attempt.attemptId, redirectUrl },
  );
  assert.deepEqual(calls, ["prepare", "token", "request", "save"]);
});

test("existing attempts are reconciled without a second provider call", async () => {
  const { calls, deps } = fixture({
    prepare: async () => ({
      action: "reconcile",
      attemptId: attempt.attemptId,
    }),
  });
  assert.deepEqual(
    await startHelloAssoTournamentCheckout("actor-a", "team-a", deps),
    { status: "reconcile", attemptId: attempt.attemptId },
  );
  assert.deepEqual(calls, []);
});

test("failed persistence never exposes an unrecorded redirect", async () => {
  for (const fail of [false, true]) {
    const { calls, deps } = fixture({
      save: async () => {
        if (fail) throw new Error("private database failure");
        return false;
      },
    });
    assert.deepEqual(
      await startHelloAssoTournamentCheckout("actor-a", "team-a", deps),
      { status: "reconcile", attemptId: attempt.attemptId },
    );
    assert.deepEqual(calls, ["prepare", "token", "request", "uncertain"]);
  }
});

test("unavailable credentials never initiate a provider payment", async () => {
  const { calls, deps } = fixture({
    openAccessToken: async () => {
      throw new Error("private credential failure");
    },
  });
  assert.deepEqual(
    await startHelloAssoTournamentCheckout("actor-a", "team-a", deps),
    { status: "reconcile", attemptId: attempt.attemptId },
  );
  assert.deepEqual(calls, ["prepare", "uncertain"]);
});

test("scope mismatches do not reach the provider", async () => {
  for (const change of [{ teamId: "team-b" }, { environment: "production" }]) {
    const { calls, deps } = fixture({
      prepare: async () => ({ ...attempt, ...change }),
    });
    assert.deepEqual(
      await startHelloAssoTournamentCheckout("actor-a", "team-a", deps),
      { status: "reconcile", attemptId: attempt.attemptId },
    );
    assert.deepEqual(calls, ["uncertain"]);
  }
});

test("ambiguous network failure does not retry or disclose internal errors", async () => {
  let requests = 0;
  const { deps } = fixture({
    request: async () => {
      requests++;
      throw new Error("private provider failure");
    },
    markUncertain: async () => {
      throw new Error("private database failure");
    },
  });
  assert.deepEqual(
    await startHelloAssoTournamentCheckout("actor-a", "team-a", deps),
    { status: "reconcile", attemptId: attempt.attemptId },
  );
  assert.equal(requests, 1);
});

test("denied preparation does not expose database details", async () => {
  const { calls, deps } = fixture({
    prepare: async () => {
      throw new Error("private preparation failure");
    },
  });
  assert.deepEqual(
    await startHelloAssoTournamentCheckout("actor-a", "team-a", deps),
    { status: "unavailable" },
  );
  assert.deepEqual(calls, []);
});
