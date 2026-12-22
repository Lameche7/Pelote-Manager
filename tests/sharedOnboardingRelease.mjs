// Generate deterministic REVIEW-ONLY release files. No credentials, remote
// database connections, migrations applied, or activation of onboarding.
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { mkdirSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import { resolve } from "node:path";

assert.ok(process.argv[2], "Specify an output directory");
const dest = resolve(process.argv[2]);
mkdirSync(dest, { recursive: true });
const folder = new URL("../supabase/onboarding/", import.meta.url);
const names = [
  "01_business_shared_onboarding.draft.sql",
  "02_platform_shared_onboarding.draft.sql",
  "03_business_shared_permission_gate.draft.sql",
  "04_business_shared_volunteer_gate.draft.sql",
  "05_business_shared_tournament_gate.draft.sql",
  "06_business_shared_refereeing_gate.draft.sql",
  "07_business_shared_reservation_gate.draft.sql",
  "08_business_shared_payment_licence_gate.draft.sql",
  "09_business_shared_tv_live_gate.draft.sql",
  "10_business_shared_legacy_admin_gate.draft.sql",
  "11_business_shared_scoped_admin.draft.sql",
  "12_business_shared_calendar_gate.draft.sql",
  "13_business_shared_maintenance_gate.draft.sql",
  "14_business_shared_profile_gate.draft.sql",
  "15_business_shared_media_gate.draft.sql",
];
assert.deepEqual(
  readdirSync(folder)
    .filter((n) => n.endsWith(".draft.sql"))
    .sort(),
  [...names].sort(),
  "Unexpected onboarding draft; review the explicit release order",
);
const sha = (s, algorithm = "sha256") =>
  createHash(algorithm).update(s).digest("hex");
const source = new Map(
  names.map((n) => [n, readFileSync(new URL(n, folder), "utf8")]),
);
const body = (n) => {
  const sql = source.get(n);
  assert.equal((sql.match(/^begin;$/gm) ?? []).length, 1, n);
  assert.equal((sql.match(/^commit;$/gm) ?? []).length, 1, n);
  assert.ok(!/^\\/m.test(sql), n);
  assert.ok(
    /^commit;\s*$/.test(sql.slice(sql.lastIndexOf("\ncommit;") + 1)),
    n,
  );
  return sql
    .replace(/^begin;$/m, "")
    .replace(/^commit;$/m, "")
    .trimEnd();
};
const shared = source.get(names[2]);
const newGuardHash = sha(
  shared.match(
    /create or replace function public\.my_club_has_permission\([\s\S]*?\nas \$\$([\s\S]*?)\$\$;/,
  )[1],
  "md5",
);
const oldGuardHash = "05ba84d1878a0e0ec6252f8a49ebb7f7";
const hostedSnapshot = readFileSync(
  new URL("hosted-business-preflight.sql", folder),
  "utf8",
);
const businessPreflight = `-- Read-only prerequisite check. Zero rows required.
select 'permission guard' as blocker
where not exists(select 1 from pg_proc p
  where p.oid=to_regprocedure('public.my_club_has_permission(uuid,text)')
    and md5(p.prosrc)='${oldGuardHash}'
    and p.prosecdef and p.provolatile='s' and p.prorettype='boolean'::regtype
    and p.proconfig=array['search_path=""']
    and has_function_privilege('authenticated',p.oid,'execute')
    and not has_function_privilege('anon',p.oid,'execute'))
union all select 'volunteer installation missing'
where to_regclass('volunteer_private.notice_control') is null
   or to_regprocedure('volunteer_private.run_due_volunteer_notices()') is null
union all select 'existing shared onboarding mapping: manual review'
where to_regclass('pilotoki_private.shared_club_onboardings') is not null
union all select 'wrong database or missing base schema'
where to_regclass('public.clubs') is null
   or to_regclass('pilotoki_private.club_module_profiles') is null
   or to_regclass('public.network_club_registration_requests') is null
union all select blocker from (
${hostedSnapshot.trimEnd().replace(/;$/, "")}
) hosted;
`;
const platformPreflight = `-- Read-only prerequisite check. Zero rows required.
select 'wrong database or missing platform schema' as blocker
where to_regclass('public.platform_clubs') is null
   or to_regclass('public.platform_provisioning_jobs') is null
   or to_regclass('public.platform_admins') is null
   or to_regclass('public.platform_audit_log') is null
union all select 'existing shared onboarding mapping: manual review'
where to_regclass('public.platform_shared_onboardings') is not null;
`;
const bundle = (label, selected, check) =>
  [
    "-- REVIEW ONLY. " + label + ". Never apply automatically.",
    "-- Atomic within this database; not a distributed transaction.",
    "begin;",
    "do $preflight$\ndeclare reason text;\nbegin\n  select blocker into reason from (" +
      check
        .replace(/^--[^\n]*\n/, "")
        .trimEnd()
        .replace(/;$/, "") +
      ") checks limit 1;\n  if reason is not null then raise exception 'Onboarding prerequisite: %',reason; end if;\nend\n$preflight$;",
    ...selected.map((n) => "-- Source: " + n + "\n" + body(n)),
    "commit;",
    "",
  ].join("\n");
const business = names.filter((n) => n.includes("_business_"));
const platform = names.filter((n) => n.includes("_platform_"));
assert.equal(business.length, 14);
assert.equal(platform.length, 1);
const files = {
  "00_business_preflight.sql": businessPreflight,
  "00_platform_preflight.sql": platformPreflight,
  "01_business_candidate.sql": bundle(
    "BUSINESS database only",
    business,
    businessPreflight,
  ),
  "02_platform_candidate.sql": bundle(
    "PLATFORM database only",
    platform,
    platformPreflight,
  ),
  "manifest.json":
    JSON.stringify(
      {
        reviewOnly: true,
        oldGuardHash,
        newGuardHash,
        business,
        platform,
        sources: Object.fromEntries([
          ...[...source].map(([n, s]) => [n, sha(s)]),
          ["hosted-business-preflight.sql", sha(hostedSnapshot)],
        ]),
        activation:
          "Separate explicit approval; keep PLATFORM_SHARED_ONBOARDING_ENABLED disabled.",
        limitations:
          "Partial prerequisite checks only. Full hosted-schema rehearsal, migration history reconciliation and lifecycle review remain required.",
      },
      null,
      2,
    ) + "\n",
};
for (const [file, content] of Object.entries(files))
  writeFileSync(resolve(dest, file), content);
writeFileSync(
  resolve(dest, "SHA256SUMS"),
  Object.entries(files)
    .map(([name, content]) => sha(content) + "  " + name)
    .join("\n") + "\n",
);
console.log(
  "Prepared " +
    business.length +
    " business drafts and " +
    platform.length +
    " platform draft; no deployment.",
);
