import assert from "node:assert/strict";
import { test } from "node:test";
import { createHash } from "node:crypto";
import {
  createPartnerAuthorizationProof,
  exchangePartnerAuthorizationCode,
  parsePartnerTokenResponse,
  productionAuthorizationUrl,
} from "../.test-dist/supabase/functions/_shared/helloassoPartnerOAuth.js";

const tokenResponse = {
  access_token: "ci-access",
  refresh_token: "ci-refresh",
  organization_slug: "ci-association",
  token_type: "bearer",
  expires_in: 1800,
};

test("PKCE generates independent random values and the correct hashes", async () => {
  const first = await createPartnerAuthorizationProof();
  const second = await createPartnerAuthorizationProof();
  assert.match(first.state, /^[A-Za-z0-9_-]{43}$/);
  assert.match(first.verifier, /^[A-Za-z0-9_-]{43}$/);
  assert.notEqual(first.state, second.state);
  assert.notEqual(first.verifier, second.verifier);
  assert.notEqual(first.state, first.verifier);
  assert.equal(
    first.challenge,
    createHash("sha256").update(first.verifier).digest("base64url"),
  );
  assert.equal(
    first.stateHash,
    createHash("sha256").update(first.state).digest("hex"),
  );
});

test("authorization URL uses the documented host and public parameters", async () => {
  const proof = await createPartnerAuthorizationProof();
  const input = {
    clientId: "ci-client",
    redirectUri: "https://example.test/helloasso/callback",
    state: proof.state,
    challenge: proof.challenge,
  };
  const url = new URL(productionAuthorizationUrl(input));
  assert.equal(url.origin, "https://auth.helloasso.com");
  assert.equal(url.pathname, "/authorize");
  assert.equal(url.searchParams.get("client_id"), input.clientId);
  assert.equal(url.searchParams.get("redirect_uri"), input.redirectUri);
  assert.equal(url.searchParams.get("state"), proof.state);
  assert.equal(url.searchParams.get("code_challenge"), proof.challenge);
  assert.equal(url.searchParams.get("code_challenge_method"), "S256");
  assert.equal(url.searchParams.has("code_verifier"), false);
  assert.equal(url.searchParams.has("client_secret"), false);
  assert.throws(() =>
    productionAuthorizationUrl({
      ...input,
      redirectUri: "http://example.test",
    }),
  );
});

test("validates the association and both tokens in the response", () => {
  assert.deepEqual(parsePartnerTokenResponse(tokenResponse), {
    accessToken: "ci-access",
    refreshToken: "ci-refresh",
    organizationSlug: "ci-association",
    expiresIn: 1800,
  });
  for (const patch of [
    { organization_slug: "" },
    { refresh_token: null },
    { access_token: "" },
    { token_type: "invalid" },
    { expires_in: -1 },
    { expires_in: "1800" },
  ]) {
    assert.throws(() =>
      parsePartnerTokenResponse({ ...tokenResponse, ...patch }),
    );
  }
});

test("exchanges code only through the documented server endpoint", async () => {
  const proof = await createPartnerAuthorizationProof();
  const input = {
    clientId: "ci-client",
    clientSecret: "ci-fixture",
    redirectUri: "https://example.test/helloasso/callback",
    code: "ci-code",
    verifier: proof.verifier,
  };
  let calls = 0;
  const result = await exchangePartnerAuthorizationCode(
    input,
    async (url, init) => {
      calls++;
      assert.equal(url, "https://api.helloasso.com/oauth2/token");
      assert.equal(init.method, "POST");
      assert.equal(init.redirect, "error");
      assert.equal(init.body.get("grant_type"), "authorization_code");
      assert.equal(init.body.get("code_verifier"), proof.verifier);
      assert.equal(init.body.get("redirect_uri"), input.redirectUri);
      return Response.json(tokenResponse);
    },
  );
  assert.equal(calls, 1);
  assert.equal(result.organizationSlug, "ci-association");
  await assert.rejects(
    exchangePartnerAuthorizationCode(
      input,
      async () => new Response("private provider details", { status: 400 }),
    ),
    { message: "HelloAsso authorization exchange failed" },
  );
});
