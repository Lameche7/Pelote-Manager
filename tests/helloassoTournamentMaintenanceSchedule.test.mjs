import assert from "node:assert/strict";
import { test } from "node:test";
import { handleHelloAssoMaintenanceSchedule as handle } from "../.test-dist/supabase/functions/_shared/helloassoTournamentMaintenanceSchedule.js";

function fixture(patch = {}) {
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
          payments: {
            status: "processed",
            enabled: true,
            processed: 2,
            counts: { completed: 1, deferred: 1, stale: 0, errors: 0 },
          },
          refunds: {
            status: "processed",
            enabled: true,
            processed: 1,
            counts: { confirmed: 1, review: 0 },
          },
        };
      },
      ...patch,
    },
  };
}

function request(patch = {}) {
  return new Request("https://example.test/maintenance", {
    method: "POST",
    headers: { authorization: "Bearer fixture" },
    ...patch,
  });
}

test("authorized maintenance returns only separate aggregate outcomes", async () => {
  const { calls, deps } = fixture();
  const response = await handle(request(), deps);
  assert.equal(response.status, 200);
  assert.equal(response.headers.get("cache-control"), "no-store");
  assert.deepEqual(await response.json(), {
    status: "processed",
    payments: {
      status: "processed",
      processed: 2,
      completed: 1,
      deferred: 1,
      stale: 0,
      errors: 0,
    },
    refunds: { status: "processed", processed: 1, confirmed: 1, review: 0 },
  });
  assert.deepEqual(calls, ["authenticate", "run"]);
});

test("disabled or production maintenance never authenticates or runs", async () => {
  for (const patch of [{ enabled: false }, { environment: "production" }]) {
    const { calls, deps } = fixture(patch);
    assert.equal((await handle(request(), deps)).status, 503);
    assert.deepEqual(calls, []);
  }
});

test("invalid method, credentials and client overrides cannot run maintenance", async () => {
  const { calls, deps } = fixture();
  assert.equal((await handle(request({ method: "GET" }), deps)).status, 405);
  assert.equal((await handle(request({ headers: {} }), deps)).status, 401);
  assert.equal(
    (
      await handle(request(), {
        ...deps,
        authenticateScheduler: async () => false,
      })
    ).status,
    401,
  );
  assert.equal(
    (
      await handle(
        request({ body: JSON.stringify({ limit: 100 }) }),
        deps,
      )
    ).status,
    400,
  );
  assert.deepEqual(calls, ["authenticate"]);
});

test("partial failure preserves successful batch outcome", async () => {
  const { deps } = fixture({
    run: async () => ({
      enabled: true,
      payments: { status: "unavailable" },
      refunds: {
        status: "processed",
        enabled: true,
        processed: 1,
        counts: { confirmed: 0, review: 1 },
      },
    }),
  });
  const response = await handle(request(), deps);
  assert.equal(response.status, 503);
  assert.deepEqual(await response.json(), {
    status: "partial",
    payments: { status: "unavailable" },
    refunds: { status: "processed", processed: 1, confirmed: 0, review: 1 },
  });
});
