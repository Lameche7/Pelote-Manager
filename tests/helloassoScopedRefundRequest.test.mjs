import assert from "node:assert/strict";
import { test } from "node:test";
import { createHelloAssoScopedRefundDatabase } from "../.test-dist/supabase/functions/_shared/helloassoScopedRefundDatabase.js";
import { handleHelloAssoTournamentRefundRequest as handle } from "../.test-dist/supabase/functions/_shared/helloassoTournamentRefundRequest.js";

const ids = Array.from(
  { length: 6 },
  (_, i) => `00000000-0000-0000-0000-00000000000${i + 1}`,
);
const [actor, clubId, tournamentId, teamId, attemptId, refundId] = ids;
const body = { clubId, tournamentId, teamId, attemptId };

function request(value = body, authorization = "Bearer fixture") {
  return new Request("https://example.test/refund", {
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
    prepare: async () => assert.fail("Unexpected preparation"),
    ...patch,
  };
}

test("authenticated request passes exact scope to SQL and returns preparation only", async () => {
  const db = createHelloAssoScopedRefundDatabase(async (sql, args) => {
    assert.match(sql, /prepare_scoped_helloasso_tournament_refund/);
    assert.deepEqual(args, [...ids.slice(0, 5), "sandbox"]);
    return [
      {
        value: {
          action: "prepared",
          refund_id: refundId,
          credential_ref: "private",
        },
      },
    ];
  });
  const result = await handle(request(), deps(db));
  assert.equal(result.status, 200);
  assert.equal(result.headers.get("cache-control"), "no-store");
  assert.deepEqual(await result.json(), { status: "prepared", refundId });
});

test("disabled service, production and invalid sessions never prepare refunds", async () => {
  assert.equal((await handle(request(), deps({ enabled: false }))).status, 503);
  assert.equal(
    (await handle(request(), deps({ environment: "production" }))).status,
    503,
  );
  assert.equal((await handle(request(body, ""), deps())).status, 401);
  assert.equal(
    (await handle(request(), deps({ authenticate: async () => null }))).status,
    401,
  );
});

test("client cannot supply amount, actor, environment or invalid attempt", async () => {
  for (const extra of [
    { amountCents: 1 },
    { actorId: actor },
    { environment: "production" },
    { attemptId: "invalid" },
  ]) {
    assert.equal(
      (await handle(request({ ...body, ...extra }), deps())).status,
      400,
    );
  }
});

test("denied and repeated requests preserve authoritative database result", async () => {
  for (const [value, status] of [
    [null, 403],
    [{ action: "reconcile", refund_id: refundId }, 200],
    [{ action: "succeeded", refund_id: refundId }, 503],
  ]) {
    const result = await handle(
      request(),
      deps({ prepare: async () => value }),
    );
    assert.equal(result.status, status);
    if (status === 200) {
      assert.deepEqual(await result.json(), { status: "reconcile", refundId });
    }
  }
});

test("adapter rejects invalid scope and ambiguous database response", async () => {
  const db = createHelloAssoScopedRefundDatabase(async () => []);
  await assert.rejects(db.prepare(...ids.slice(0, 5)));
  await assert.rejects(
    db.prepare("invalid", clubId, tournamentId, teamId, attemptId),
  );
});
