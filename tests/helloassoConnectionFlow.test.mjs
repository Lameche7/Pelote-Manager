import assert from "node:assert/strict";
import { test } from "node:test";
import {
  beginHelloAssoConnection,
  finishHelloAssoConnection,
} from "../.test-dist/supabase/functions/_shared/helloassoConnectionFlow.js";

const binding = {
  actorId: "ci-admin-a",
  clubId: "ci-club-a",
  environment: "sandbox",
  redirectUri: "https://example.test/helloasso/callback",
};
const state = "a".repeat(43);
const stateHash = "b".repeat(64);
const envelope = {
  version: 1,
  keyVersion: "ci-v1",
  nonce: "fixture-nonce",
  ciphertext: "fixture-ciphertext",
};

function fixture() {
  let pending = null;
  let candidate = null;
  let exchanges = 0;
  let allowed = true;
  let conflict = false;
  const deps = {
    authorize: async () => allowed,
    proof: async () => ({
      state,
      stateHash,
      verifier: "fixture-verifier",
      challenge: "fixture-challenge",
    }),
    authorizationUrl: () => "https://example.test/authorize",
    sealVerifier: async () => envelope,
    saveState: async (value) => {
      pending = value;
    },
    hashState: async (value) => (value === state ? stateHash : "unknown"),
    consumeState: async (value) => {
      if (
        !pending ||
        Object.entries(value).some(([key, field]) => pending[key] !== field)
      ) {
        return null;
      }
      const result = pending.verifierEnvelope;
      pending = null;
      return result;
    },
    openVerifier: async () => "fixture-verifier",
    exchange: async () => {
      exchanges++;
      return {
        accessToken: "fixture-access",
        refreshToken: "fixture-refresh",
        organizationSlug: "ci-association",
        expiresIn: 1800,
      };
    },
    compliance: async () => "eligible",
    sealTokens: async () => envelope,
    persist: async (value) => {
      if (conflict) return false;
      candidate = value;
      return true;
    },
    resolveTarget: async () => ({ kind: "first" }),
    newCredentialRef: () => "ci-ref",
    now: () => Date.UTC(2026, 11, 7),
  };
  return {
    deps,
    get candidate() {
      return candidate;
    },
    get exchanges() {
      return exchanges;
    },
    deny() {
      allowed = false;
    },
    conflict() {
      conflict = true;
    },
  };
}

test("complete connection never activates charges or refunds", async () => {
  const f = fixture();
  assert.deepEqual(await beginHelloAssoConnection(binding, f.deps), {
    authorizationUrl: "https://example.test/authorize",
  });
  assert.deepEqual(
    await finishHelloAssoConnection(binding, state, "code", f.deps),
    { compliance: "eligible" },
  );
  assert.equal(f.candidate.clubId, binding.clubId);
  assert.equal(f.candidate.expectedRevision, null);
  assert.equal(f.candidate.organizationSlug, "ci-association");
  assert.equal(f.candidate.chargesEnabled, false);
  assert.equal(f.candidate.refundsEnabled, false);
  assert.equal(f.candidate.accessExpiresAt, "2026-12-07T00:30:00.000Z");
  assert.equal(f.candidate.envelope, envelope);
  assert.equal("accessToken" in f.candidate, false);
  assert.equal("refreshToken" in f.candidate, false);
});

test("rejects foreign binding and consumes authorization only once", async () => {
  const f = fixture();
  await beginHelloAssoConnection(binding, f.deps);
  for (const patch of [
    { actorId: "ci-admin-b" },
    { clubId: "ci-club-b" },
    { environment: "production" },
    { redirectUri: "https://example.test/other" },
  ]) {
    await assert.rejects(
      finishHelloAssoConnection(
        { ...binding, ...patch },
        state,
        "code",
        f.deps,
      ),
      /Invalid authorization/,
    );
  }
  assert.equal(f.exchanges, 0);
  await finishHelloAssoConnection(binding, state, "code", f.deps);
  await assert.rejects(
    finishHelloAssoConnection(binding, state, "code", f.deps),
    /Invalid authorization/,
  );
  assert.equal(f.exchanges, 1);
});

test("denies initiation without administrator rights", async () => {
  const f = fixture();
  f.deny();
  await assert.rejects(
    beginHelloAssoConnection(binding, f.deps),
    /Access denied/,
  );
  assert.equal(f.exchanges, 0);
});

test("rechecks administrator rights after the provider exchange", async () => {
  const f = fixture();
  await beginHelloAssoConnection(binding, f.deps);
  f.deps.compliance = async () => {
    f.deny();
    return "eligible";
  };
  await assert.rejects(
    finishHelloAssoConnection(binding, state, "code", f.deps),
    /HelloAsso connection could not be completed/,
  );
  assert.equal(f.candidate, null);
});

test("unknown compliance does not enable any financial capability", async () => {
  const f = fixture();
  f.deps.compliance = async () => "unknown";
  await beginHelloAssoConnection(binding, f.deps);
  assert.deepEqual(
    await finishHelloAssoConnection(binding, state, "code", f.deps),
    { compliance: "unknown" },
  );
  assert.equal(f.candidate.chargesEnabled, false);
  assert.equal(f.candidate.refundsEnabled, false);
});

test("a persistence conflict prevents successful connection confirmation", async () => {
  const f = fixture();
  f.conflict();
  await beginHelloAssoConnection(binding, f.deps);
  await assert.rejects(
    finishHelloAssoConnection(binding, state, "code", f.deps),
    /HelloAsso connection could not be completed/,
  );
  assert.equal(f.candidate, null);
});

test("reconnect preserves reference and expected revision before encryption", async () => {
  const f = fixture();
  f.deps.resolveTarget = async () => ({
    kind: "existing",
    organizationSlug: "ci-association",
    credentialRef: "existing-ref",
    revision: 4,
  });
  f.deps.newCredentialRef = () => {
    throw new Error("Unexpected new reference");
  };
  f.deps.sealTokens = async (_binding, ref) => {
    assert.equal(ref, "existing-ref");
    return envelope;
  };
  await beginHelloAssoConnection(binding, f.deps);
  await finishHelloAssoConnection(binding, state, "code", f.deps);
  assert.equal(f.candidate.credentialRef, "existing-ref");
  assert.equal(f.candidate.expectedRevision, 4);
});

test("reconnect rejects a different beneficiary before encryption", async () => {
  const f = fixture();
  f.deps.resolveTarget = async () => ({
    kind: "existing",
    organizationSlug: "ci-other",
    credentialRef: "existing-ref",
    revision: 4,
  });
  let encrypted = false;
  f.deps.sealTokens = async () => {
    encrypted = true;
    return envelope;
  };
  await beginHelloAssoConnection(binding, f.deps);
  await assert.rejects(
    finishHelloAssoConnection(binding, state, "code", f.deps),
    /HelloAsso connection could not be completed/,
  );
  assert.equal(encrypted, false);
  assert.equal(f.candidate, null);
});
