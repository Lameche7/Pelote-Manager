import assert from "node:assert/strict";
import { test } from "node:test";
import { createHelloAssoSchedulerAuthenticator as create } from "../.test-dist/supabase/functions/_shared/helloassoSchedulerAuthentication.js";

const fixture = "ab".repeat(32);
const request = (authorization) =>
  new Request("https://example.test/maintenance", {
    method: "POST",
    headers: { authorization },
  });

test("only the dedicated scheduler credential is accepted", async () => {
  const authenticate = create(fixture);
  assert.equal(await authenticate(request("Bearer " + fixture)), true);
  for (const token of [
    "",
    "Bearer " + "ba".repeat(32),
    "Bearer user.jwt.fixture",
    "Basic " + fixture,
    "Bearer " + fixture + "extra",
  ]) {
    assert.equal(await authenticate(request(token)), false);
  }
});

test("missing and invalid configuration fails closed", async () => {
  for (const secret of [null, "", "short", "z".repeat(64)]) {
    const authenticate = create(secret);
    assert.equal(await authenticate(request("Bearer " + fixture)), false);
  }
});
