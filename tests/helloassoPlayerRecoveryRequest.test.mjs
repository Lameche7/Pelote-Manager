import assert from "node:assert/strict";
import { test } from "node:test";
import { handleHelloAssoPlayerRecoveryRequest as handle } from "../.test-dist/supabase/functions/_shared/helloassoPlayerRecoveryRequest.js";

const actor = "00000000-0000-0000-0000-000000000001";
const teamId = "00000000-0000-0000-0000-000000000002";
const attemptId = "00000000-0000-0000-0000-000000000003";
const attempt = {
  attemptId,
  teamId,
  clubId: "club-fixture",
  credentialRef: "credential-fixture",
  organizationSlug: "ci-recovery",
  environment: "sandbox",
  checkoutIntentId: 123,
  status: "open",
  createdAt: 1000000,
};

function request(body = { teamId }, authorization = "Bearer fixture") {
  return new Request("https://example.test/recovery", {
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
      loadAuthorizedAttempt: async (...args) => {
        calls.push("load");
        assert.deepEqual(args, [actor, teamId, "sandbox"]);
        return attempt;
      },
      openInspectionToken: async () => {
        calls.push("token");
        return "fixture-token";
      },
      request: async (_url, options) => {
        calls.push("get");
        assert.equal(options.method, "GET");
        return Response.json({
          id: 123,
          metadata: { pilotokiTournamentAttemptId: attemptId },
          order: null,
        });
      },
      now: () => attempt.createdAt + 45 * 60_000,
      ...overrides,
    },
  };
}

test("abandonment observation is advisory and does not permit retry", async () => {
  const { calls, deps } = fixture();
  const response = await handle(request(), deps);
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), {
    status: "abandonment_review",
    attemptId,
  });
  assert.deepEqual(calls, ["auth", "load", "token", "get"]);
});

test("production and disabled recovery never authenticate or inspect", async () => {
  for (const patch of [{ enabled: false }, { environment: "production" }]) {
    const { calls, deps } = fixture(patch);
    assert.equal((await handle(request(), deps)).status, 503);
    assert.deepEqual(calls, []);
  }
});

test("forged authority or expiry cannot be submitted by the player", async () => {
  for (const extra of [
    { actorId: actor },
    { environment: "production" },
    { finalAbandonmentConfirmed: true },
    { attemptId },
  ]) {
    const { calls, deps } = fixture();
    assert.equal(
      (await handle(request({ teamId, ...extra }), deps)).status,
      400,
    );
    assert.deepEqual(calls, ["auth"]);
  }
});

test("missing ownership fails without a provider call", async () => {
  const { calls, deps } = fixture({
    loadAuthorizedAttempt: async () => null,
  });
  const result = await handle(request(), deps);
  assert.equal(result.status, 503);
  assert.deepEqual(await result.json(), { status: "unavailable" });
  assert.deepEqual(calls, ["auth"]);
});

test("provider outage cannot be interpreted as definitive abandonment", async () => {
  const { deps } = fixture({
    request: async () => new Response(null, { status: 503 }),
  });
  const result = await handle(request(), deps);
  assert.deepEqual(await result.json(), {
    status: "pending_verification",
    attemptId,
  });
});
