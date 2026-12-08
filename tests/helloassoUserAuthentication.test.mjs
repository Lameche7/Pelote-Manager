import assert from "node:assert/strict";
import { test } from "node:test";
import { createHelloAssoUserAuthenticator } from "../.test-dist/supabase/functions/_shared/helloassoUserAuthentication.js";

const id = "00000000-0000-0000-0000-000000000001";
const request = (authorization) =>
  new Request("https://example.test", { headers: { authorization } });

test("only the verified non-anonymous user supplies the actor identity", async () => {
  const authenticate = createHelloAssoUserAuthenticator(async (token) => {
    assert.equal(token, "fixture-token");
    return { data: { user: { id, is_anonymous: false } }, error: null };
  });
  assert.equal(await authenticate(request("Bearer fixture-token")), id);
});

test("malformed authorization does not reach the auth service", async () => {
  const authenticate = createHelloAssoUserAuthenticator(async () =>
    assert.fail("Unexpected token verification"),
  );
  for (const header of ["", "Basic fixture", "Bearer a b", "Bearer "]) {
    assert.equal(await authenticate(request(header)), null);
  }
});

test("anonymous users, invalid identities and auth errors fail closed", async () => {
  for (const user of [
    null,
    { id, is_anonymous: true },
    { id },
    { id: "invalid", is_anonymous: false },
  ]) {
    const authenticate = createHelloAssoUserAuthenticator(async () => ({
      data: { user },
      error: null,
    }));
    assert.equal(await authenticate(request("Bearer fixture")), null);
  }
  const authenticate = createHelloAssoUserAuthenticator(async () => {
    throw new Error("private fixture");
  });
  assert.equal(await authenticate(request("Bearer fixture")), null);
});
