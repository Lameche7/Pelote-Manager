// Build deterministic, review-only SQL files from the exact drafts used in CI.
// No Supabase credentials, remote execution, or automatic scheduler activation.
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { resolve } from "node:path";

const dest = resolve(process.argv[2] ?? "");
assert.ok(process.argv[2], "Specify an output directory");
mkdirSync(dest, { recursive: true });
const sql = (name) =>
  readFileSync(new URL("./sql/" + name, import.meta.url), "utf8");
const sha = (value, algorithm = "sha256") =>
  createHash(algorithm).update(value).digest("hex");
const parts = new Map();
const installDraft = sql("volunteer-planning-install-candidate.sql")
  .replace(/^\\set ON_ERROR_STOP on\n/m, "")
  .replace(/^\\ir (volunteer-[\w-]+\.draft\.sql)$/gm, (_, name) => {
    assert.ok(!parts.has(name) && !name.includes("cron"));
    const source = sql(name);
    parts.set(name, source);
    return `-- Source: ${name}\n${source.trimEnd()}\n`;
  });
assert.equal(parts.size, 12);
assert.ok(!/^\\/m.test(installDraft));
const baseHash = "ddce4f105b18e433fce3b014d20ca1b7";
const route = parts.get("volunteer-planning-notifications-routes.draft.sql");
const nextHash = sha(route.match(/as \$\$([\s\S]*?)\$\$;/i)[1], "md5");
const legacy = sql("volunteer-planning-notifications-fixture.sql").match(
  /CREATE OR REPLACE FUNCTION public\.list_my_notifications_v2\(\)[\s\S]*?\$function\$;/,
)[0];
assert.equal(
  sha(legacy.match(/AS \$function\$([\s\S]*?)\$function\$;/)[1], "md5"),
  baseHash,
);
const legacyDefinition = legacy.replace(
  "priority communication_priority,",
  "priority public.communication_priority,",
);
const newDefinition = route
  .slice(
    0,
    route.indexOf("revoke all on function public.list_my_notifications_v2()"),
  )
  .trim();
const signatures = new Set();
for (const part of parts.values()) {
  for (const grant of part.matchAll(
    /^grant execute on function (.+?) to authenticated;$/gim,
  )) {
    for (const match of grant[1].matchAll(
      /(?:public|volunteer_private)\.[a-z_]+\([a-z0-9_,\[\] ]*\)/g,
    )) {
      if (match[0] !== "public.list_my_notifications_v2()")
        signatures.add(match[0]);
    }
  }
}
const publicRpcs = [...signatures].filter((s) => s.startsWith("public."));
const preflight = sql("volunteer-planning-preflight.sql");
assert.equal(publicRpcs.length, 32);
assert.ok(
  publicRpcs.every((s) =>
    preflight.includes("'" + s.split("(")[0].split(".")[1] + "'"),
  ),
);
const acl = [...signatures].sort().join(",\n  ");
const install = installDraft.replace(
  /\ncommit;\s*$/,
  `\n-- Hosted Supabase defaults grant service_role execution on public RPCs.
-- This module only exposes explicit authenticated RPC rights.
revoke execute on function ${acl} from service_role;
commit;\n`,
);
assert.notEqual(install, installDraft);
const canonicalGuard = readFileSync(
  new URL(
    "../supabase/migrations/20261112180000_explicit_club_permission_guard.sql",
    import.meta.url,
  ),
  "utf8",
).trimEnd();
const permissionHash = sha(
  canonicalGuard.match(/as \$function\$([\s\S]*?)\$function\$;/i)[1],
  "md5",
);
assert.equal(permissionHash, "05ba84d1878a0e0ec6252f8a49ebb7f7");
assert.ok(
  install.includes(permissionHash) && preflight.includes(permissionHash),
);
const permissionValid = `exists (
    select 1 from pg_proc p where p.oid=to_regprocedure('public.my_club_has_permission(uuid,text)')
    and md5(p.prosrc)='${permissionHash}'
    and p.prorettype='boolean'::regtype and p.prosecdef and p.provolatile='s'
    and p.proconfig=array['search_path=""']
    and has_function_privilege('authenticated',p.oid,'execute')
    and not has_function_privilege('anon',p.oid,'execute')
  )`;
const prerequisite = `-- Review-only wrapper of the existing canonical migration 20261112180000.
-- No migration history rows are inserted. Never overwrite an unexpected guard.
begin;
do $$
begin
  if to_regprocedure('public.my_club_has_permission(uuid,text)') is not null
     and not ${permissionValid} then
    raise exception 'Existing permission guard differs; stop and review';
  end if;
end $$;
${canonicalGuard}
do $$
begin
  if not ${permissionValid} then
    raise exception 'Permission guard verification failed; rollback';
  end if;
end $$;
commit;
`;
const guard = `do $$
begin
  if not exists (select 1 from pg_proc where oid=to_regprocedure('public.list_my_notifications_v2()')
    and md5(prosrc) in ('${baseHash}','${nextHash}')) then
    raise exception 'Notification route changed; stop and review before changing the module';
  end if;
  if to_regclass('volunteer_private.notice_control') is null then
    raise exception 'Volunteer module not installed';
  end if;
end $$;`;
const pause = `-- Non-destructive suspension. Do not run if the route guard fails.
begin;
${guard}
select pg_advisory_xact_lock(717,1226);
update volunteer_private.notice_control set enabled=false where singleton;
-- Stop only the volunteer job, if pg_cron exists. No other jobs are changed.
do $$
declare job_id bigint;
begin
  if to_regclass('cron.job') is not null then
    for job_id in execute 'select jobid from cron.job where jobname = ''pilotoki-volunteer-notices''' loop
      execute 'select cron.unschedule($1)' using job_id;
    end loop;
  end if;
end $$;
revoke execute on function ${acl} from public,anon,authenticated,service_role;
revoke usage on schema volunteer_private from public,anon,authenticated,service_role;
${legacyDefinition}
commit;
`;
const resume = `-- Restore tested application rights and route; keep background dispatch paused.
begin;
${guard}
select pg_advisory_xact_lock(717,1226);
grant usage on schema volunteer_private to authenticated;
grant execute on function ${acl} to authenticated;
${newDefinition}
-- Explicit activation is separate: resuming the UI cannot send queued notices.
update volunteer_private.notice_control set enabled=false where singleton;
commit;
`;
const enable = `-- OPTIONAL: activation with separate approval; never run by CI.
begin;
${guard}
select pg_advisory_xact_lock(717,1226);
do $$
begin
  if not exists(select 1 from pg_extension where extname='pg_cron') then
    raise exception 'pg_cron is not installed';
  end if;
  if not has_function_privilege('authenticated','public.my_volunteer_access()','execute') then
    raise exception 'Volunteer module paused';
  end if;
end $$;
update volunteer_private.notice_control set enabled=true where singleton;
${sql("volunteer-planning-notifications-cron.draft.sql").trimEnd()}
commit;
`;
const files = {
  "00_preflight.sql": preflight,
  "01_permission_prerequisite.sql": prerequisite,
  "02_install_candidate.sql": install,
  "03_pause_preserve_data.sql": pause,
  "04_resume_without_notices.sql": resume,
  "05_enable_notices_OPTIONAL.sql": enable,
  "module-rpcs.json":
    JSON.stringify(
      {
        publicRpcs,
        signatures: [...signatures].sort(),
        baseHash,
        nextHash,
        permissionHash,
      },
      null,
      2,
    ) + "\n",
};
for (const [file, body] of Object.entries(files))
  writeFileSync(resolve(dest, file), body);
writeFileSync(
  resolve(dest, "SHA256SUMS"),
  Object.entries(files)
    .map(([name, body]) => `${sha(body)}  ${name}`)
    .join("\n") + "\n",
);
console.log(
  `Review-only bundle: ${parts.size} drafts, ${publicRpcs.length} public RPCs, ${signatures.size} explicit grants; cron activation separate.`,
);
