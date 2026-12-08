import assert from "node:assert/strict";
import { test } from "node:test";
import {
  createHelloAssoReturnDatabase,
  handleHelloAssoTournamentReturnRequest as handle,
} from "../.test-dist/supabase/functions/_shared/helloassoTournamentReturnRequest.js";

const ids = Array.from(
  { length: 4 },
  (_, i) => `00000000-0000-0000-0000-00000000000${i + 1}`,
);
const [actor, attemptId, teamId, tournamentId] = ids;

function request(body = { attemptId }, authorization = "Bearer fixture") {
  return new Request("https://example.test/return", {
    method: "POST",
    headers: { authorization },
    body: JSON.stringify(body),
  });
}

function deps(patch = {}) {
  return {
    enabled: true,
    environment: "sandbox",
    authenticate: async () => actor,
    lookup: async () => assert.fail("Unexpected lookup"),
    ...patch,
  };
}

test("return handler exposes only authorized persisted status", async () => {
  const db = createHelloAssoReturnDatabase(async (sql, args) => {
    assert.match(sql, /get_sandbox_tournament_payment_return/);
    assert.deepEqual(args, [actor, attemptId]);
    return [
      {
        value: {
          team_id: teamId,
          tournament_id: tournamentId,
          status: "confirmed",
          credential_ref: "private",
        },
      },
    ];
  });
  const result = await handle(request(), deps(db));
  assert.equal(result.status, 200);
  assert.equal(result.headers.get("cache-control"), "no-store");
  assert.deepEqual(await result.json(), {
    environment: "sandbox",
    teamId,
    tournamentId,
    status: "confirmed",
  });
});

test("return cannot forge a confirmation, amount, actor or environment", async () => {
  for (const extra of [
    { status: "confirmed" },
    { amountCents: 3000 },
    { actorId: actor },
    { environment: "production" },
  ]) {
    assert.equal(
      (await handle(request({ attemptId, ...extra }), deps())).status,
      400,
    );
  }
});

test("disabled and unauthenticated return lookups fail closed", async () => {
  assert.equal((await handle(request(), deps({ enabled: false }))).status, 503);
  assert.equal(
    (await handle(request(), deps({ environment: "production" }))).status,
    503,
  );
  assert.equal((await handle(request({ attemptId }, ""), deps())).status, 401);
});

test("unknown status and denied lookup never confirm payment", async () => {
  for (const [value, status] of [
    [null, 403],
    [{ team_id: teamId, tournament_id: tournamentId, status: "fake" }, 503],
  ]) {
    const result = await handle(
      request(),
      deps({ lookup: async () => value }),
    );
    assert.equal(result.status, status);
    assert.deepEqual(await result.json(), { status: "unavailable" });
  }
});
