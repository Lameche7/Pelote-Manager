import assert from "node:assert/strict";
import { test } from "node:test";
import { createHelloAssoProviderDependencies } from "../.test-dist/supabase/functions/_shared/helloassoProviderDependencies.js";
import { openCredential } from "../.test-dist/supabase/functions/_shared/helloassoCredentialEnvelope.js";

const binding = {
  actorId: "ci-actor",
  clubId: "ci-club",
  environment: "production",
  redirectUri: "https://example.test/callback",
};

function fixture() {
  const calls = [];
  const key = crypto.getRandomValues(new Uint8Array(32));
  const provider = createHelloAssoProviderDependencies({
    clientId: "fixture-client",
    clientSecret: "fixture-secret",
    redirectUri: binding.redirectUri,
    keyVersion: "ci-v1",
    key,
    request: async (url, options) => {
      calls.push({ url, options });
      if (url === "https://api.helloasso.com/oauth2/token") {
        return Response.json({
          access_token: "fixture-access",
          refresh_token: "fixture-refresh",
          organization_slug: "ci-association",
          token_type: "Bearer",
          expires_in: 1800,
        });
      }
      if (url === "https://api.helloasso.com/v5/organizations/ci-association") {
        return Response.json({
          organizationSlug: "ci-association",
          isCashInCompliant: true,
        });
      }
      throw new Error("Unexpected provider URL");
    },
  });
  return { provider, calls, key };
}

test("actual PKCE proof, encrypted verifier and mocked OAuth exchange compose", async () => {
  const { provider, calls, key } = fixture();
  const proof = await provider.proof();
  assert.equal(await provider.hashState(proof.state), proof.stateHash);
  const authorizationUrl = new URL(
    provider.authorizationUrl(binding, proof.state, proof.challenge),
  );
  assert.equal(authorizationUrl.origin, "https://auth.helloasso.com");
  assert.equal(authorizationUrl.searchParams.get("state"), proof.state);
  assert.equal(
    authorizationUrl.searchParams.get("code_challenge"),
    proof.challenge,
  );
  const pending = { ...binding, stateHash: proof.stateHash };
  const encrypted = await provider.sealVerifier(pending, proof.verifier);
  assert.equal(JSON.stringify(encrypted).includes(proof.verifier), false);
  const verifier = await provider.openVerifier(pending, encrypted);
  const tokens = await provider.exchange(binding, "fixture-code", verifier);
  assert.equal(calls[0].options.body.get("code_verifier"), proof.verifier);
  assert.equal(await provider.compliance(binding, tokens), "eligible");
  const credentialRef = provider.newCredentialRef();
  const envelope = await provider.sealTokens(binding, credentialRef, tokens);
  assert.equal(JSON.stringify(envelope).includes("fixture-access"), false);
  const clear = await openCredential(
    envelope,
    {
      clubId: binding.clubId,
      environment: binding.environment,
      organizationSlug: tokens.organizationSlug,
      credentialRef,
      keyVersion: "ci-v1",
    },
    key,
  );
  assert.deepEqual(JSON.parse(clear), {
    accessToken: "fixture-access",
    refreshToken: "fixture-refresh",
  });
  assert.equal(calls.length, 2);
});

test("unconfirmed sandbox and altered callback are rejected before transport", async () => {
  const { provider, calls } = fixture();
  const proof = await provider.proof();
  for (const patch of [
    { environment: "sandbox" },
    { redirectUri: "https://example.test/other" },
  ]) {
    const changed = { ...binding, ...patch };
    assert.throws(() =>
      provider.authorizationUrl(changed, proof.state, proof.challenge),
    );
    await assert.rejects(
      provider.exchange(changed, "fixture-code", proof.verifier),
    );
  }
  assert.equal(calls.length, 0);
});
