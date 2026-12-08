import assert from "node:assert/strict";
import { test } from "node:test";
import { handleHelloAssoConnectionRequest } from "../.test-dist/supabase/functions/_shared/helloassoConnectionRequest.js";

const actorId = "20000000-0000-0000-0000-000000000001";
const clubId = "00000000-0000-0000-0000-000000000001";
const otherClub = "00000000-0000-0000-0000-000000000002";
const redirectUri = "https://example.test/helloasso/callback";

function fixture() {
  const calls = [];
  const deps = {
    enabled: true,
    environment: "sandbox",
    redirectUri,
    authenticate: async () => actorId,
    authorize: async (binding) => binding.clubId === clubId,
    begin: async (binding) => {
      calls.push({ action: "begin", binding });
      return { authorizationUrl: "https://example.test/authorize" };
    },
    finish: async (binding, state, code) => {
      calls.push({ action: "finish", binding, state, code });
      return { compliance: "eligible" };
    },
    status: async (binding) => {
      calls.push({ action: "status", binding });
      return {
        connected: true,
        compliance: "eligible",
        chargesEnabled: false,
        refundsEnabled: false,
        secret: "fixture-private",
      };
    },
  };
  return { deps, calls };
}

function request(body, options = {}) {
  const { method = "POST", authenticated = true } = options;
  return new Request("https://example.test/api", {
    method,
    headers: authenticated ? { authorization: "Bearer fixture" } : {},
    body: method === "POST" ? JSON.stringify(body) : undefined,
  });
}

test("disabled feature and unauthenticated requests cannot invoke operations", async () => {
  const f = fixture();
  f.deps.enabled = false;
  assert.equal(
    (
      await handleHelloAssoConnectionRequest(
        request({ action: "begin", clubId }),
        f.deps,
      )
    ).status,
    503,
  );
  f.deps.enabled = true;
  assert.equal(
    (
      await handleHelloAssoConnectionRequest(
        request({ action: "begin", clubId }, { authenticated: false }),
        f.deps,
      )
    ).status,
    401,
  );
  f.deps.authenticate = async () => null;
  assert.equal(
    (
      await handleHelloAssoConnectionRequest(
        request({ action: "begin", clubId }),
        f.deps,
      )
    ).status,
    401,
  );
  assert.equal(f.calls.length, 0);
});

test("rejects foreign clubs and client-controlled identity or configuration", async () => {
  const f = fixture();
  assert.equal(
    (
      await handleHelloAssoConnectionRequest(
        request({ action: "begin", clubId: otherClub }),
        f.deps,
      )
    ).status,
    403,
  );
  for (const patch of [
    { actorId: "other-user" },
    { environment: "production" },
    { redirectUri: "https://example.test/other" },
    { organizationSlug: "other-beneficiary" },
  ]) {
    const response = await handleHelloAssoConnectionRequest(
      request({ action: "begin", clubId, ...patch }),
      f.deps,
    );
    assert.equal(response.status, 400);
  }
  assert.equal(f.calls.length, 0);
});

test("valid begin uses only authenticated identity and server configuration", async () => {
  const f = fixture();
  const response = await handleHelloAssoConnectionRequest(
    request({ action: "begin", clubId }),
    f.deps,
  );
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), {
    authorizationUrl: "https://example.test/authorize",
  });
  assert.deepEqual(f.calls, [
    {
      action: "begin",
      binding: { actorId, clubId, environment: "sandbox", redirectUri },
    },
  ]);
});

test("valid finish passes only a valid state and authorization code", async () => {
  const f = fixture();
  const state = "a".repeat(43);
  for (const patch of [
    { state: "short" },
    { code: "" },
    { code: "x".repeat(4097) },
  ]) {
    const response = await handleHelloAssoConnectionRequest(
      request({
        action: "finish",
        clubId,
        state,
        code: "fixture-code",
        ...patch,
      }),
      f.deps,
    );
    assert.equal(response.status, 400);
  }
  assert.equal(f.calls.length, 0);
  const response = await handleHelloAssoConnectionRequest(
    request({ action: "finish", clubId, state, code: "fixture-code" }),
    f.deps,
  );
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { compliance: "eligible" });
  assert.equal(f.calls.length, 1);
});

test("status projects only public fields and prevents caching", async () => {
  const f = fixture();
  const response = await handleHelloAssoConnectionRequest(
    request({ action: "status", clubId }),
    f.deps,
  );
  assert.equal(response.status, 200);
  assert.equal(response.headers.get("cache-control"), "no-store");
  assert.deepEqual(await response.json(), {
    connected: true,
    compliance: "eligible",
    chargesEnabled: false,
    refundsEnabled: false,
  });
});

test("provider failure returns a sanitized response", async () => {
  const f = fixture();
  f.deps.begin = async () => {
    throw new Error("fixture-private");
  };
  const response = await handleHelloAssoConnectionRequest(
    request({ action: "begin", clubId }),
    f.deps,
  );
  assert.equal(response.status, 400);
  assert.deepEqual(await response.json(), {
    error: "Connection operation failed",
  });
});
