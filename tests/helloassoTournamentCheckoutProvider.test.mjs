import assert from "node:assert/strict";
import { test } from "node:test";
import { createHelloAssoTournamentCheckout } from "../.test-dist/supabase/functions/_shared/helloassoTournamentCheckoutProvider.js";

const input = {
  environment: "sandbox",
  organizationSlug: "ci-club",
  attemptId: "00000000-0000-0000-0000-000000000001",
  amountCents: 2000,
  accessToken: "fixture-token",
};

test("checkout sends the exact beneficiary, amount and attempt reference", async () => {
  const result = await createHelloAssoTournamentCheckout(
    input,
    async (url, options) => {
      assert.equal(
        url,
        "https://api.helloasso-sandbox.com/v5/organizations/ci-club/checkout-intents",
      );
      assert.equal(options.method, "POST");
      assert.equal(options.redirect, "error");
      assert.equal(options.headers.Authorization, "Bearer fixture-token");
      const body = JSON.parse(options.body);
      assert.equal(body.totalAmount, 2000);
      assert.equal(body.initialAmount, 2000);
      assert.equal(body.containsDonation, false);
      assert.deepEqual(body.metadata, {
        pilotokiTournamentAttemptId: input.attemptId,
      });
      const callback = new URL(body.returnUrl);
      assert.equal(callback.origin, "https://app.pelotemanager.fr");
      assert.equal(callback.searchParams.get("attempt"), input.attemptId);
      assert.equal(body.backUrl, body.returnUrl);
      assert.equal(body.errorUrl, body.returnUrl);
      return Response.json({
        id: 123,
        redirectUrl: "https://www.helloasso-sandbox.com/checkout/123",
      });
    },
  );
  assert.deepEqual(result, {
    checkoutIntentId: 123,
    redirectUrl: "https://www.helloasso-sandbox.com/checkout/123",
  });
});

test("invalid inputs never contact the provider", async () => {
  for (const change of [
    { amountCents: 0 },
    { amountCents: 1.5 },
    { organizationSlug: "../other" },
    { attemptId: "invalid" },
    { environment: "unknown" },
    { accessToken: "fixture token" },
  ]) {
    let calls = 0;
    await assert.rejects(
      createHelloAssoTournamentCheckout({ ...input, ...change }, async () => {
        calls++;
        return Response.json({});
      }),
      /Invalid HelloAsso checkout configuration/,
    );
    assert.equal(calls, 0);
  }
});

test("invalid responses and cross-environment redirects require reconciliation", async () => {
  for (const response of [
    { id: 0, redirectUrl: "https://www.helloasso-sandbox.com/checkout/123" },
    { id: 123, redirectUrl: "https://www.helloasso.com/checkout/123" },
    { id: 123, redirectUrl: "https://helloasso-sandbox.com.evil.example/" },
    { id: 123, redirectUrl: "http://www.helloasso-sandbox.com/" },
    { id: 123, redirectUrl: "https://user@helloasso-sandbox.com/" },
  ]) {
    await assert.rejects(
      createHelloAssoTournamentCheckout(input, async () =>
        Response.json(response),
      ),
      /checkout outcome requires reconciliation/,
    );
  }
});

test("network failure never automatically retries checkout creation", async () => {
  let calls = 0;
  await assert.rejects(
    createHelloAssoTournamentCheckout(input, async () => {
      calls++;
      throw new Error("fixture network error");
    }),
    /checkout outcome requires reconciliation/,
  );
  assert.equal(calls, 1);
});
