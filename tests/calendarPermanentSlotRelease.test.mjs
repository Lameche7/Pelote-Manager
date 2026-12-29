import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const read = (path) => readFile(new URL(path, import.meta.url), "utf8");

test("le calendrier propose une libération datée uniquement aux admins réservations", async () => {
  const [page, panel, service] = await Promise.all([
    read("../src/features/reservations/pages/ReservationsPage.tsx"),
    read(
      "../src/features/reservations/components/CalendarPermanentSlotRelease.tsx",
    ),
    read(
      "../src/features/admin/reservations/services/adminPermanentSlotService.ts",
    ),
  ]);
  assert.match(
    page,
    /canAdminReservations && inspectedSlot\.occupationType === "permanent_slot"/,
  );
  assert.match(page, /getOptionalAccess\(selectedResource\.clubId\)/);
  assert.match(panel, /Libérer ce créneau pour cette date/);
  assert.match(panel, /onClick=\{\(\) => void release\(\[slot\]\)\}/);
  assert.match(panel, /candidate\.bookedByName === slot\.bookedByName/);
  assert.match(panel, /candidate\.resourceId === slot\.resourceId/);
  assert.match(
    panel,
    /dateFormatter\.format\(new Date\(candidate\.startsAt\)\) === date/,
  );
  assert.match(panel, /window\.confirm/);
  assert.doesNotMatch(panel, /deactivateSlot/);
  assert.match(service, /"admin_release_calendar_permanent_slots"/);
});
