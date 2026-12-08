import assert from "node:assert/strict";
import { test } from "node:test";
import { createHelloAssoScopedRefundDatabase } from "../.test-dist/supabase/functions/_shared/helloassoScopedRefundDatabase.js";
import { handleHelloAssoRefundEligibilityRequest as handle } from "../.test-dist/supabase/functions/_shared/helloassoRefundEligibilityRequest.js";

const ids = Array.from(
  { length: 5 },
  (_, i) => `00000000-0000-0000-0000-00000000000${i + 1}`,
);
const [actor, clubId, tournamentId, teamId, attemptId] = ids;
const body = { clubId, tournamentId, teamId };
const source = {
  attempt_id: attemptId,
  amount_cents: 3000,
  environment: "sandbox",
};

function request(value = body, authorization = "Bearer fixture") {
  return new Request("https://example.test/eligibility", {
    method: "POST",
    headers: { authorization },
    body: JSON.stringify(value),
  });
}

function deps(patch = {}) {
  return {
    enabled: true,
    environment: "sandbox",
    authenticate: async () => actor,
    list: async () => assert.fail("Unexpected lookup"),
    ...patch,
  };
}

test("lookup scopes SQL and exposes only safe sandbox source fields", async () => {
  const db = createHelloAssoScopedRefundDatabase(async (sql, args) => {
    assert.match(sql, /list_sandbox_helloasso_refund_sources/);
    assert.deepEqual(args, ids.slice(0, 4));
    return [{ value: [{ ...source, credential_ref: "private" }] }];
  });
  const result = await handle(request(), deps(db));
  assert.equal(result.status, 200);
  assert.deepEqual(await result.json(), {
    sources: [{ attemptId, amountCents: 3000, environment: "sandbox" }],
  });
});

test("production, disabled and unauthenticated lookup fail before SQL", async () => {
  assert.equal(
    (await handle(request(), deps({ environment: "production" }))).status,
    503,
  );
  assert.equal((await handle(request(), deps({ enabled: false }))).status, 503);
  assert.equal((await handle(request(body, ""), deps())).status, 401);
  assert.equal(
    (await handle(request({ ...body, actorId: actor }), deps())).status,
    400,
  );
});

test("denied, empty and ambiguous results stay distinct", async () => {
  for (const [value, status] of [
    [null, 403],
    [[], 200],
    [[source, source], 503],
    [[{ ...source, environment: "production" }], 503],
    [[{ ...source, amount_cents: -1 }], 503],
  ]) {
    const result = await handle(
      request(),
      deps({ list: async () => value }),
    );
    assert.equal(result.status, status);
    if (status === 200) assert.deepEqual(await result.json(), { sources: [] });
  }
});
