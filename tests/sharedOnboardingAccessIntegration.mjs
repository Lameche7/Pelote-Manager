// Real PostgreSQL RPCs in two disposable CI databases. No network service,
// secret keys, production connections or external payments.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import {
  classifySharedAccess,
  coordinateSharedAccessTransition,
  deriveSharedAccessCommand,
  matchesSharedAccessCommand,
  parseAccessState,
} from "../supabase/functions/platform-shared-onboarding/accessTransition.ts";

assert.equal(process.env.SHARED_ONBOARDING_INTEGRATION_TEST, "1");
const platform = "onboarding_platform";
const business = "onboarding_business";
const clubId = "00000000-0000-0000-0000-000000000031";
const actorId = "00000000-0000-0000-0000-000000000001";
const q = (s) => "'" + s.replaceAll("'", "''") + "'";
const sql = (db, input) => {
  assert.ok([platform, business].includes(db));
  return execFileSync(
    "psql",
    [
      "-X",
      "-qAt",
      "-h",
      "127.0.0.1",
      "-p",
      "5432",
      "-U",
      "postgres",
      "-d",
      db,
      "-v",
      "ON_ERROR_STOP=1",
    ],
    { input, encoding: "utf8", timeout: 30_000 },
  ).trim();
};
assert.equal(sql(platform, "select current_database()"), platform);
assert.equal(sql(business, "select current_database()"), business);
const bid = sql(
  business,
  "select club_id from pilotoki_private.shared_club_onboardings where platform_club_id=" +
    q(clubId),
);
assert.match(bid, /^[0-9a-f-]{36}$/);
const mapping = {
  target_platform_club_id: clubId,
  target_business_club_id: bid,
};
// The isolated platform fixture used a deliberately fake business id.
// Replace that synthetic id with the real disposable business mapping.
sql(
  platform,
  "update public.platform_shared_onboardings set business_club_id=" +
    q(bid) +
    " where platform_club_id=" +
    q(clubId),
);
const names = new Set([
  "platform_prepare_shared_access_transition",
  "platform_confirm_shared_access_transition",
  "business_get_shared_access_state",
  "business_set_shared_access_state",
]);
const rpc = (db, name, args) => {
  assert.ok(names.has(name));
  const values = Object.entries(args).map(([k, v]) => {
    assert.match(k, /^[a-z_]+$/);
    assert.ok(
      typeof v === "boolean" ||
        (typeof v === "number" && Number.isSafeInteger(v)) ||
        (typeof v === "string" && /^[0-9a-f-]{36}$/.test(v)),
    );
    return k + "=>" + (typeof v === "string" ? q(v) + "::uuid" : String(v));
  });
  return JSON.parse(
    sql(
      db,
      "begin; set local request.jwt.claim.role='service_role'; set local role service_role; select public." +
        name +
        "(" +
        values.join(",") +
        "); commit;",
    ),
  );
};
const mirror = () =>
  JSON.parse(
    sql(
      platform,
      "select to_jsonb(o) from public.platform_shared_onboardings o where platform_club_id=" +
        q(clubId),
    ),
  );
const current = () =>
  parseAccessState(rpc(business, "business_get_shared_access_state", mapping));
const originalModules = sql(
  business,
  "select modules from pilotoki_private.club_module_profiles where club_id=" +
    q(bid),
);
const original = mirror();
assert.deepEqual(current(), { paused: false, revision: 0 });
assert.equal(classifySharedAccess(original, current()).state, "confirmed");
assert.deepEqual(deriveSharedAccessCommand(original, current(), true, 0), {
  expectedRevision: 0,
  targetPaused: true,
});
assert.equal(deriveSharedAccessCommand(original, current(), true, 1), null);
assert.equal(
  deriveSharedAccessCommand(original, { paused: true, revision: 99 }, true, 0),
  null,
);
const command = deriveSharedAccessCommand(original, current(), true, 0);
assert.equal(matchesSharedAccessCommand({ ...command, confirm: true }, command), true);
assert.equal(matchesSharedAccessCommand({ ...command, confirm: false }, command), false);
assert.equal(matchesSharedAccessCommand({ ...command, targetPaused: false, confirm: true }, command), false);

async function transition(expectedRevision, targetPaused, failAfter) {
  let failed = false;
  const invoke = (db) => async (name, args) => {
    const result = rpc(db, name, args);
    if (!failed && failAfter === name) {
      failed = true;
      throw new Error("Simulated lost response");
    }
    return result;
  };
  return coordinateSharedAccessTransition({
    central: invoke(platform),
    business: invoke(business),
    clubId,
    actorId,
    expectedRevision,
    targetPaused,
  });
}
const steps = [
  "platform_prepare_shared_access_transition",
  "business_get_shared_access_state",
  "business_set_shared_access_state",
  "platform_confirm_shared_access_transition",
];
for (const [revision, step] of steps.entries()) {
  const paused = revision % 2 === 0;
  await assert.rejects(transition(revision, paused, step), /lost response/);
  const observed = current();
  const status = classifySharedAccess(mirror(), observed).state;
  assert.equal(
    status,
    step === "platform_confirm_shared_access_transition"
      ? "confirmed"
      : "pending",
  );
  if (status === "pending") {
    assert.deepEqual(deriveSharedAccessCommand(mirror(), observed, true, 0), {
      expectedRevision: revision,
      targetPaused: paused,
    });
    await assert.rejects(transition(revision, !paused));
  }
  assert.deepEqual(await transition(revision, paused), {
    paused,
    revision: revision + 1,
  });
  assert.equal(classifySharedAccess(mirror(), current()).state, "confirmed");
  console.log("Recovered after committed RPC:", step);
}
await assert.rejects(transition(0, true));
assert.deepEqual(current(), { paused: false, revision: 4 });
assert.deepEqual(mirror().modules, original.modules);
assert.equal(
  sql(
    business,
    "select modules from pilotoki_private.club_module_profiles where club_id=" +
      q(bid),
  ),
  originalModules,
);
assert.equal(
  sql(
    platform,
    "select status from public.platform_clubs where id=" + q(clubId),
  ),
  "trial",
);
assert.equal(
  sql(
    platform,
    "select count(*) from public.platform_audit_log where target_club_id=" +
      q(clubId) +
      " and action='club.shared_access_confirmed'",
  ),
  "4",
);
assert.equal(
  classifySharedAccess(mirror(), { paused: true, revision: 5 }).state,
  "mismatch",
);
console.log(
  "PASS: real two-database retries, revisions, and preserved settings",
);
