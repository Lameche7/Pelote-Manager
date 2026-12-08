import assert from "node:assert/strict";
import { test } from "node:test";
import { createHelloAssoSandboxUserServices as create } from "../.test-dist/supabase/functions/_shared/helloassoSandboxUserServices.js";

const actor = "00000000-0000-0000-0000-000000000001";
const target = "00000000-0000-0000-0000-000000000002";

function request(body) {
  return new Request("https://example.test", {
    method: "POST",
    headers: { authorization: "Bearer fixture" },
    body: JSON.stringify(body),
  });
}

function config(patch = {}) {
  return {
    enabled: true,
    environment: "sandbox",
    getUser: async () => ({
      data: { user: { id: actor, is_anonymous: false } },
      error: null,
    }),
    query: async () => assert.fail("Unexpected SQL"),
    ...patch,
  };
}

test("mixed dispatch uses verified actor and explicit Stripe response", async () => {
  const services = create(
    config({
      query: async (sql, args) => {
        assert.match(sql, /resolve_sandbox_tournament_payment_dispatch/);
        assert.deepEqual(args, [actor, target]);
        return [{ value: { route: "stripe" } }];
      },
    }),
  );
  const response = await services.dispatch(request({ teamId: target }));
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { route: "stripe" });
});

test("disabled or production composition cannot authenticate or access SQL", async () => {
  for (const patch of [{ enabled: false }, { environment: "production" }]) {
    const services = create(
      config({
        ...patch,
        getUser: async () => assert.fail("Unexpected authentication"),
      }),
    );
    for (const handle of Object.values(services)) {
      assert.equal((await handle(request({}))).status, 503);
    }
  }
});

test("anonymous users cannot access any composed service", async () => {
  const services = create(
    config({
      getUser: async () => ({
        data: { user: { id: actor, is_anonymous: true } },
        error: null,
      }),
    }),
  );
  for (const handle of Object.values(services)) {
    const expected =
      handle === services.checkout || handle === services.recovery ? 503 : 401;
    assert.equal((await handle(request({}))).status, expected);
  }
});

test("configuration reads preserve scope and do not expose credentials", async () => {
  const services = create(
    config({
      query: async (sql, args) => {
        assert.match(sql, /get_activity_payment_preferences/);
        assert.deepEqual(args, [actor, target, "sandbox"]);
        return [{ value: { tournament: "helloasso" } }];
      },
    }),
  );
  const response = await services.preferences(
    request({ action: "read", clubId: target }),
  );
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), {
    environment: "sandbox",
    preferences: { tournament: "helloasso" },
  });
});

test("provider-facing services require a separate explicit opt-in", async () => {
  const services = create(config());
  assert.equal(
    (await services.checkout(request({ teamId: target }))).status,
    503,
  );
  assert.equal(
    (await services.recovery(request({ teamId: target }))).status,
    503,
  );
});

test("existing payment is reconciled without a new provider request", async () => {
  const services = create(
    config({
      payments: {
        enabled: true,
        resolveKey: async () => assert.fail("Unexpected key lookup"),
        request: async () => assert.fail("Unexpected provider call"),
        now: () => 0,
      },
      query: async (sql, args) => {
        assert.match(sql, /prepare_helloasso_tournament_checkout/);
        assert.deepEqual(args, [actor, target, "sandbox"]);
        return [{ value: { action: "reconcile", attempt_id: target } }];
      },
    }),
  );
  const response = await services.checkout(request({ teamId: target }));
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), {
    status: "reconcile",
    attemptId: target,
  });
});
