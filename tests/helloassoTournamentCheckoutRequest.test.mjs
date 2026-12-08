import assert from "node:assert/strict";
import { test } from "node:test";
import { handleHelloAssoTournamentCheckoutRequest as handle } from "../.test-dist/supabase/functions/_shared/helloassoTournamentCheckoutRequest.js";

const ids = Array.from(
  { length: 5 },
  (_, i) => `00000000-0000-0000-0000-00000000000${i + 1}`,
);
const [actor, teamId, attemptId, clubId, credentialRef] = ids;
const redirectUrl = "https://www.helloasso-sandbox.com/checkout/123";
const attempt = {
  action: "create",
  attemptId,
  teamId,
  clubId,
  credentialRef,
  environment: "sandbox",
  organizationSlug: "ci-club",
  amountCents: 3000,
};

function request(body = { teamId }, authorization = "Bearer fixture") {
  return new Request("https://example.test/checkout", {
    method: "POST",
    headers: { authorization },
    body: JSON.stringify(body),
  });
}

function fixture(overrides = {}) {
  const calls = [];
  return {
    calls,
    deps: {
      enabled: true,
      environment: "sandbox",
      authenticate: async () => {
        calls.push("auth");
        return actor;
      },
      prepare: async (...args) => {
        calls.push("prepare");
        assert.deepEqual(args, [actor, teamId, "sandbox"]);
        return attempt;
      },
      openAccessToken: async () => {
        calls.push("token");
        return "fixture-token";
      },
      request: async (_url, options) => {
        calls.push("provider");
        assert.equal(JSON.parse(options.body).totalAmount, 3000);
        return Response.json({ id: 123, redirectUrl });
      },
      save: async (value, result) => {
        calls.push("save");
        assert.deepEqual(value, attempt);
        assert.deepEqual(result, { checkoutIntentId: 123, redirectUrl });
        return true;
      },
      markUncertain: async () => {
        calls.push("uncertain");
        return true;
      },
      ...overrides,
    },
  };
}

test("authenticated player receives only a persisted safe redirect", async () => {
  const { calls, deps } = fixture();
  const response = await handle(request(), deps);
  assert.equal(response.status, 200);
  assert.equal(response.headers.get("cache-control"), "no-store");
  assert.deepEqual(await response.json(), {
    status: "redirect",
    attemptId,
    redirectUrl,
  });
  assert.deepEqual(calls, ["auth", "prepare", "token", "provider", "save"]);
});

test("disabled or production requests never reach authentication or SQL", async () => {
  for (const change of [{ enabled: false }, { environment: "production" }]) {
    const { calls, deps } = fixture(change);
    assert.equal((await handle(request(), deps)).status, 503);
    assert.deepEqual(calls, []);
  }
});

test("missing and invalid authentication never prepares a payment", async () => {
  const { calls, deps } = fixture();
  assert.equal((await handle(request({ teamId }, ""), deps)).status, 401);
  assert.deepEqual(calls, []);
  const invalid = fixture({ authenticate: async () => null });
  assert.equal((await handle(request(), invalid.deps)).status, 401);
  assert.deepEqual(invalid.calls, []);
});

test("client cannot override amount, beneficiary, actor or environment", async () => {
  for (const extra of [
    { amountCents: 1 },
    { clubId },
    { actorId: actor },
    { environment: "production" },
    { teamId: "invalid" },
  ]) {
    const { calls, deps } = fixture();
    assert.equal(
      (await handle(request({ teamId, ...extra }), deps)).status,
      400,
    );
    assert.deepEqual(calls, ["auth"]);
  }
});

test("existing payment returns reconciliation without provider request", async () => {
  const { calls, deps } = fixture({
    prepare: async () => ({ action: "reconcile", attemptId }),
  });
  const result = await handle(request(), deps);
  assert.equal(result.status, 200);
  assert.deepEqual(await result.json(), { status: "reconcile", attemptId });
  assert.deepEqual(calls, ["auth"]);
});

test("unrecorded redirect is never exposed after persistence failure", async () => {
  const { calls, deps } = fixture({ save: async () => false });
  const result = await handle(request(), deps);
  assert.deepEqual(await result.json(), { status: "reconcile", attemptId });
  assert.deepEqual(calls, [
    "auth",
    "prepare",
    "token",
    "provider",
    "uncertain",
  ]);
});

test("denied preparation does not expose private errors or contact provider", async () => {
  const { calls, deps } = fixture({
    prepare: async () => {
      throw new Error("private scope failure");
    },
  });
  const result = await handle(request(), deps);
  assert.equal(result.status, 503);
  assert.deepEqual(await result.json(), { status: "unavailable" });
  assert.deepEqual(calls, ["auth"]);
});
