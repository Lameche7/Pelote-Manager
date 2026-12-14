import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const migration = readFileSync(
  new URL(
    "../supabase/migrations/20261214173000_guard_final_admin_notification_timing.sql",
    import.meta.url,
  ),
  "utf8",
);

test("final admin notice excludes validated fixtures before creating a communication", () => {
  assert.match(
    migration,
    /not exists \(\s*select 1 from public\.tournament_match_results result\s*where result\.match_id=m\.id and result\.status='validated'/,
  );
  assert.ok(
    migration.indexOf("result.status='validated'") <
      migration.indexOf("insert into public.club_communications"),
  );
});

test("final admin notices cannot announce elapsed or missing published slots", () => {
  assert.match(
    migration,
    /public\.tournament_planning_starts_at\(\s*target\.play_date,target\.starts_at,target\.resource_timezone\s*\)<=now\(\)/,
  );
  assert.match(
    migration,
    /if target\.published and target\.play_date is null then return; end if;/,
  );
  assert.match(migration, /target\.finals_ends_on</);
});

test("manual publication resolves blocked notices without waiting for another result", () => {
  assert.match(
    migration,
    /where notice\.match_id=new\.match_id and notice\.outcome='blocked'/,
  );
  assert.match(
    migration,
    /after insert on public\.tournament_match_events\s*deferrable initially deferred/,
  );
  assert.match(
    migration,
    /perform public\.notify_tournament_final_admin_auto_outcome\(new\.match_id\)/,
  );
  assert.match(
    migration,
    /case when target\.planning_source='generated' then 'automatiquement ' else '' end/,
  );
  assert.match(migration, /on conflict do nothing;/);
});
