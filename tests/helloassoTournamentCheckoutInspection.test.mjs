import assert from "node:assert/strict";
import { test } from "node:test";
import { inspectHelloAssoTournamentCheckout as inspect } from "../.test-dist/supabase/functions/_shared/helloassoTournamentCheckoutInspection.js";

const input = {
  environment: "sandbox",
  organizationSlug: "ci-club",
  attemptId: "00000000-0000-0000-0000-000000000001",
  checkoutIntentId: 123,
  accessToken: "fixture-token",
};
const metadata = { pilotokiTournamentAttemptId: input.attemptId };
const order = {
  id: 456,
  checkoutIntentId: 123,
  organizationSlug: "ci-club",
  formType: "Checkout",
};
const response = { id: 123, metadata, order };

test("inspection uses only GET on the scoped organization and intent", async () => {
  const result = await inspect(input, async (url, options) => {
    assert.equal(
      url,
      "https://api.helloasso-sandbox.com/v5/organizations/ci-club/checkout-intents/123",
    );
    assert.equal(options.method, "GET");
    assert.equal(options.redirect, "error");
    assert.equal(options.headers.Authorization, "Bearer fixture-token");
    assert.equal(options.body, undefined);
    return Response.json(response);
  });
  assert.deepEqual(result, { kind: "order_present", orderId: 456 });
});

test("explicitly absent order is an observation, not payment confirmation", async () => {
  assert.deepEqual(
    await inspect(input, async () =>
      Response.json({ id: 123, metadata, order: null }),
    ),
    { kind: "no_order" },
  );
});

test("wrong references and malformed orders fail closed", async () => {
  for (const patch of [
    { id: 124 },
    { metadata: { pilotokiTournamentAttemptId: "other" } },
    { metadata: null },
    { order: { ...order, checkoutIntentId: 124 } },
    { order: { ...order, organizationSlug: "other-club" } },
    { order: { ...order, formType: "Membership" } },
    { order: { ...order, id: -1 } },
    { order: [] },
    { order: undefined },
  ]) {
    assert.deepEqual(
      await inspect(input, async () =>
        Response.json({ ...response, ...patch }),
      ),
      { kind: "unavailable" },
    );
  }
});

test("provider errors never imply abandonment", async () => {
  for (const status of [401, 403, 404, 429, 500, 503]) {
    assert.deepEqual(
      await inspect(input, async () => new Response(null, { status })),
      { kind: "unavailable" },
    );
  }
  assert.deepEqual(
    await inspect(input, async () => {
      throw new Error("fixture network error");
    }),
    { kind: "unavailable" },
  );
});

test("invalid inputs do not reach the provider", async () => {
  for (const patch of [
    { environment: "unknown" },
    { organizationSlug: "../other" },
    { checkoutIntentId: 0 },
    { attemptId: "invalid" },
    { accessToken: "invalid token" },
  ]) {
    let calls = 0;
    assert.deepEqual(
      await inspect({ ...input, ...patch }, async () => {
        calls++;
        return Response.json(response);
      }),
      { kind: "unavailable" },
    );
    assert.equal(calls, 0);
  }
});
