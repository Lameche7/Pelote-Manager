import assert from "node:assert/strict";
import { test } from "node:test";
import { reviewHelloAssoTournamentCheckout as review } from "../.test-dist/supabase/functions/_shared/helloassoTournamentCheckoutRecoveryService.js";

const attempt = {
  attemptId: "00000000-0000-0000-0000-000000000001",
  teamId: "team-a",
  clubId: "club-a",
  credentialRef: "credential-a",
  organizationSlug: "ci-club-a",
  environment: "sandbox",
  checkoutIntentId: 123,
  status: "open",
  createdAt: 1000000,
};
const metadata = { pilotokiTournamentAttemptId: attempt.attemptId };

function fixture(patch = {}) {
  const calls = [];
  const deps = {
    enabled: true,
    environment: "sandbox",
    now: () => attempt.createdAt + 45 * 60_000,
    loadAuthorizedAttempt: async (actor, team, environment) => {
      calls.push("load");
      assert.deepEqual([actor, team, environment], [
        "actor-a",
        "team-a",
        "sandbox",
      ]);
      return attempt;
    },
    openInspectionToken: async (row) => {
      calls.push("token");
      assert.deepEqual(row, attempt);
      return "fixture-token";
    },
    request: async (url, options) => {
      calls.push("get");
      assert.equal(options.method, "GET");
      assert.equal(options.headers.Authorization, "Bearer fixture-token");
      assert.match(url, /organizations\/ci-club-a\/checkout-intents\/123$/);
      return Response.json({ id: 123, metadata, order: null });
    },
    ...patch,
  };
  return { calls, deps };
}

test("abandonment review performs one authorized read and never creates payment", async () => {
  const { calls, deps } = fixture();
  assert.deepEqual(await review("actor-a", "team-a", deps), {
    status: "review_abandoned",
    attemptId: attempt.attemptId,
  });
  assert.deepEqual(calls, ["load", "token", "get"]);
});

test("before the abandonment window the service recommends waiting", async () => {
  const { deps } = fixture({
    now: () => attempt.createdAt + 45 * 60_000 - 1,
  });
  assert.equal((await review("actor-a", "team-a", deps)).status, "wait");
});

test("disabled service never reads credentials or calls the provider", async () => {
  const { calls, deps } = fixture({ enabled: false });
  assert.deepEqual(await review("actor-a", "team-a", deps), {
    status: "unavailable",
  });
  assert.deepEqual(calls, []);
});

test("unauthorized or mismatched attempt never reaches token or provider", async () => {
  for (const row of [
    null,
    { ...attempt, teamId: "team-b" },
    { ...attempt, environment: "production" },
  ]) {
    const { calls, deps } = fixture({
      loadAuthorizedAttempt: async () => row,
    });
    assert.deepEqual(await review("actor-a", "team-a", deps), {
      status: "unavailable",
    });
    assert.deepEqual(calls, []);
  }
});

test("terminal or unknown intent does not reach the provider", async () => {
  for (const [patch, expected] of [
    [{ status: "paid" }, "review_payment"],
    [{ status: "refunded" }, "review_payment"],
    [{ checkoutIntentId: null }, "blocked"],
    [{ status: "failed" }, "blocked"],
  ]) {
    const { calls, deps } = fixture({
      loadAuthorizedAttempt: async () => ({ ...attempt, ...patch }),
    });
    assert.equal((await review("actor-a", "team-a", deps)).status, expected);
    assert.deepEqual(calls, []);
  }
});

test("credential failure or provider outage never implies abandonment", async () => {
  for (const patch of [
    {
      openInspectionToken: async () => {
        throw new Error("fixture credential error");
      },
    },
    { request: async () => new Response(null, { status: 503 }) },
  ]) {
    const { deps } = fixture(patch);
    assert.equal((await review("actor-a", "team-a", deps)).status, "verify");
  }
});

test("order found requests payment review rather than a new checkout", async () => {
  const { deps } = fixture({
    request: async () =>
      Response.json({
        id: 123,
        metadata,
        order: {
          id: 456,
          checkoutIntentId: 123,
          organizationSlug: "ci-club-a",
          formType: "Checkout",
        },
      }),
  });
  assert.equal(
    (await review("actor-a", "team-a", deps)).status,
    "review_payment",
  );
});
