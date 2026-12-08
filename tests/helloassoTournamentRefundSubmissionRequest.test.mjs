import assert from "node:assert/strict";
import { test } from "node:test";
import { handleSandboxHelloAssoRefundSubmission as handle } from "../.test-dist/supabase/functions/_shared/helloassoTournamentRefundSubmissionRequest.js";

const actor = "00000000-0000-0000-0000-000000000001";
const refundId = "00000000-0000-0000-0000-000000000002";
const clubId = "00000000-0000-0000-0000-000000000003";
const body = { refundId, clubId };

function request(value = body, authorization = "Bearer fixture") {
  return new Request("https://example.test/submit", {
    method: "POST",
    headers: { authorization },
    body: JSON.stringify(value),
  });
}

function deps(patch = {}) {
  return {
    enabled: true,
    environment: "sandbox",
    authenticate: async () => actor,
    execute: async () => assert.fail("Unexpected refund submission"),
    ...patch,
  };
}

test("submission uses verified actor and exact refund scope", async () => {
  const result = await handle(
    request(),
    deps({
      execute: async (...args) => {
        assert.deepEqual(args, [actor, refundId, clubId]);
        return "pending";
      },
    }),
  );
  assert.equal(result.status, 200);
  assert.equal(result.headers.get("cache-control"), "no-store");
  assert.deepEqual(await result.json(), { status: "pending" });
});

test("production and disabled execution never reach refund service", async () => {
  for (const patch of [{ enabled: false }, { environment: "production" }]) {
    assert.equal((await handle(request(), deps(patch))).status, 503);
  }
});

test("missing and invalid sessions cannot submit refunds", async () => {
  assert.equal((await handle(request(body, ""), deps())).status, 401);
  assert.equal(
    (await handle(request(), deps({ authenticate: async () => null }))).status,
    401,
  );
});

test("client cannot supply amount, beneficiary, actor or environment overrides", async () => {
  for (const extra of [
    { amountCents: 1 },
    { actorId: actor },
    { environment: "production" },
    { paymentId: 123 },
    { refundId: "invalid" },
  ]) {
    assert.equal(
      (await handle(request({ ...body, ...extra }), deps())).status,
      400,
    );
  }
});

test("uncertain outcomes do not permit retry or report completion", async () => {
  for (const outcome of ["uncertain", "reconcile"]) {
    let calls = 0;
    const result = await handle(
      request(),
      deps({
        execute: async () => {
          calls++;
          return outcome;
        },
      }),
    );
    assert.equal(calls, 1);
    assert.deepEqual(await result.json(), { status: "reconcile" });
  }
});
