// Exercise the exact consolidated business DDL on a disposable reduced
// schema, without weakening the production artifact's hosted fingerprints.
// Production functions/ACLs cannot be reconstructed from fingerprints alone.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";

assert.equal(process.env.SHARED_ONBOARDING_INTEGRATION_TEST, "1");
const database = "onboarding_bundle";
const args = ["-h", "127.0.0.1", "-U", "postgres"];
execFileSync("createdb", [...args, database], { stdio: "inherit" });
const psql = (input) =>
  execFileSync(
    "psql",
    [...args, "-d", database, "-X", "-qAt", "-v", "ON_ERROR_STOP=1"],
    { input, encoding: "utf8", timeout: 60_000 },
  ).trim();
assert.equal(psql("select current_database()"), database);
const fixture = (name) =>
  readFileSync(
    new URL(`./sql/shared-onboarding-${name}.sql`, import.meta.url),
    "utf8",
  ).split("\n\\ir ../../supabase/onboarding/")[0];
const first = fixture("business").replace(
  /^create role (anon|authenticated|service_role);\n/gm,
  "",
);
assert.ok(!/^create role /m.test(first));
const baseline = [
  "set check_function_bodies=off;",
  first,
  fixture("permission-gate"),
  // Required by SQL bodies/policies before the candidate replaces them.
  `create function public.has_club_permission(target_club_id uuid,target_permission text)
    returns boolean language sql stable security definer set search_path=''
    as $$select false$$;`,
  ...[
    "tournament-gate",
    "refereeing-gate",
    "reservation-gate",
    "payment-licence-gate",
    "tv-live-gate",
    "first-login",
    "scoped-admin",
    "calendar-gate",
    "maintenance-gate",
    "profile-gate",
    "media-gate",
  ].map(fixture),
  readFileSync(
    new URL(
      "./sql/shared-onboarding-bundle-volunteer-prerequisites.sql",
      import.meta.url,
    ),
    "utf8",
  ),
  "set check_function_bodies=on;",
].join("\n");
psql(baseline);

const artifact = readFileSync(
  resolve(process.argv[2], "01_business_candidate.sql"),
  "utf8",
);
// First ensure the unmodified hosted artifact refuses the synthetic DB.
assert.throws(
  () => psql(artifact),
  (error) => String(error.stderr).includes("Onboarding prerequisite:"),
);
assert.equal(
  psql(
    "select to_regclass('pilotoki_private.shared_club_onboardings') is null",
  ),
  "t",
);
// Substitute ONLY the host-specific preflight in memory. All source
// sections, statement ordering and the single transaction are unchanged.
const preflight = /do \$preflight\$[\s\S]*?\n\$preflight\$;/;
assert.ok(preflight.test(artifact));
const candidate = artifact.replace(
  preflight,
  `do $preflight$ begin
    if current_database()<>'onboarding_bundle' then
      raise exception 'Disposable database required';
    end if;
  end $preflight$;`,
);
assert.equal(
  candidate.slice(candidate.indexOf("-- Source:")),
  artifact.slice(artifact.indexOf("-- Source:")),
);
psql(candidate);
psql(
  readFileSync(
    new URL("./sql/shared-onboarding-bundle-smoke.sql", import.meta.url),
    "utf8",
  ),
);
console.log(
  "PASS: consolidated business DDL, reduced schema, first login and pause",
);
