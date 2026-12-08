import assert from "node:assert/strict";
import { test } from "node:test";
import { createSandboxHelloAssoWebhookHandler as create } from "../.test-dist/supabase/functions/_shared/helloassoSandboxWebhookHandler.js";

const attemptId = "00000000-0000-0000-0000-000000000001";
const payload = JSON.stringify({
  eventType: "Payment",
  metadata: { pilotokiTournamentAttemptId: attemptId },
  data: { amount: 1, state: "Authorized" },
  environment: "production",
});

function request(body = payload, contentType = "application/json") {
  return new Request("https://example.test/webhook", {
    method: "POST",
    headers: { "content-type": contentType },
    body,
  });
}

function config(patch = {}) {
  return {
    enabled: true,
    environment: "sandbox",
    authenticate: async () => true,
    query: async () => assert.fail("Unexpected SQL"),
    ...patch,
  };
}

test("authenticated webhook queues only the hint and server environment", async () => {
  const handler = create(
    config({
      authenticate: async (headers, body) => {
        assert.equal(headers.get("content-type"), "application/json");
        assert.equal(new TextDecoder().decode(body), payload);
        return true;
      },
      query: async (sql, args) => {
        assert.match(sql, /enqueue_helloasso_tournament_verification/);
        assert.deepEqual(args, [attemptId, "sandbox", "Payment"]);
        return [{ value: true }];
      },
    }),
  );
  const response = await handler(request());
  assert.equal(response.status, 204);
  assert.equal(await response.text(), "");
  assert.equal(response.headers.get("cache-control"), "no-store");
});

test("disabled and production handlers never authenticate or queue", async () => {
  for (const patch of [{ enabled: false }, { environment: "production" }]) {
    const handler = create(
      config({
        ...patch,
        authenticate: async () => assert.fail("Unexpected authentication"),
      }),
    );
    assert.equal((await handler(request())).status, 503);
  }
});

test("unauthenticated or malformed notifications cannot enqueue", async () => {
  const denied = create(config({ authenticate: async () => false }));
  assert.equal((await denied(request())).status, 401);
  const handler = create(config());
  assert.equal((await handler(request("{"))).status, 400);
  assert.equal((await handler(request("{}", "text/plain"))).status, 415);
  assert.equal((await handler(request("x".repeat(65537)))).status, 413);
  assert.equal((await handler(request("{}"))).status, 204);
});

test("unknown attempts do not leak existence and queue errors request retry", async () => {
  const handler = create(config({ query: async () => [{ value: false }] }));
  assert.equal((await handler(request())).status, 204);
  const failed = create(
    config({
      query: async () => {
        throw new Error("Private fixture");
      },
    }),
  );
  assert.equal((await failed(request())).status, 503);
});
