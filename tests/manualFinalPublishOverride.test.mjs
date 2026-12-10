import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const sql = readFileSync(
  new URL(
    "../supabase/migrations/20261210200144_manual_final_publish_ignore_validated_predecessors.sql",
    import.meta.url,
  ),
  "utf8",
);
const component = readFileSync(
  new URL(
    "../src/features/admin/tournaments/components/AdminTournamentFinalFullPlanning.tsx",
    import.meta.url,
  ),
  "utf8",
);
const service = readFileSync(
  new URL(
    "../src/features/admin/tournaments/services/tournamentFinalStageAdminService.ts",
    import.meta.url,
  ),
  "utf8",
);

test("Only the authorized tournament administrator can publish a complete manually planned final", () => {
  assert.match(
    sql,
    /has_club_permission\(selected_club,'tournaments\.manage'\)/,
  );
  assert.match(sql, /club_id=selected_club/);
  assert.match(sql, /chosen_match\.team_a_id is null/);
  assert.match(sql, /chosen_match\.team_b_id is null/);
  assert.match(sql, /chosen_plan\.source is distinct from 'manual'/);
  assert.match(sql, /exists\(select 1 from public\.tournament_match_events/);
  assert.match(
    sql,
    /grant execute on function public\.admin_force_publish_manual_final/,
  );
});

test("Manual override preserves calendar occupancy and bracket dependency checks", () => {
  assert.match(sql, /public\.calendar_occupations occupied/);
  assert.match(sql, /public\.tournament_match_planning other/);
  assert.match(sql, /public\.tournament_final_node_depends_on/);
  assert.match(sql, /starts_at_utc<=now\(\)/);
  assert.doesNotMatch(sql, /team_availability_slots/);
});

test("Publishing inserts one match event for existing player notification trigger", () => {
  assert.match(
    sql,
    /insert into public\.tournament_match_events\(match_id,event_id\)/,
  );
  assert.match(sql, /public\.sync_event_occupations\(published_event_id\)/);
  assert.match(sql, /count\(\*\) into notification_count/);
  assert.match(sql, /manual_final_force_published/);
  assert.match(component, /manualUnpublishedMatches/);
  assert.match(component, /Publier et notifier les joueurs/);
  assert.match(component, /window\.confirm/);
  assert.match(service, /admin_force_publish_manual_final/);
  assert.match(service, /recipientCount/);
});

test("Validated predecessor without a slot cannot block a subsequent final", () => {
  const previous = sql.slice(
    sql.indexOf("from public.tournament_final_planning_nodes previous_node"),
    sql.indexOf("from public.tournament_final_planning_nodes following_node"),
  );
  assert.match(previous, /and not exists \(/);
  assert.match(previous, /completed_result\.match_id=completed_match\.id/);
  assert.match(previous, /completed_result\.status='validated'/);
  for (const [field, nodeField] of [
    ["tournament_id", "tournament_id"],
    ["series_id", "series_id"],
    ["final_round_number", "round_number"],
    ["display_order", "display_order"],
  ]) {
    assert.ok(
      previous.includes(
        "completed_match." + field + "=previous_node." + nodeField,
      ),
    );
  }
  assert.match(previous, /completed_match\.phase='finals'/);
  assert.match(previous, /previous_node\.resource_id is null/);
  assert.match(previous, /previous_node\.play_date\+previous_node\.ends_at/);
  assert.match(sql, /following_node\.play_date\+following_node\.starts_at/);
});

test("Every expected manual publication refusal has a user-facing message", () => {
  const mapping = service.slice(
    service.indexOf("const knownErrors:"),
    service.indexOf("const fail ="),
  );
  const reasons = [
    ...sql.matchAll(/raise exception '([^']+)' using errcode=/g),
  ];
  assert.ok(reasons.length >= 9);
  for (const [, reason] of reasons) {
    assert.ok(
      mapping.includes(
        reason === "Forbidden" ? "Forbidden:" : '"' + reason + '":',
      ),
      "Missing explicit message for " + reason,
    );
  }
  assert.match(service, /if \(knownErrors\[message\]\) throw new Error/);
});
