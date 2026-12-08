import assert from "node:assert/strict";
import { test } from "node:test";
import { createSandboxHelloAssoVerificationProvider as create } from "../.test-dist/supabase/functions/_shared/helloassoTournamentVerificationProvider.js";

const attempt = {
  attemptId: "00000000-0000-0000-0000-000000000001",
  teamId: "00000000-0000-0000-0000-000000000002",
  clubId: "00000000-0000-0000-0000-000000000003",
  environment: "sandbox",
  organizationSlug: "ci-club",
  checkoutIntentId: 456,
  amountCents: 3000,
};
const order = {
  id: 123,
  checkoutIntentId: 456,
  organizationSlug: "ci-club",
  formType: "Checkout",
};
const checkout = {
  id: 456,
  metadata: { pilotokiTournamentAttemptId: attempt.attemptId },
  order,
};

test("provider reads exact sandbox checkout and order with scoped token", async () => {
  const calls = [];
  const provider = create(
    async (scope) => {
      assert.deepEqual(scope, attempt);
      return "fixture-token";
    },
    async (url, options) => {
      calls.push(url);
      assert.equal(options.method, "GET");
      assert.equal(options.redirect, "error");
      assert.equal(options.headers.Authorization, "Bearer fixture-token");
      return Response.json(calls.length === 1 ? checkout : order);
    },
  );
  assert.deepEqual(await provider.inspect(attempt), { orderId: 123 });
  assert.deepEqual(await provider.readOrder(attempt, 123), order);
  assert.deepEqual(calls, [
    "https://api.helloasso-sandbox.com/v5/organizations/ci-club/checkout-intents/456",
    "https://api.helloasso-sandbox.com/v5/orders/123",
  ]);
});

test("production scope cannot read credentials or call provider", async () => {
  const provider = create(
    async () => assert.fail("Unexpected token access"),
    async () => assert.fail("Unexpected provider call"),
  );
  const live = { ...attempt, environment: "production" };
  assert.equal(await provider.inspect(live), null);
  assert.equal(await provider.readOrder(live, 123), null);
  assert.equal(await provider.readOrder(attempt, -1), null);
});

test("missing or mismatched order never becomes a verified observation", async () => {
  for (const payload of [
    { ...checkout, order: null },
    { ...checkout, order: { ...order, organizationSlug: "other-club" } },
    { ...checkout, metadata: {} },
  ]) {
    const provider = create(
      async () => "fixture-token",
      async () => Response.json(payload),
    );
    assert.equal(await provider.inspect(attempt), null);
  }
});

test("provider error or malformed response leaves order unverified", async () => {
  for (const response of [
    new Response(null, { status: 503 }),
    new Response("invalid JSON"),
  ]) {
    const provider = create(
      async () => "fixture-token",
      async () => response,
    );
    assert.equal(await provider.readOrder(attempt, 123), null);
  }
});
