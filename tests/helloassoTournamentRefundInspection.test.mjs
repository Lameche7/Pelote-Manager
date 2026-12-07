import assert from "node:assert/strict";
import { test } from "node:test";
import { inspectHelloAssoTournamentRefund as inspect } from "../.test-dist/supabase/functions/_shared/helloassoTournamentRefundInspection.js";

const expected = {
  environment: "sandbox",
  paymentId: 123,
  amountCents: 3000,
  accessToken: "fixture-access",
};
const refund = { id: 456, amount: 3000, status: "Processed" };
const payment = {
  id: 123,
  amount: 3000,
  paymentMeans: "Card",
  state: "Refunded",
  refundOperations: [refund],
};

test("read-only refund inspection accepts complete synthetic evidence", async () => {
  for (const status of ["Processed", "PROCESSED"]) {
    let calls = 0;
    const result = await inspect(expected, async (url, options) => {
      calls++;
      assert.equal(url, "https://api.helloasso-sandbox.com/v5/payments/123");
      assert.equal(options.method, "GET");
      assert.equal(options.redirect, "error");
      assert.equal(options.headers.Authorization, "Bearer fixture-access");
      return Response.json({
        ...payment,
        refundOperations: [{ ...refund, status }],
      });
    });
    assert.deepEqual(result, { kind: "verified", providerRefundId: 456 });
    assert.equal(calls, 1);
  }
});

test("incomplete or inconsistent financial evidence remains under review", async () => {
  for (const payload of [
    null,
    [],
    {},
    { ...payment, id: 124 },
    { ...payment, amount: 2999 },
    { ...payment, paymentMeans: "Cash" },
    { ...payment, state: "Refunding" },
    { ...payment, state: "Authorized" },
    { ...payment, refundOperations: [] },
    { ...payment, refundOperations: [refund, refund] },
    { ...payment, refundOperations: [{ ...refund, id: 0 }] },
    { ...payment, refundOperations: [{ ...refund, id: "456" }] },
    { ...payment, refundOperations: [{ ...refund, amount: 2999 }] },
    { ...payment, refundOperations: [{ ...refund, status: "Pending" }] },
  ]) {
    assert.deepEqual(
      await inspect(expected, async () => Response.json(payload)),
      { kind: "review" },
    );
  }
});

test("invalid inputs never contact provider", async () => {
  for (const patch of [
    { environment: "unknown" },
    { paymentId: 0 },
    { amountCents: -1 },
    { amountCents: 1.5 },
    { accessToken: "" },
    { accessToken: "bad token" },
  ]) {
    let calls = 0;
    assert.deepEqual(
      await inspect({ ...expected, ...patch }, async () => {
        calls++;
        return Response.json(payment);
      }),
      { kind: "review" },
    );
    assert.equal(calls, 0);
  }
});

test("provider errors and malformed JSON do not confirm a refund", async () => {
  for (const response of [
    new Response(null, { status: 401 }),
    new Response(null, { status: 404 }),
    new Response(null, { status: 500 }),
    new Response("invalid JSON"),
  ]) {
    assert.deepEqual(
      await inspect(expected, async () => response),
      { kind: "review" },
    );
  }
  assert.deepEqual(
    await inspect(expected, async () => {
      throw new Error("fixture network failure");
    }),
    { kind: "review" },
  );
});
