import assert from "node:assert/strict";
import { test } from "node:test";
import {
  createHelloAssoPlayerRouteDatabase,
  handleHelloAssoPlayerRouteRequest as handle,
} from "../.test-dist/supabase/functions/_shared/helloassoPlayerRouteRequest.js";

const actor = "00000000-0000-0000-0000-000000000001";
const teamId = "00000000-0000-0000-0000-000000000002";

function request(body = { teamId }, authorization = "Bearer fixture") {
  return new Request("https://example.test/route", {
    method: "POST",
    headers: { authorization },
    body: JSON.stringify(body),
  });
}

function deps(patch = {}) {
  return {
    enabled: true,
    environment: "sandbox",
    authenticate: async () => actor,
    resolve: async () => assert.fail("Unexpected lookup"),
    ...patch,
  };
}

test("player route reads exact scope and projects only allowed fields", async () => {
  const db = createHelloAssoPlayerRouteDatabase(async (sql, args) => {
    assert.match(sql, /resolve_sandbox_tournament_payment_route/);
    assert.deepEqual(args, [actor, teamId]);
    return [
      {
        value: { route: "helloasso", action: "start", private: "secret" },
      },
    ];
  });
  const result = await handle(request(), deps(db));
  assert.equal(result.status, 200);
  assert.deepEqual(await result.json(), {
    route: "helloasso",
    action: "start",
  });
});

test("disabled, production and forged identities cannot resolve routes", async () => {
  assert.equal((await handle(request(), deps({ enabled: false }))).status, 503);
  assert.equal(
    (await handle(request(), deps({ environment: "production" }))).status,
    503,
  );
  assert.equal((await handle(request({ teamId }, ""), deps())).status, 401);
  assert.equal(
    (await handle(request({ teamId, actorId: actor }), deps())).status,
    400,
  );
});

test("review, denial and unexpected routes never imply a new payment", async () => {
  for (const [value, status, expected] of [
    [{ route: "helloasso", action: "review" }, 200, "helloasso"],
    [{ route: "blocked", reason: "existing_stripe" }, 200, "blocked"],
    [null, 403, "blocked"],
    [{ route: "stripe", action: "start" }, 503, "blocked"],
    [{ route: "helloasso", action: "unknown" }, 503, "blocked"],
  ]) {
    const response = await handle(
      request(),
      deps({ resolve: async () => value }),
    );
    assert.equal(response.status, status);
    assert.equal((await response.json()).route, expected);
  }
});
