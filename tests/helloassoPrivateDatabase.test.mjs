import assert from "node:assert/strict";
import { test } from "node:test";
import { createHelloAssoPrivateDatabase } from "../.test-dist/supabase/functions/_shared/helloassoPrivateDatabase.js";

const binding = {
  actorId: "20000000-0000-0000-0000-000000000001",
  clubId: "00000000-0000-0000-0000-000000000001",
  environment: "sandbox",
  redirectUri: "https://example.test/helloasso/callback",
};
const stateHash = "a".repeat(64);
const envelope = {
  version: 1,
  keyVersion: "ci-v1",
  nonce: "fixture-nonce",
  ciphertext: "fixture-ciphertext",
};
const candidate = {
  ...binding,
  stateHash,
  organizationSlug: "ci-association",
  credentialRef: "30000000-0000-0000-0000-000000000001",
  envelope,
  accessExpiresAt: "2027-01-01T00:30:00Z",
  compliance: "eligible",
  chargesEnabled: false,
  refundsEnabled: false,
};
const refreshExpiresAt = "2027-01-02T00:00:00Z";

function fixture(value) {
  const calls = [];
  const db = createHelloAssoPrivateDatabase(async (statement, parameters) => {
    calls.push({ statement, parameters });
    return [{ value }];
  });
  return { db, calls };
}

test("status and authorization expose only allowed fields", async () => {
  const status = {
    connected: true,
    compliance: "eligible",
    chargesEnabled: false,
    refundsEnabled: false,
  };
  const f = fixture({ ...status, secret: "fixture-private" });
  assert.deepEqual(await f.db.status(binding), status);
  assert.equal(await f.db.authorize(binding), true);
  assert.deepEqual(f.calls[0].parameters, [
    binding.actorId,
    binding.clubId,
    binding.environment,
  ]);
  assert.equal(await fixture(null).db.authorize(binding), false);
  await assert.rejects(fixture({ connected: true }).db.status(binding));
});

test("authorization state is saved using bound parameters", async () => {
  const f = fixture(true);
  await f.db.saveState({
    ...binding,
    stateHash,
    verifierEnvelope: envelope,
  });
  assert.match(f.calls[0].statement, /begin_helloasso_state/);
  assert.deepEqual(f.calls[0].parameters, [
    binding.actorId,
    binding.clubId,
    binding.environment,
    binding.redirectUri,
    stateHash,
    JSON.stringify(envelope),
  ]);
  assert.equal(f.calls[0].statement.includes(stateHash), false);
});

test("consumption validates encrypted envelope shape", async () => {
  const f = fixture(envelope);
  const pending = { ...binding, stateHash };
  assert.deepEqual(await f.db.consumeState(pending), envelope);
  assert.equal(await fixture(null).db.consumeState(pending), null);
  await assert.rejects(fixture({ version: 2 }).db.consumeState(pending));
});

test("first connection passes encrypted credentials and explicit expiry", async () => {
  const f = fixture(true);
  assert.equal(await f.db.persistFirst(candidate, refreshExpiresAt), true);
  assert.match(f.calls[0].statement, /finalize_helloasso_connection/);
  assert.deepEqual(f.calls[0].parameters.slice(-5), [
    envelope.keyVersion,
    envelope.nonce,
    envelope.ciphertext,
    candidate.accessExpiresAt,
    refreshExpiresAt,
  ]);
  assert.equal(await f.db.persistFirst(candidate, "invalid"), false);
  assert.equal(f.calls.length, 1);
});

test("reconnection binds existing reference and expected revision", async () => {
  const f = fixture(true);
  assert.equal(
    await f.db.persistReconnect(candidate, refreshExpiresAt, 3),
    true,
  );
  assert.match(f.calls[0].statement, /reconnect_helloasso_connection/);
  assert.equal(f.calls[0].parameters[6], candidate.credentialRef);
  assert.equal(f.calls[0].parameters[7], 3);
  assert.equal(
    await f.db.persistReconnect(candidate, refreshExpiresAt, 0),
    false,
  );
  assert.equal(
    await f.db.persistReconnect(
      { ...candidate, chargesEnabled: true },
      refreshExpiresAt,
      3,
    ),
    false,
  );
  assert.equal(f.calls.length, 1);
  assert.equal(
    await fixture(false).db.persistReconnect(candidate, refreshExpiresAt, 3),
    false,
  );
});

test("database errors are sanitized", async () => {
  const db = createHelloAssoPrivateDatabase(async () => {
    throw new Error("fixture-private");
  });
  await assert.rejects(db.status(binding), {
    message: "Private connection operation failed",
  });
});
