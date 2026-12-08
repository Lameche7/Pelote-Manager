import assert from "node:assert/strict";
import { test } from "node:test";
import {
  openCredential,
  sealCredential,
} from "../.test-dist/supabase/functions/_shared/helloassoCredentialEnvelope.js";

const key = crypto.getRandomValues(new Uint8Array(32));
const context = {
  clubId: "ci-club-a",
  environment: "sandbox",
  organizationSlug: "ci-association-a",
  credentialRef: "ci-reference-a",
  keyVersion: "ci-v1",
};
const payload = JSON.stringify({ token: "fixture-only", expiresIn: 1800 });

test("round trip with a fresh nonce and authenticated ciphertext", async () => {
  const first = await sealCredential(payload, context, key);
  const second = await sealCredential(payload, context, key);
  assert.notEqual(first.nonce, second.nonce);
  assert.notEqual(first.ciphertext, second.ciphertext);
  assert.equal(first.ciphertext.includes("fixture-only"), false);
  assert.equal(await openCredential(first, context, key), payload);
  assert.equal(await openCredential(second, context, key), payload);
});

test("rejects every changed context binding", async () => {
  const envelope = await sealCredential(payload, context, key);
  for (const patch of [
    { clubId: "ci-club-b" },
    { environment: "production" },
    { organizationSlug: "ci-association-b" },
    { credentialRef: "ci-reference-b" },
    { keyVersion: "ci-v2" },
  ]) {
    await assert.rejects(
      openCredential(envelope, { ...context, ...patch }, key),
      /Credential decryption failed/,
    );
  }
});

test("rejects altered ciphertext, wrong keys and malformed envelopes", async () => {
  const envelope = await sealCredential(payload, context, key);
  const bytes = Uint8Array.from(atob(envelope.ciphertext), (c) =>
    c.charCodeAt(0),
  );
  bytes[0] ^= 1;
  for (const patch of [
    { ciphertext: btoa(String.fromCharCode(...bytes)) },
    { nonce: "invalid" },
    { version: 2 },
  ]) {
    await assert.rejects(
      openCredential({ ...envelope, ...patch }, context, key),
      /Credential decryption failed/,
    );
  }
  await assert.rejects(
    openCredential(
      envelope,
      context,
      crypto.getRandomValues(new Uint8Array(32)),
    ),
    /Credential decryption failed/,
  );
});

test("requires a 256-bit key and a bounded nonempty payload", async () => {
  await assert.rejects(
    sealCredential(payload, context, new Uint8Array(16)),
    /Invalid encryption key length/,
  );
  await assert.rejects(
    sealCredential("", context, key),
    /Invalid credential payload/,
  );
  await assert.rejects(
    sealCredential("x".repeat(16385), context, key),
    /Invalid credential payload/,
  );
});
