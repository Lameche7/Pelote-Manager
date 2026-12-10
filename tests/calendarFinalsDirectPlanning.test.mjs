import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const file = (path) => readFileSync(new URL(path, import.meta.url), "utf8");
const calendar = file(
  "../src/features/reservations/services/reservationCalendarService.ts",
);
const types = file("../src/features/reservations/domain/calendar.ts");
const page = file("../src/features/reservations/pages/ReservationsPage.tsx");
const admin = file(
  "../src/features/reservations/components/CalendarFinalsAdminPanel.tsx",
);
const card = file("../src/features/reservations/components/SlotCard.tsx");

test("the public calendar does not turn unconfirmed brackets into reservations", () => {
  assert.doesNotMatch(
    calendar,
    /list_public_tournament_final_calendar_projections_v2/,
  );
  assert.doesNotMatch(calendar, /tournament_finals_projection/);
  assert.match(types, /finalProjection\?: \{/);
  assert.match(
    card,
    /isTournamentMatch \|\| isChampionshipMatch \|\| isProjection/,
  );
});

test("the calendar makes direct final-stage scheduling an admin-only action", () => {
  assert.match(page, /canAdminTournaments &&/);
  assert.match(page, /<CalendarFinalsAdminPanel/);
  assert.match(
    page,
    /canInspectLocked=\{canAdminReservations \|\| canAdminTournaments\}/,
  );
  assert.match(page, /Programmer une phase finale/);
  assert.match(page, /setInspectedSlot\(selectedSlot\)/);
  assert.match(page, /setSelectedSlot\(null\)/);
});

test("admin mutations reuse protected existing final-stage RPCs", () => {
  assert.match(admin, /tournamentFinalStageAdminService\s*\.getFullPlanning/);
  assert.match(
    admin,
    /tournamentFinalStageAdminService\s*\.setExceptionalManualSlot/,
  );
  assert.match(admin, /tournamentFinalStageAdminService\s*\.saveFullPlanning/);
  assert.match(admin, /slotId: null/);
  assert.match(admin, /!node\.published/);
  assert.match(admin, /node\.resultStatus !== "validated"/);
  assert.match(admin, /publishReadyManualFinal/);
  assert.doesNotMatch(admin, /publishSeries|advanceSeries|\.publish\(/);
});

test("calendar manual fallback lists only complete finals without an automatic placement", () => {
  assert.match(admin, /node\.teamAId && node\.teamBId/);
  assert.match(admin, /!node\.resourceId/);
  assert.match(admin, /!node\.playDate/);
  assert.match(admin, /!node\.startsAt/);
  assert.match(admin, /!node\.endsAt/);
  assert.match(
    admin,
    /unplanned\.some\(\(node\) => nodeKey\(node\) === selectedNode\)/,
  );
  assert.match(
    admin,
    /Aucune rencontre complète ne reste à programmer manuellement/,
  );
  assert.match(admin, /Boolean\(projection\)/);
  assert.match(admin, /publishReadyManualFinal/);
});

// Regression: keep manually chosen slots in the existing safe publication pipeline.
test("manual final publication uses the existing protected automatic engine", () => {
  const service = file(
    "../src/features/admin/tournaments/services/tournamentFinalStageAdminService.ts",
  );
  const quick = file(
    "../src/features/admin/tournaments/components/AdminTournamentFinalFullPlanning.tsx",
  );
  const migration = file(
    "../supabase/migrations/20261118153000_publish_ready_manually_placed_finals.sql",
  );
  assert.match(admin, /publishReadyManualFinal/);
  const quickAction = quick
    .split("const saveQuickAssignment =")[1]
    .split("const addFinalDaySlot =")[0];
  assert.match(quickAction, /window\.confirm/);
  assert.match(quickAction, /setExceptionalManualSlot/);
  assert.match(quickAction, /forcePublishManualFinal/);
  assert.ok(
    quickAction.indexOf("window.confirm") <
      quickAction.indexOf("setExceptionalManualSlot"),
  );
  assert.ok(
    quickAction.indexOf("setExceptionalManualSlot") <
      quickAction.indexOf("forcePublishManualFinal"),
  );
  assert.match(quick, /Programmer et notifier les joueurs/);
  assert.match(service, /admin_force_publish_manual_final/);
  assert.match(service, /admin_publish_ready_manual_final/);
  assert.match(migration, /has_club_permission/);
  assert.match(migration, /team_a_id is null/);
  assert.match(migration, /team_b_id is null/);
  assert.match(migration, /tournament_team_availability_slots/);
  assert.match(
    migration,
    /auto_progress_independent_tournament_final_branches/,
  );
  assert.match(
    migration,
    /revoke all on function public.admin_publish_ready_manual_final/,
  );
  assert.match(admin, /Créneau enregistré, mais non publié/);
});

// Published finals are the sole source of the displayed knockout-stage badge.
test("calendar cards display the published tournament final round, never projected brackets", () => {
  const service = file(
    "../src/features/reservations/services/reservationCalendarService.ts",
  );
  const domain = file("../src/features/reservations/domain/calendar.ts");
  const migration = file(
    "../supabase/migrations/20261118160000_public_tournament_final_calendar_round_labels.sql",
  );
  assert.match(service, /list_published_tournament_final_calendar_rounds/);
  assert.match(service, /slot\.occupation_type === "match"/);
  assert.match(service, /tournamentFinalRound:/);
  assert.match(domain, /tournamentFinalRound\?: string \| null/);
  assert.match(card, /slot\.tournamentFinalRound/);
  assert.match(card, /"Barrage"/);
  assert.match(card, /"1\/8 de finale"/);
  assert.match(card, /"Quart de finale"/);
  assert.match(card, /"Demi-finale"/);
  assert.match(card, /"Finale"/);
  assert.match(migration, /event\.publication_status = 'published'/);
  assert.match(migration, /match\.phase = 'finals'/);
  assert.match(migration, /occupation\.cancelled_at is null/);
});

test("the final day running order is editable and updates the public calendar without fake bookings", () => {
  const editor = file(
    "../src/features/admin/tournaments/components/AdminTournamentFinalDayLineup.tsx",
  );
  const planning = file(
    "../src/features/admin/tournaments/components/AdminTournamentFinalFullPlanning.tsx",
  );
  const service = file(
    "../src/features/reservations/services/reservationCalendarService.ts",
  );
  const slot = file("../src/features/reservations/components/SlotCard.tsx");
  const mutation = file(
    "../supabase/migrations/20261118170000_final_day_lineup_reorder_and_public_calendar.sql",
  );
  assert.match(planning, /AdminTournamentFinalDayLineup/);
  assert.match(editor, /Enregistrer le programme des finales/);
  assert.match(editor, /Monter/);
  assert.match(editor, /Descendre/);
  assert.match(editor, /saveFinalDayLineup/);
  assert.match(service, /list_public_tournament_final_day_program/);
  assert.match(service, /status: "locked"/);
  assert.match(slot, /tournament_final_day_program/);
  assert.match(slot, /Finale du tournoi/);
  assert.match(mutation, /admin_save_tournament_final_day_lineup/);
  assert.match(mutation, /sync_tournament_reschedule_match_event/);
  assert.match(mutation, /match_reprogrammed/);
  assert.match(mutation, /is_tournament_finals_reserved_slot/);
  assert.match(mutation, /team_a_id/);
  assert.match(mutation, /Adversaires à déterminer/);
});
