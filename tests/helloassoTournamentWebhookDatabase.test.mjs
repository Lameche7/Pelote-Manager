import assert from "node:assert/strict";
import { test } from "node:test";
import { createHelloAssoTournamentWebhookDatabase } from "../.test-dist/supabase/functions/_shared/helloassoTournamentWebhookDatabase.js";

const attemptId = "00000000-0000-0000-0000-000000000001";
const claimId = "00000000-0000-0000-0000-000000000002";
const row = { attempt_id: attemptId, claim_id: claimId, generation: 3 };
const claim = { attemptId, claimId, generation: 3 };

test("queue adapter binds environment, claim and generation to private SQL", async () => {
  const calls = [];
  const db = createHelloAssoTournamentWebhookDatabase(async (sql, args) => {
    calls.push(args);
    if (sql.includes("claim_helloasso_tournament_verification")) {
      return [{ value: [row] }];
    }
    return [{ value: true }];
  });
  assert.equal(await db.enqueue(attemptId, "sandbox", "Order"), true);
  assert.deepEqual(await db.claim("sandbox", 2), [claim]);
  assert.equal(await db.finish(claim, false), true);
  assert.deepEqual(calls, [
    [attemptId, "sandbox", "Order"],
    ["sandbox", 2],
    [attemptId, 3, claimId, "false"],
  ]);
});

test("invalid inputs do not query the database", async () => {
  const db = createHelloAssoTournamentWebhookDatabase(async () => {
    assert.fail("Unexpected SQL call");
  });
  assert.equal(await db.enqueue("bad", "sandbox", "Order"), false);
  await assert.rejects(db.claim("sandbox", 11));
  await assert.rejects(db.claim("unknown", 1));
  assert.equal(await db.finish({ ...claim, generation: 0 }, true), false);
});

test("malformed and duplicate claims are rejected", async () => {
  for (const value of [
    null,
    [row, row],
    [{ ...row, generation: "3" }],
    [{ ...row, claim_id: "bad" }],
    [{ ...row, generation: 0 }],
  ]) {
    const db = createHelloAssoTournamentWebhookDatabase(async () => [
      { value },
    ]);
    await assert.rejects(db.claim("sandbox", 2));
  }
});

test("an acknowledgment rejected by SQL stays rejected", async () => {
  const db = createHelloAssoTournamentWebhookDatabase(async () => [
    { value: false },
  ]);
  assert.equal(await db.finish(claim, true), false);
});
