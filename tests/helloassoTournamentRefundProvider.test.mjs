import assert from "node:assert/strict";
import { test } from "node:test";
import { submitHelloAssoTournamentRefund as submit } from "../.test-dist/supabase/functions/_shared/helloassoTournamentRefundProvider.js";

const input = {
  enabled: true,
  environment: "sandbox",
  paymentId: 123,
  amountCents: 3000,
  accessToken: "fixture-token",
};

test("refund sends the exact amount without canceling the order", async () => {
  let calls = 0;
  const result = await submit(input, async (url, options) => {
    calls++;
    const parsed = new URL(url);
    assert.equal(parsed.origin, "https://api.helloasso-sandbox.com");
    assert.equal(parsed.pathname, "/v5/payments/123/refund");
    assert.equal(parsed.searchParams.get("amount"), "3000");
    assert.equal(parsed.searchParams.get("cancelOrder"), "false");
    assert.equal(parsed.searchParams.get("sendRefundMail"), "true");
    assert.equal(options.method, "POST");
    assert.equal(options.redirect, "error");
    assert.equal(options.headers.Authorization, "Bearer fixture-token");
    return new Response(null, { status: 200 });
  });
  assert.equal(result, "pending");
  assert.equal(calls, 1);
});

test("disabled or invalid refund never reaches the provider", async () => {
  const forbidden = async () => assert.fail("Unexpected refund request");
  assert.equal(
    await submit({ ...input, enabled: false }, forbidden),
    "disabled",
  );
  for (const patch of [
    { paymentId: 0 },
    { amountCents: -1 },
    { amountCents: 1.5 },
    { environment: "other" },
    { accessToken: "bad token" },
  ]) {
    assert.equal(await submit({ ...input, ...patch }, forbidden), "invalid");
  }
});

test("provider rejection and network ambiguity never trigger a retry", async () => {
  for (const status of [400, 401, 403, 429, 500]) {
    let calls = 0;
    assert.equal(
      await submit(input, async () => {
        calls++;
        return new Response(null, { status });
      }),
      "uncertain",
    );
    assert.equal(calls, 1);
  }
  let calls = 0;
  assert.equal(
    await submit(input, async () => {
      calls++;
      throw new Error("fixture network failure");
    }),
    "uncertain",
  );
  assert.equal(calls, 1);
});
