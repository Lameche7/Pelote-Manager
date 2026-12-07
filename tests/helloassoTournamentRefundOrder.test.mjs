import assert from "node:assert/strict";
import { test } from "node:test";
import { verifyHelloAssoRefundOrder as verify } from "../.test-dist/supabase/functions/_shared/helloassoTournamentRefundOrder.js";

const expected = {
  environment: "sandbox",
  organizationSlug: "ci-club",
  orderId: 123,
  paymentId: 456,
  amountCents: 3000,
  providerRefundId: 789,
  accessToken: "fixture-access",
};
const refund = {
  id: 789,
  amount: 3000,
  amountTip: 0,
  status: "Processed",
};
const payment = {
  id: 456,
  amount: 3000,
  type: "Credit",
  state: "Refunded",
  refundOperations: [refund],
};
const order = {
  id: 123,
  organizationSlug: "ci-club",
  formType: "Checkout",
  payments: [payment],
};

test("original order independently confirms the full refund", async () => {
  for (const status of ["Processed", "PROCESSED"]) {
    let calls = 0;
    const result = await verify(expected, async (url, options) => {
      calls++;
      assert.equal(url, "https://api.helloasso-sandbox.com/v5/orders/123");
      assert.equal(options.method, "GET");
      assert.equal(options.redirect, "error");
      assert.equal(options.headers.Authorization, "Bearer fixture-access");
      return Response.json({
        ...order,
        payments: [{ ...payment, refundOperations: [{ ...refund, status }] }],
      });
    });
    assert.equal(result, true);
    assert.equal(calls, 1);
  }
});

test("wrong organization or order cannot confirm a refund", async () => {
  for (const payload of [
    null,
    [],
    {},
    { ...order, id: 124 },
    { ...order, organizationSlug: "other-club" },
    { ...order, formType: "Donation" },
    { ...order, payments: [] },
    { ...order, payments: [payment, payment] },
  ]) {
    assert.equal(
      await verify(expected, async () => Response.json(payload)),
      false,
    );
  }
});

test("payment and refund evidence must agree exactly", async () => {
  for (const patch of [
    { id: 457 },
    { amount: 2999 },
    { type: "Debit" },
    { state: "Refunding" },
    { refundOperations: [] },
    { refundOperations: [refund, refund] },
    { refundOperations: [{ ...refund, id: 790 }] },
    { refundOperations: [{ ...refund, amount: 2999 }] },
    { refundOperations: [{ ...refund, amountTip: 100 }] },
    { refundOperations: [{ ...refund, status: "Pending" }] },
  ]) {
    assert.equal(
      await verify(expected, async () =>
        Response.json({ ...order, payments: [{ ...payment, ...patch }] }),
      ),
      false,
    );
  }
});

test("invalid inputs do not contact the provider", async () => {
  for (const patch of [
    { environment: "unknown" },
    { organizationSlug: "bad/slug" },
    { orderId: 0 },
    { paymentId: -1 },
    { amountCents: 1.5 },
    { providerRefundId: 0 },
    { accessToken: "bad token" },
  ]) {
    let calls = 0;
    assert.equal(
      await verify({ ...expected, ...patch }, async () => {
        calls++;
        return Response.json(order);
      }),
      false,
    );
    assert.equal(calls, 0);
  }
});

test("provider failures cannot confirm a refund", async () => {
  for (const response of [
    new Response(null, { status: 403 }),
    new Response(null, { status: 404 }),
    new Response(null, { status: 500 }),
    new Response("invalid JSON"),
  ]) {
    assert.equal(await verify(expected, async () => response), false);
  }
  assert.equal(
    await verify(expected, async () => {
      throw new Error("fixture network unavailable");
    }),
    false,
  );
});
