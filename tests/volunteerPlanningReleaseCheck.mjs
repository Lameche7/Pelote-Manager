// Final rehearsal uses the populated, disposable 324-match CI database.
import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";

assert.equal(process.env.VOLUNTEER_SCENARIO_TEST, "1");
const dir = resolve(process.argv[2]);
const registry = JSON.parse(
  readFileSync(resolve(dir, "module-rpcs.json"), "utf8"),
);
const args = [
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
];
const query = (input) =>
  execFileSync("psql", args, {
    input,
    encoding: "utf8",
    timeout: 60_000,
  }).trim();
const apply = (name) =>
  execFileSync("psql", [...args, "-f", resolve(dir, name)], {
    encoding: "utf8",
    timeout: 60_000,
  });
const rejected = (name, pattern) => {
  const result = spawnSync("psql", [...args, "-f", resolve(dir, name)], {
    encoding: "utf8",
    timeout: 60_000,
  });
  assert.equal(result.status, 3);
  assert.match(result.stderr, pattern);
};
assert.equal(query("select current_database()"), "volunteer_scenario");
const hash = () =>
  query(
    "select md5(prosrc) from pg_proc where oid='public.list_my_notifications_v2()'::regprocedure",
  );
const worker = () =>
  query("select volunteer_private.run_due_volunteer_notices()");
const enabled = () =>
  query("select enabled from volunteer_private.notice_control where singleton");
const q = (s) => "'" + s.replaceAll("'", "''") + "'";
const permission = (role, signature) =>
  query(`select has_function_privilege(${q(role)},${q(signature)},'execute')`);
const snapshot = () => {
  const privateTables = query(
    "select tablename from pg_tables where schemaname='volunteer_private' and tablename<>'notice_control' order by tablename",
  ).split("\n");
  const names = privateTables
    .map((t) => "volunteer_private." + t)
    .concat([
      "public.referee_slot_assignments",
      "public.tournament_matches",
      "public.club_communications",
      "public.communication_deliveries",
      "public.communication_audit_log",
      "public.volunteer_notification_routes",
    ]);
  return query(
    names
      .map(
        (name) =>
          `select ${q(name)}||':'||count(*)||':'||md5(coalesce(string_agg(to_jsonb(t)::text,E'\\n' order by to_jsonb(t)::text),'')) from ${name} t;`,
      )
      .join("\n"),
  );
};
const actorQuery = (statement) =>
  query(
    `begin; set local role authenticated; set local request.jwt.claim.sub='a1000000-0000-0000-0000-000000000001'; ${statement}; commit;`,
  );
const originalMissions = actorQuery("select public.my_volunteer_missions()");
const data = snapshot();
assert.ok(data.includes("public.tournament_matches:324:"));
assert.equal(hash(), registry.nextHash);
assert.equal(enabled(), "t");
assert.equal(
  query(
    `select count(*) from unnest(array[${registry.signatures.map(q).join(",")}]) s(signature) where not has_function_privilege('authenticated',signature,'execute') or has_function_privilege('anon',signature,'execute') or has_function_privilege('service_role',signature,'execute')`,
  ),
  "0",
);

// Simulate a later unrelated edit. The rollback must refuse to overwrite it.
query(
  "create or replace function public.list_my_notifications_v2() returns table(delivery_id uuid,communication_id uuid,title text,body text,priority public.communication_priority,published_at timestamptz,expires_at timestamptz,read_at timestamptz,is_active boolean,action_url text) language sql stable security definer set search_path='' as $$ select null::uuid,null::uuid,null::text,null::text,null::public.communication_priority,null::timestamptz,null::timestamptz,null::timestamptz,false,null::text where false $$",
);
rejected("03_pause_preserve_data.sql", /Notification route changed/);
assert.equal(enabled(), "t");
assert.equal(permission("authenticated", "public.my_volunteer_access()"), "t");
query(
  readFileSync(
    new URL(
      "./sql/volunteer-planning-notifications-routes.draft.sql",
      import.meta.url,
    ),
    "utf8",
  ),
);
assert.equal(hash(), registry.nextHash);

// Two pauses and two resumptions must be idempotent and preserve every row.
for (let i = 0; i < 2; i++) {
  apply("03_pause_preserve_data.sql");
  assert.equal(hash(), registry.baseHash);
  assert.equal(enabled(), "f");
  assert.equal(worker(), "0");
  assert.equal(
    query(
      "select has_schema_privilege('authenticated','volunteer_private','usage')",
    ),
    "f",
  );
  const denied = query(
    `select count(*) from unnest(array[${registry.signatures.map(q).join(",")}]) s(signature) where has_function_privilege('authenticated',signature,'execute') or has_function_privilege('anon',signature,'execute') or has_function_privilege('service_role',signature,'execute')`,
  );
  assert.equal(denied, "0");
  assert.equal(
    permission("authenticated", "public.list_my_notifications_v2()"),
    "t",
  );
  assert.equal(snapshot(), data);
}
for (let i = 0; i < 2; i++) {
  apply("04_resume_without_notices.sql");
  assert.equal(hash(), registry.nextHash);
  assert.equal(enabled(), "f");
  assert.equal(worker(), "0");
  assert.equal(
    query(
      `select count(*) from unnest(array[${registry.signatures.map(q).join(",")}]) s(signature) where not has_function_privilege('authenticated',signature,'execute') or has_function_privilege('anon',signature,'execute') or has_function_privilege('service_role',signature,'execute')`,
    ),
    "0",
  );
  assert.equal(
    actorQuery("select public.my_volunteer_missions()"),
    originalMissions,
  );
  assert.equal(snapshot(), data);
}
rejected("05_enable_notices_OPTIONAL.sql", /pg_cron is not installed/);
assert.equal(enabled(), "f");
assert.equal(snapshot(), data);
console.log(
  "PASS: atomic route drift guard; 64 ACLs paused/restored; two idempotent cycles; identical row fingerprints; worker stays stopped; optional activation refuses missing pg_cron.",
);
