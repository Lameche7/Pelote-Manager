import assert from "node:assert/strict";
import { test } from "node:test";
import { refreshHelloAssoCredential } from "../.test-dist/supabase/functions/_shared/helloassoRefreshFlow.js";

const now = 1800000000000;
const envelope = {
  version: 1,
  keyVersion: "ci-v1",
  nonce: "fixture",
  ciphertext: "fixture",
};
const credential = {
  credentialRef: "ci-ref",
  clubId: "ci-club",
  environment: "sandbox",
  organizationSlug: "ci-association",
  revision: 1,
  accessExpiresAt: now + 60000,
  refreshExpiresAt: now + 86400000,
  envelope,
};

function fixture() {
  const calls = [];
  let claimed = false;
  const deps = {
    now: () => now,
    newClaim: () => crypto.randomUUID(),
    claim: async () => {
      calls.push("claim");
      if (claimed) return false;
      claimed = true;
      return true;
    },
    open: async () => {
      calls.push("open");
      return "fixture-refresh";
    },
    exchange: async () => {
      calls.push("exchange");
      return {
        organizationSlug: credential.organizationSlug,
        accessToken: "fixture-access",
        refreshToken: "fixture-next-refresh",
        expiresIn: 1800,
        refreshLifetimeSeconds: 86400,
      };
    },
    seal: async () => {
      calls.push("seal");
      return envelope;
    },
    complete: async () => {
      calls.push("complete");
      return true;
    },
    fail: async () => {
      calls.push("fail");
      return true;
    },
  };
  return { deps, calls };
}

test("fresh or expired credentials do not trigger a provider call", async () => {
  const { deps, calls } = fixture();
  assert.equal(
    await refreshHelloAssoCredential(
      { ...credential, accessExpiresAt: now + 600000 },
      deps,
    ),
    "not_due",
  );
  assert.equal(
    await refreshHelloAssoCredential(
      { ...credential, refreshExpiresAt: now },
      deps,
    ),
    "expired",
  );
  assert.deepEqual(calls, []);
});

test("concurrent refreshes permit only one exchange", async () => {
  const { deps, calls } = fixture();
  const results = await Promise.all([
    refreshHelloAssoCredential(credential, deps),
    refreshHelloAssoCredential(credential, deps),
  ]);
  assert.deepEqual(results.sort(), ["busy", "renewed"]);
  assert.equal(calls.filter((call) => call === "exchange").length, 1);
  assert.equal(calls.filter((call) => call === "complete").length, 1);
});

test("renewal persists encrypted replacement and conservative expiries", async () => {
  const { deps } = fixture();
  deps.complete = async (target, claim, replacement) => {
    assert.equal(target, credential);
    assert.ok(claim);
    assert.deepEqual(replacement, {
      envelope,
      accessExpiresAt: now + 1800000,
      refreshExpiresAt: now + 86400000,
    });
    return true;
  };
  assert.equal(await refreshHelloAssoCredential(credential, deps), "renewed");
});

test("unexpected beneficiary never reaches persistence", async () => {
  const { deps, calls } = fixture();
  const exchange = deps.exchange;
  deps.exchange = async () => ({
    ...(await exchange()),
    organizationSlug: "other-association",
  });
  assert.equal(await refreshHelloAssoCredential(credential, deps), "reconnect");
  assert.deepEqual(calls, ["claim", "open", "exchange", "fail"]);
});

test("lost provider response is never automatically retried", async () => {
  const { deps, calls } = fixture();
  deps.exchange = async () => {
    calls.push("exchange");
    throw new Error("fixture timeout");
  };
  assert.equal(await refreshHelloAssoCredential(credential, deps), "reconnect");
  assert.deepEqual(calls, ["claim", "open", "exchange", "fail"]);
});

test("failed persistence with unavailable recovery remains uncertain", async () => {
  const { deps, calls } = fixture();
  deps.complete = async () => false;
  deps.fail = async () => {
    throw new Error("fixture database unavailable");
  };
  assert.equal(await refreshHelloAssoCredential(credential, deps), "uncertain");
  assert.equal(calls.filter((call) => call === "exchange").length, 1);
});
