// Real HTTP/PostgREST contract test on the completed synthetic CI scenario.
// This script never accepts a remote URL or production credentials.
import assert from "node:assert/strict";
import { createHmac } from "node:crypto";

assert.equal(process.env.VOLUNTEER_SCENARIO_TEST, "1");
const secret = process.env.VOLUNTEER_REST_JWT;
assert.ok(secret && secret.length >= 32);
const base = "http://127.0.0.1:3017";
const club = "00000000-0000-0000-0000-000000000001";
const admin = "20000000-0000-0000-0000-000000000001";
const foreignAdmin = "20000000-0000-0000-0000-000000000002";
const person = (i) => `a1000000-0000-0000-0000-${String(i).padStart(12, "0")}`;
const encode = (x) => Buffer.from(JSON.stringify(x)).toString("base64url");
function token(sub) {
  const part = `${encode({ alg: "HS256", typ: "JWT" })}.${encode({
    sub,
    role: "authenticated",
    aud: "authenticated",
    exp: Math.floor(Date.now() / 1000) + 600,
  })}`;
  return `${part}.${createHmac("sha256", secret).update(part).digest("base64url")}`;
}
let requests = 0;
async function request(path, actor, options = {}) {
  const { body, headers = {}, invalidToken = false } = options;
  const authorization = actor
    ? {
        Authorization: `Bearer ${invalidToken ? token(actor) + "broken" : token(actor)}`,
      }
    : {};
  const response = await fetch(base + path, {
    method: body === undefined ? "GET" : "POST",
    headers: {
      ...authorization,
      ...headers,
      ...(body === undefined ? {} : { "Content-Type": "application/json" }),
    },
    body: body === undefined ? undefined : JSON.stringify(body),
    signal: AbortSignal.timeout(12_000),
  });
  requests++;
  const raw = await response.text();
  let data;
  try {
    data = raw ? JSON.parse(raw) : null;
  } catch {
    data = raw;
  }
  return { status: response.status, ok: response.ok, data };
}

async function rpc(name, actor, body = {}, options = {}) {
  const result = await request(`/rpc/${name}`, actor, { body, ...options });
  assert.ok(
    result.ok,
    `${name}: HTTP ${result.status} ${JSON.stringify(result.data)}`,
  );
  return result.data;
}

async function denied(name, actor, body = {}, options = {}) {
  const result = await request(`/rpc/${name}`, actor, { body, ...options });
  assert.ok(
    [401, 403, 404].includes(result.status),
    `${name}: expected authorization denial, got HTTP ${result.status}`,
  );
}

const workspace = await rpc("admin_volunteer_workspace", admin, {
  target_club_id: club,
});
const event = workspace.events.find(
  (e) => e.title === "Recette mixte 324 parties",
);
assert.ok(event);
assert.equal(
  workspace.grants.filter((g) => g.active && g.event_id === event.id).length,
  75,
);
const args = { target_club_id: club, target_event_id: event.id };
await denied("admin_volunteer_workspace", null, { target_club_id: club });
await denied(
  "admin_volunteer_workspace",
  admin,
  { target_club_id: club },
  { invalidToken: true },
);
await denied("admin_volunteer_workspace", person(1), { target_club_id: club });
await denied("admin_published_volunteer_team_status", foreignAdmin, args);
await denied("admin_volunteer_referee_batches", foreignAdmin, args);
await denied("admin_volunteer_print_snapshot", person(1), args);

// Accounts not explicitly designated cannot see a volunteer space or any
// mission/campaign. Private schemas and direct route tables are not exposed.
for (const name of [
  "my_volunteer_access",
  "my_volunteer_availability",
  "my_volunteer_missions",
]) {
  assert.deepEqual(await rpc(name, person(76)), []);
}
const directRoute = await request(
  "/volunteer_notification_routes?select=*",
  person(1),
);
assert.ok([401, 403, 404].includes(directRoute.status));
const privateSchema = await request("/access_grants?select=*", person(1), {
  headers: { "Accept-Profile": "volunteer_private" },
});
assert.equal(privateSchema.status, 406);
assert.deepEqual(await rpc("list_my_notifications_v2", person(76)), []);
const ownAccess = await rpc("my_volunteer_access", person(1));
assert.equal(ownAccess.length, 1);
assert.deepEqual(ownAccess[0].posts, ["Arbitrage"]);
const missions = await rpc("my_volunteer_missions", person(1));
assert.equal(missions.length, 1);
assert.equal(missions[0].official_referee_count, 9);
assert.equal(missions[0].needs_review, false);
assert.equal(missions[0].post, "Arbitrage");
const notices = await rpc("list_my_notifications_v2", person(1));
assert.ok(
  notices.some((n) => n.is_active && n.action_url === "/mon-espace/missions"),
);

const draft = await rpc("admin_volunteer_team_draft", admin, args);
assert.equal(draft.draft.teams.length, 12);
assert.equal(draft.draft.teams.filter((team) => team.manual).length, 4);
const availability = await rpc("admin_volunteer_availability", admin, args);
assert.equal(availability.sessions.length, 12);
assert.equal(availability.campaign.open, false);
const published = await rpc(
  "admin_published_volunteer_team_status",
  admin,
  args,
);
assert.equal(published.sessions.length, 12);
assert.ok(
  published.sessions.every((s) => !s.needs_review && s.members.length === 6),
);
const printable = await rpc("admin_volunteer_print_snapshot", admin, args);
assert.equal(printable.shifts.length, 48);
assert.equal(printable.official_referees.length, 324);
assert.equal(printable.gaps.length, 0);

// Named POST arguments match the SPA RPCs. The account without a grant must
// immediately gain/lose access when the administrator grants/revokes it.
const grant = await rpc("admin_set_volunteer_grant", admin, {
  ...args,
  target_profile_id: person(76),
  target_email: null,
  allowed_posts: ["Bar"],
});
assert.equal(typeof grant, "string");
assert.equal((await rpc("my_volunteer_access", person(76))).length, 1);
assert.deepEqual(await rpc("my_volunteer_missions", person(76)), []);
await denied("admin_revoke_volunteer_grant", foreignAdmin, {
  target_club_id: club,
  grant_id: grant,
});
await rpc("admin_revoke_volunteer_grant", admin, {
  target_club_id: club,
  grant_id: grant,
});
assert.deepEqual(await rpc("my_volunteer_access", person(76)), []);

// Exactly the actual API request format for the batched refereeing endpoints.
// Replay is a no-op, release is explicit, and the next batch recreates only
// the formerly generated slots; the REST-level timeout is inherited by role.
const batches = await rpc("admin_volunteer_referee_batches", admin, args);
assert.equal(batches.batches.length, 18);
assert.equal(batches.linked, 324);
const first = {
  ...args,
  batch_starts: batches.batches[0],
  prior_preview: [],
};
const replay = await rpc("admin_volunteer_referee_plan", admin, {
  ...first,
  apply_plan: true,
});
assert.equal(replay.created, 0);
assert.ok(replay.rows.every((row) => row.status === "existing"));
await denied("admin_release_volunteer_referees", foreignAdmin, args);
assert.equal(await rpc("admin_release_volunteer_referees", admin, args), 324);

// Reopen a named 72-hour campaign, submit a changed answer from the volunteer,
// restore it, close the campaign and publish the exact 12-team calendar again.
// This exercises the JSON contracts that the direct SQL test cannot check.
await rpc("admin_set_volunteer_availability_campaign", admin, {
  ...args,
  hours: 72,
});
const personalAvailability = await rpc("my_volunteer_availability", person(1));
const myCampaign = personalAvailability.find((c) => c.event_id === event.id);
assert.equal(myCampaign.open, true);
const mySession = myCampaign.sessions.find((s) => s.available === true);
assert.ok(mySession);
const answer = {
  starts_at: mySession.starts_at,
  ends_at: mySession.ends_at,
  available: false,
};
await denied("save_my_volunteer_availability", person(76), {
  ...args,
  answers: [answer],
});
await rpc("save_my_volunteer_availability", person(1), {
  ...args,
  answers: [answer],
});
assert.ok((await rpc("my_volunteer_missions", person(1)))[0].needs_review);
await rpc("save_my_volunteer_availability", person(1), {
  ...args,
  answers: [{ ...answer, available: true }],
});
await rpc("admin_close_volunteer_availability_campaign", admin, args);
const revision = await rpc("admin_save_volunteer_team_draft", admin, {
  ...args,
  expected_revision: draft.revision,
  draft: draft.draft,
});
assert.equal(typeof revision, "string");
assert.notEqual(revision, draft.revision);
const rotation = published.sessions.map((session) => {
  const team = draft.draft.teams.find((t) => t.name === session.team_name);
  assert.ok(team);
  return {
    starts_at: session.starts_at,
    ends_at: session.ends_at,
    team_id: team.id,
  };
});
assert.equal(
  await rpc("admin_publish_volunteer_team_plan", admin, {
    ...args,
    expected_revision: revision,
    rotation,
    replace_exchanges: false,
  }),
  12,
);
const republished = await rpc(
  "admin_published_volunteer_team_status",
  admin,
  args,
);
assert.equal(republished.sessions.length, 12);
assert.ok(
  republished.sessions.every((s) => !s.needs_review && s.members.length === 6),
);

const preview = await rpc("admin_volunteer_referee_plan", admin, {
  ...first,
  apply_plan: false,
});
assert.equal(preview.rows.length, 18);
assert.ok(preview.rows.every((row) => row.status === "proposed"));
const applied = await rpc("admin_volunteer_referee_plan", admin, {
  ...first,
  apply_plan: true,
});
assert.equal(applied.created, 18);
assert.equal(applied.linked, 18);
assert.equal(
  (
    await rpc("admin_volunteer_referee_plan", admin, {
      ...first,
      apply_plan: true,
    })
  ).created,
  0,
);
console.log(
  `Recette HTTP : ${requests} requêtes ; droits, données privées et mutations validés.`,
);
