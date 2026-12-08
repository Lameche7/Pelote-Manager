import assert from "node:assert/strict";
import { test } from "node:test";
import { createHelloAssoConnectionService } from "../.test-dist/supabase/functions/_shared/helloassoConnectionService.js";

const actorId = "20000000-0000-0000-0000-000000000001";
const clubId = "00000000-0000-0000-0000-000000000001";
const credentialRef = "30000000-0000-0000-0000-000000000001";
const existingRef = "30000000-0000-0000-0000-000000000002";
const redirectUri = "https://example.test/helloasso/callback";
const state = "a".repeat(43);
const stateHash = "b".repeat(64);
const now = Date.UTC(2026, 11, 7);
const envelope = {
  version: 1,
  keyVersion: "ci-v1",
  nonce: "fixture-nonce",
  ciphertext: "fixture-ciphertext",
};

function fixture({ existing = false, enabled = true, lifetime = 86400 } = {}) {
  const calls = [];
  let pending = null;
  let exchanged = 0;
  let allowed = true;
  const handler = createHelloAssoConnectionService({
    enabled,
    environment: "sandbox",
    redirectUri,
    refreshLifetimeSeconds: lifetime,
    authenticate: async () => actorId,
    provider: {
      now: () => now,
      proof: async () => ({
        state,
        stateHash,
        verifier: "fixture-verifier",
        challenge: "fixture-challenge",
      }),
      authorizationUrl: () => "https://example.test/authorize",
      sealVerifier: async () => envelope,
      openVerifier: async () => "fixture-verifier",
      hashState: async () => stateHash,
      exchange: async () => {
        exchanged++;
        return {
          accessToken: "fixture-access",
          refreshToken: "fixture-refresh",
          organizationSlug: "ci-association",
          expiresIn: 1800,
        };
      },
      compliance: async () => "eligible",
      sealTokens: async (_binding, ref) => {
        assert.equal(ref, existing ? existingRef : credentialRef);
        return envelope;
      },
      newCredentialRef: () => credentialRef,
    },
    query: async (statement, parameters) => {
      calls.push({ statement, parameters });
      let value;
      if (statement.includes("get_helloasso_connection_status")) {
        value =
          allowed && parameters[0] === actorId && parameters[1] === clubId
            ? {
                connected: existing,
                compliance: "unknown",
                chargesEnabled: false,
                refundsEnabled: false,
              }
            : null;
      } else if (statement.includes("begin_helloasso_state")) {
        pending = parameters.slice(0, 5);
        value = true;
      } else if (statement.includes("consume_authorized_helloasso_state")) {
        value =
          pending &&
          pending.every((field, index) => field === parameters[index])
            ? envelope
            : null;
        if (value) pending = null;
      } else if (statement.includes("resolve_helloasso_connection_target")) {
        value = existing
          ? {
              kind: "existing",
              organizationSlug: "ci-association",
              credentialRef: existingRef,
              revision: 4,
            }
          : { kind: "first" };
      } else if (
        statement.includes("finalize_helloasso_connection") ||
        statement.includes("reconnect_helloasso_connection")
      ) {
        value = true;
      } else {
        throw new Error("Unexpected query");
      }
      return [{ value }];
    },
  });
  async function send(action, extra = {}) {
    return handler(
      new Request("https://example.test/api", {
        method: "POST",
        headers: { authorization: "Bearer fixture" },
        body: JSON.stringify({ action, clubId, ...extra }),
      }),
    );
  }
  return {
    send,
    calls,
    get exchanged() {
      return exchanged;
    },
    deny() {
      allowed = false;
    },
  };
}

test("assembled service remains disabled without confirmed refresh lifetime", async () => {
  for (const options of [{ enabled: false }, { lifetime: null }]) {
    const f = fixture(options);
    assert.equal((await f.send("begin")).status, 503);
    assert.equal(f.calls.length, 0);
  }
});

test("assembled service creates a first connection and rejects replay", async () => {
  const f = fixture();
  assert.equal((await f.send("begin")).status, 200);
  const response = await f.send("finish", { state, code: "fixture-code" });
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { compliance: "eligible" });
  const write = f.calls.find(({ statement }) =>
    statement.includes("finalize_helloasso_connection"),
  );
  assert.ok(write);
  assert.equal(write.parameters[6], credentialRef);
  assert.equal(write.parameters.at(-1), "2026-12-08T00:00:00.000Z");
  assert.equal(JSON.stringify(write).includes("fixture-access"), false);
  assert.equal(
    (await f.send("finish", { state, code: "fixture-code" })).status,
    400,
  );
  assert.equal(f.exchanged, 1);
});

test("assembled service reconnects using the existing reference and revision", async () => {
  const f = fixture({ existing: true });
  assert.equal((await f.send("begin")).status, 200);
  assert.equal(
    (await f.send("finish", { state, code: "fixture-code" })).status,
    200,
  );
  const write = f.calls.find(({ statement }) =>
    statement.includes("reconnect_helloasso_connection"),
  );
  assert.ok(write);
  assert.equal(write.parameters[6], existingRef);
  assert.equal(write.parameters[7], 4);
  assert.equal(
    f.calls.some(({ statement }) =>
      statement.includes("finalize_helloasso_connection"),
    ),
    false,
  );
});

test("revoked rights and foreign clubs prevent provider exchange", async () => {
  const f = fixture();
  assert.equal((await f.send("begin", { clubId: existingRef })).status, 403);
  assert.equal((await f.send("begin")).status, 200);
  f.deny();
  assert.equal(
    (await f.send("finish", { state, code: "fixture-code" })).status,
    403,
  );
  assert.equal(f.exchanged, 0);
});
