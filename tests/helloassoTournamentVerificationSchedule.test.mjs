import assert from "node:assert/strict";
import { test } from "node:test";
import { handleHelloAssoVerificationSchedule as handle } from "../.test-dist/supabase/functions/_shared/helloassoTournamentVerificationSchedule.js";

function fixture(overrides = {}) {
  const calls = [];
  return {
    calls,
    deps: {
      enabled: true,
      environment: "sandbox",
      authenticateScheduler: async () => {
        calls.push("authenticate");
        return true;
      },
      run: async () => {
        calls.push("run");
        return {
          enabled: true,
          processed: 2,
          counts: { completed: 1, deferred: 1, stale: 0, errors: 0 },
        };
      },
      ...overrides,
    },
  };
}

function request(options = {}) {
  return new Request("https://example.test/schedule", {
    method: "POST",
    headers: { authorization: "Bearer fixture" },
    ...options,
  });
}

test("authorized scheduler receives aggregate counts only", async () => {
  const { calls, deps } = fixture();
  const response = await handle(request(), deps);
  assert.equal(response.status, 200);
  assert.equal(response.headers.get("cache-control"), "no-store");
  assert.deepEqual(await response.json(), {
    status: "processed",
    processed: 2,
    completed: 1,
    deferred: 1,
    stale: 0,
    errors: 0,
  });
  assert.deepEqual(calls, ["authenticate", "run"]);
});

test("disabled or production scheduler cannot run", async () => {
  for (const patch of [{ enabled: false }, { environment: "production" }]) {
    const { calls, deps } = fixture(patch);
    assert.equal((await handle(request(), deps)).status, 503);
    assert.deepEqual(calls, []);
  }
});

test("scheduler rejects missing or unauthorized credentials", async () => {
  const { calls, deps } = fixture();
  assert.equal((await handle(request({ headers: {} }), deps)).status, 401);
  assert.deepEqual(calls, []);
  assert.equal(
    (
      await handle(request(), {
        ...deps,
        authenticateScheduler: async () => false,
      })
    ).status,
    401,
  );
  assert.deepEqual(calls, []);
});

test("caller cannot select a club or override batch configuration", async () => {
  const { calls, deps } = fixture();
  const response = await handle(
    request({
      body: JSON.stringify({ limit: 500, environment: "production" }),
    }),
    deps,
  );
  assert.equal(response.status, 400);
  assert.deepEqual(calls, ["authenticate"]);
});

test("scheduler rejects invalid aggregate counts", async () => {
  const { deps } = fixture({
    run: async () => ({
      enabled: true,
      processed: 11,
      counts: { completed: 11, deferred: 0, stale: 0, errors: 0 },
    }),
  });
  assert.equal((await handle(request(), deps)).status, 503);
});
