import assert from "node:assert/strict";
import { test } from "node:test";
import {
  sealHelloAssoVerifier,
  openHelloAssoVerifier,
} from "../.test-dist/supabase/functions/_shared/helloassoVerifierEnvelope.js";

test("PKCE verifier is bound to actor, club, environment, callback and state", async () => {
  const key = crypto.getRandomValues(new Uint8Array(32));
  const verifier = "a".repeat(43);
  const context = {
    actorId: "ci-actor",
    clubId: "ci-club",
    environment: "sandbox",
    redirectUri: "https://example.test/callback",
    stateHash: "b".repeat(64),
    keyVersion: "ci-v1",
  };
  const envelope = await sealHelloAssoVerifier(verifier, context, key);
  assert.equal(await openHelloAssoVerifier(envelope, context, key), verifier);
  for (const patch of [
    { actorId: "other-actor" },
    { clubId: "other-club" },
    { environment: "production" },
    { redirectUri: "https://example.test/other" },
    { stateHash: "c".repeat(64) },
    { keyVersion: "ci-v2" },
  ]) {
    await assert.rejects(
      openHelloAssoVerifier(envelope, { ...context, ...patch }, key),
      /Authorization proof unavailable/,
    );
  }
  await assert.rejects(
    openHelloAssoVerifier(envelope, context, new Uint8Array(32)),
    /Authorization proof unavailable/,
  );
  await assert.rejects(sealHelloAssoVerifier("short", context, key));
});
