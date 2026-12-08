import assert from "node:assert/strict";
import { test } from "node:test";
import { decideHelloAssoCheckoutRecovery as decide } from "../.test-dist/supabase/functions/_shared/helloassoTournamentCheckoutRecovery.js";

const minute = 60_000;
const base = {
  status: "open",
  checkoutIntentId: 123,
  createdAt: 1_000_000,
  now: 1_000_000 + 45 * minute,
  observation: "no_order",
};

test("absence of an order before the abandonment window never authorizes recovery", () => {
  for (const elapsed of [0, 15 * minute, 45 * minute - 1]) {
    assert.equal(decide({ ...base, now: base.createdAt + elapsed }), "wait");
  }
  assert.equal(decide(base), "review_abandoned");
});

test("unknown or unavailable provider observation always requires verification", () => {
  for (const observation of ["not_checked", "unavailable"]) {
    assert.equal(decide({ ...base, observation }), "verify");
  }
});

test("an existing order takes precedence over elapsed time", () => {
  assert.equal(
    decide({ ...base, observation: "order_present" }),
    "review_payment",
  );
});

test("paid or refunded attempts never initiate another payment", () => {
  for (const status of ["paid", "refunded"]) {
    assert.equal(decide({ ...base, status }), "review_payment");
  }
});

test("unknown intent, invalid clock and terminal statuses remain blocked", () => {
  for (const patch of [
    { checkoutIntentId: null },
    { checkoutIntentId: -1 },
    { checkoutIntentId: 1.5 },
    { now: base.createdAt - 1 },
    { now: NaN },
    { status: "expired" },
    { status: "failed" },
    { status: "unknown" },
  ]) {
    assert.equal(decide({ ...base, ...patch }), "blocked");
  }
});
