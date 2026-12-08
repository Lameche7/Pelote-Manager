import assert from "node:assert/strict";
import { test } from "node:test";
import { verifyHelloAssoTournamentOrder as verify } from "../.test-dist/supabase/functions/_shared/helloassoTournamentFinancialEvidence.js";

const expected = {
  orderId: 123,
  checkoutIntentId: 456,
  organizationSlug: "ci-club",
  amountCents: 3000,
  environment: "production",
};
const payment = {
  id: 789,
  amount: 3000,
  paymentMeans: "Card",
  type: "Credit",
  state: "Authorized",
  refundOperations: [],
  cashOutState: "Transfered",
  amountTip: 0,
  installmentNumber: 1,
};
const order = {
  id: 123,
  checkoutIntentId: 456,
  organizationSlug: "ci-club",
  formType: "Checkout",
  payments: [payment],
};

test("synthetic full authorized card payment matches expected registration", () => {
  assert.deepEqual(verify(expected, order), {
    kind: "verified",
    paymentId: 789,
    orderId: 123,
  });
});

test("wrong identity and multiple payments require review", () => {
  for (const patch of [
    { id: 124 },
    { checkoutIntentId: 457 },
    { organizationSlug: "other-club" },
    { formType: "Membership" },
    { payments: [] },
    { payments: [payment, payment] },
  ]) {
    assert.deepEqual(verify(expected, { ...order, ...patch }), {
      kind: "review",
    });
  }
});

test("financial inconsistencies and refunds require review", () => {
  for (const patch of [
    { amount: 2000 },
    { amount: 4000 },
    { amount: "3000" },
    { state: "Pending" },
    { state: "Refunded" },
    { state: "Contested" },
    { state: "Refunding" },
    { refundOperations: [{}] },
    { cashOutState: "Refunded" },
    { paymentMeans: "Check" },
    { amountTip: 100 },
    { installmentNumber: 2 },
    { id: 0 },
  ]) {
    assert.deepEqual(
      verify(expected, { ...order, payments: [{ ...payment, ...patch }] }),
      { kind: "review" },
    );
  }
});

test("missing mandatory evidence fails closed", () => {
  for (const field of ["refundOperations", "state", "amount", "id"]) {
    const incomplete = { ...payment };
    delete incomplete[field];
    assert.deepEqual(verify(expected, { ...order, payments: [incomplete] }), {
      kind: "review",
    });
  }
  assert.deepEqual(verify(expected, null), { kind: "review" });
});

test("preproduction-only status never confirms a production payment", () => {
  assert.deepEqual(
    verify(expected, {
      ...order,
      payments: [{ ...payment, state: "AuthorizedPreprod" }],
    }),
    { kind: "review" },
  );
});
