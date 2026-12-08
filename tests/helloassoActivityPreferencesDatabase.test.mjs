import assert from "node:assert/strict";
import { test } from "node:test";
import { createHelloAssoActivityPreferencesDatabase } from "../.test-dist/supabase/functions/_shared/helloassoActivityPreferencesDatabase.js";

const actor = "00000000-0000-0000-0000-000000000001";
const club = "00000000-0000-0000-0000-000000000002";

test("reads only the requested club and environment", async () => {
  const db = createHelloAssoActivityPreferencesDatabase(async (sql, args) => {
    assert.match(sql, /get_activity_payment_preferences/);
    assert.deepEqual(args, [actor, club, "sandbox"]);
    return [{ value: { tournament: "helloasso" } }];
  });
  assert.deepEqual(await db.read(actor, club, "sandbox"), {
    tournament: "helloasso",
  });
});

test("writes only the fixed sandbox tournament preference", async () => {
  const db = createHelloAssoActivityPreferencesDatabase(async (sql, args) => {
    assert.match(sql, /set_sandbox_activity_payment_preference/);
    assert.deepEqual(args, [actor, club, "tournament", "helloasso"]);
    return [{ value: true }];
  });
  assert.equal(await db.setSandboxTournamentHelloAsso(actor, club), true);
});

test("denied reads and writes stay denied", async () => {
  const db = createHelloAssoActivityPreferencesDatabase(async (sql) => [
    { value: sql.includes("get_activity") ? null : false },
  ]);
  assert.equal(await db.read(actor, club, "production"), null);
  assert.equal(await db.setSandboxTournamentHelloAsso(actor, club), false);
});

test("malformed results and scope fail closed", async () => {
  for (const value of [
    [],
    { tournament: "unknown" },
    { credentialRef: "secret" },
    { constructor: "stripe" },
  ]) {
    const db = createHelloAssoActivityPreferencesDatabase(async () => [
      { value },
    ]);
    await assert.rejects(db.read(actor, club, "sandbox"));
    await assert.rejects(db.setSandboxTournamentHelloAsso(actor, club));
  }
  const db = createHelloAssoActivityPreferencesDatabase(async () => {
    assert.fail("Invalid scope must not query the database");
  });
  await assert.rejects(db.read(actor, club, "invalid"));
  await assert.rejects(db.setSandboxTournamentHelloAsso("invalid", club));
});
