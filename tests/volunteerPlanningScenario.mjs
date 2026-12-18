// End-to-end synthetic rehearsal. Browser-side algorithm consumes actual JSON
// RPC responses and publishes through the same authenticated server RPCs.
// The database is a disposable CI clone, never a remote Supabase project.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import {
  completeAvailableTeams,
  missingNeeds,
  previewAvailableRotation,
} from "../src/features/volunteers/teamPlanner.ts";

assert.equal(process.env.VOLUNTEER_SCENARIO_TEST, "1");
const club = "00000000-0000-0000-0000-000000000001";
const tournament = "50000000-0000-0000-0000-000000000001";
const admin = "20000000-0000-0000-0000-000000000001";
const foreignAdmin = "20000000-0000-0000-0000-000000000002";
const person = (i) => `a1000000-0000-0000-0000-${String(i).padStart(12, "0")}`;
const sql = (value) => "'" + String(value).replaceAll("'", "''") + "'";
const json = (value) => sql(JSON.stringify(value)) + "::jsonb";
const query = (statement) =>
  execFileSync(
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
      "volunteer_scenario",
      "-v",
      "ON_ERROR_STOP=1",
    ],
    {
      input: statement,
      encoding: "utf8",
      timeout: 180_000,
      maxBuffer: 8_000_000,
    },
  ).trim();
const actorQuery = (actor, statement) =>
  query(`begin; set local role authenticated; set local statement_timeout='8s'; set local request.jwt.claim.sub=${sql(actor)};
    ${statement}; commit;`);
const rpc = (actor, name, args = []) =>
  actorQuery(actor, `select public.${name}(${args.join(",")})`);
const rpcJson = (actor, name, args = []) => JSON.parse(rpc(actor, name, args));
const number = (statement) => Number(query(statement));
const idArgs = (event) => [sql(club), sql(event)];

assert.equal(query("select current_database()"), "volunteer_scenario");
assert.equal(
  number(
    "select count(*) from public.profiles where email like 'scenario-%@test.local'",
  ),
  76,
);
assert.equal(number("select count(*) from public.tournament_matches"), 324);

const posts = [
  "Arbitrage",
  "Arbitrage",
  "Arbitrage",
  "Bar",
  "Cuisine",
  "Accueil",
];
const needs = [
  { post: "Arbitrage", count: 3 },
  { post: "Bar", count: 1 },
  { post: "Cuisine", count: 1 },
  { post: "Accueil", count: 1 },
];
const postFor = (i) => (i <= 72 ? posts[(i - 1) % 6] : "Bar");
const event = rpc(admin, "admin_create_volunteer_event", [
  sql(club),
  sql(tournament),
  sql("Recette mixte 324 parties"),
  "current_date",
  "current_date+16",
]);
const args = idArgs(event);
const grantStatements = Array.from({ length: 75 }, (_, idx) => {
  const i = idx + 1;
  return `select public.admin_set_volunteer_grant(${sql(club)},${sql(person(i))},null,${sql(event)},array[${sql(postFor(i))}]);`;
});
actorQuery(admin, grantStatements.join("\n"));
const workspace = rpcJson(admin, "admin_volunteer_workspace", [sql(club)]);
const candidates = workspace.grants
  .filter((g) => g.active && g.event_id === event)
  .map((g) => ({ profileId: g.profile_id, posts: g.posts }))
  .sort((a, b) => a.profileId.localeCompare(b.profileId));
assert.equal(candidates.length, 75);
assert.deepEqual(rpcJson(person(76), "my_volunteer_access"), []);
assert.deepEqual(rpcJson(person(76), "my_volunteer_availability"), []);

rpc(admin, "admin_set_volunteer_availability_campaign", [...args, "72"]);
assert.equal(
  number("select volunteer_private.run_due_volunteer_notices()"),
  75,
);
assert.equal(number("select volunteer_private.run_due_volunteer_notices()"), 0);
const initial = rpcJson(admin, "admin_volunteer_availability", args);
assert.equal(initial.campaign.open, true);
assert.equal(initial.sessions.length, 12);
assert.ok(initial.sessions.every((s) => Number(s.match_count) === 27));

// Positive, negative, missing and conflicting responses enter through the
// individual volunteer RPC under the relevant account. All dates come from SQL.
const statements = [];
for (let i = 1; i <= 75; i++) {
  if (i === 74) continue; // designated account, never answered
  const responses = initial.sessions.map(({ starts_at, ends_at }, day) => ({
    starts_at,
    ends_at,
    available:
      i <= 72 ? day === Math.floor((i - 1) / 6) : i === 75 && day === 4,
  }));
  statements.push(`set local request.jwt.claim.sub=${sql(person(i))};
    select public.save_my_volunteer_availability(${sql(club)},${sql(event)},${json(responses)});`);
}
actorQuery(admin, statements.join("\n"));
rpc(admin, "admin_close_volunteer_availability_campaign", args);
const availability = rpcJson(admin, "admin_volunteer_availability", args);
assert.equal(availability.campaign.open, false);
assert.equal(availability.responses.length, 74 * 12);
assert.deepEqual(
  availability.responses.find((r) => r.profile_id === person(75) && r.available)
    .conflicts,
  ["tournament"],
);

const manual = Array.from({ length: 4 }, (_, i) => ({
  id: `manual-${i + 1}`,
  name: `Équipe manuelle ${i + 1}`,
  manual: true,
  members: posts.map((post, j) => ({ profileId: person(i * 6 + j + 1), post })),
}));
const draft = { targetCount: 12, needs, teams: manual };
const initialRevision = rpc(admin, "admin_save_volunteer_team_draft", [
  ...args,
  "null",
  json(draft),
]);
const saved = rpcJson(admin, "admin_volunteer_team_draft", args);
assert.deepEqual(saved.draft.teams, manual);
assert.equal(saved.revision, initialRevision);
assert.deepEqual(rpcJson(person(1), "my_volunteer_missions"), []);

const teams = completeAvailableTeams(
  saved.draft,
  candidates,
  availability.sessions,
  availability.responses,
);
assert.equal(teams.length, 12);
assert.deepEqual(teams.slice(0, 4), manual);
assert.equal(teams.filter((team) => !team.manual).length, 8);
assert.ok(teams.every((team) => missingNeeds(team, needs).length === 0));
const assigned = teams.flatMap((team) =>
  team.members.map((member) => member.profileId),
);
assert.equal(new Set(assigned).size, 72);
for (const i of [73, 74, 75, 76]) assert.ok(!assigned.includes(person(i)));
const rotation = previewAvailableRotation(
  availability.sessions,
  teams,
  needs,
  candidates,
  availability.responses,
);
assert.equal(rotation.length, 12);
assert.ok(rotation.every((s) => s.team));
assert.equal(new Set(rotation.map((s) => s.team.id)).size, 12);
const revision = rpc(admin, "admin_save_volunteer_team_draft", [
  ...args,
  sql(initialRevision),
  json({ ...draft, teams }),
]);
const rotationPayload = rotation.map(({ starts_at, ends_at, team }) => ({
  starts_at,
  ends_at,
  team_id: team.id,
}));
assert.equal(
  Number(
    rpc(admin, "admin_publish_volunteer_team_plan", [
      ...args,
      sql(revision),
      json(rotationPayload),
    ]),
  ),
  12,
);

const roster = rpcJson(admin, "admin_published_volunteer_team_status", args);
assert.equal(roster.sessions.length, 12);
assert.ok(
  roster.sessions.every((s) => s.members.length === 6 && !s.needs_review),
);
assert.equal(
  roster.sessions.reduce((n, s) => n + s.members.length, 0),
  72,
);
for (const i of [1, 24, 25, 72]) {
  const missions = rpcJson(person(i), "my_volunteer_missions");
  assert.equal(missions.length, 1);
  assert.equal(missions[0].post, postFor(i));
  assert.equal(missions[0].needs_review, false);
}
for (const i of [73, 74, 75, 76]) {
  assert.deepEqual(rpcJson(person(i), "my_volunteer_missions"), []);
}
assert.throws(() =>
  rpcJson(foreignAdmin, "admin_published_volunteer_team_status", args),
);
assert.equal(
  number("select volunteer_private.run_due_volunteer_notices()"),
  72,
);
assert.equal(number("select volunteer_private.run_due_volunteer_notices()"), 0);
const notifications = (who) =>
  JSON.parse(
    actorQuery(
      who,
      "select coalesce(jsonb_agg(to_jsonb(n)),'[]'::jsonb) from public.list_my_notifications_v2() n",
    ),
  );
assert.ok(
  notifications(person(1)).some(
    (n) => n.is_active && n.action_url === "/mon-espace/missions",
  ),
);
assert.deepEqual(notifications(person(76)), []);
assert.ok(!notifications(person(75)).some((n) => n.is_active));
assert.equal(
  number(
    "select count(*) from volunteer_private.notice_queue where last_error is not null",
  ),
  0,
);

const calendarFingerprint = () =>
  query(
    "select md5(jsonb_agg(to_jsonb(e) order by e.id)::text) from public.events e",
  );
const originalFingerprint = calendarFingerprint();
const batchManifest = rpcJson(admin, "admin_volunteer_referee_batches", args);
assert.equal(batchManifest.enabled, true);
assert.equal(batchManifest.batches.length, 18);
assert.ok(batchManifest.batches.every((starts) => starts.length <= 6));

function refereeBatches(apply) {
  const prior = [];
  const rows = [];
  let created = 0;
  let linked = 0;
  let slowestMs = 0;
  const start = performance.now();
  for (const starts of batchManifest.batches) {
    const before = performance.now();
    const result = rpcJson(admin, "admin_volunteer_referee_plan", [
      ...args,
      String(apply),
      "array[" + starts.map(sql).join(",") + "]::timestamptz[]",
      json(apply ? [] : prior),
    ]);
    slowestMs = Math.max(slowestMs, performance.now() - before);
    rows.push(...result.rows);
    created += result.created;
    linked = result.linked;
    if (!apply)
      for (const row of result.rows)
        if (row.status === "proposed")
          prior.push({
            profile_id: row.referee_profile_id,
            starts_at: row.starts_at,
            ends_at: row.ends_at,
          });
  }
  console.log(
    `${apply ? "Application" : "Prévisualisation"} : ${Math.round(performance.now() - start)} ms au total, lot le plus lent ${Math.round(slowestMs)} ms`,
  );
  return { rows, created, linked };
}

const preview = refereeBatches(false);
assert.equal(preview.rows.length, 324);
assert.ok(preview.rows.every((row) => row.status === "proposed"));
for (const [index, a] of preview.rows.entries()) {
  assert.ok(
    !preview.rows
      .slice(index + 1)
      .some(
        (b) =>
          a.referee_profile_id === b.referee_profile_id &&
          Date.parse(a.starts_at) < Date.parse(b.ends_at) &&
          Date.parse(b.starts_at) < Date.parse(a.ends_at),
      ),
  );
}
assert.equal(number("select count(*) from public.referee_slot_assignments"), 0);
const applied = refereeBatches(true);
assert.equal(applied.created, 324);
assert.equal(applied.linked, 324);
assert.ok(applied.rows.every((row) => row.status === "created"));
const replay = rpcJson(admin, "admin_volunteer_referee_plan", [
  ...args,
  "true",
  "array[" + batchManifest.batches[0].map(sql).join(",") + "]::timestamptz[]",
]);
assert.equal(replay.created, 0);
assert.ok(replay.rows.every((row) => row.status === "existing"));
assert.equal(
  number("select count(*) from public.referee_slot_assignments"),
  324,
);
assert.equal(
  number(`select count(*) from public.referee_slot_assignments a
    join public.referee_slot_assignments b on a.id<b.id
    and a.referee_profile_id=b.referee_profile_id
    and a.starts_at<b.ends_at and b.starts_at<a.ends_at`),
  0,
);
assert.equal(calendarFingerprint(), originalFingerprint);
const refereeMissions = rpcJson(person(1), "my_volunteer_missions");
assert.equal(refereeMissions.length, 1);
assert.equal(refereeMissions[0].official_referee_count, 9);
assert.equal(refereeMissions[0].needs_review, false);
const snapshot = rpcJson(admin, "admin_volunteer_print_snapshot", args);
assert.equal(snapshot.shifts.length, 48);
assert.equal(snapshot.gaps.length, 0);
assert.ok(snapshot.shifts.every((s) => !s.needs_review && !s.calendar_changed));
assert.equal(
  snapshot.shifts.reduce((n, s) => n + s.members.length, 0),
  72,
);
assert.equal(snapshot.official_referees.length, 324);
assert.ok(snapshot.official_referees.every((r) => r.status === "covered"));

console.log(
  JSON.stringify(
    {
      calendarMatches: 324,
      sessions: 12,
      manualTeams: 4,
      generatedTeams: 8,
      designatedVolunteers: 75,
      assignedVolunteers: 72,
      duties: 72,
      automaticOfficialReferees: 324,
      uncoveredSessions: 0,
      overlappingRefereeAssignments: 0,
      publishedCalendarUnchanged: true,
      notificationErrors: 0,
      printableRows: 48,
    },
    null,
    2,
  ),
);
