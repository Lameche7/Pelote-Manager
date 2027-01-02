import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import {
  matchContactPhones,
  matchContactSmsHref,
} from "../.test-dist/src/features/reservations/domain/matchContactPhones.js";

const read = (path) => readFile(new URL(`../${path}`, import.meta.url), "utf8");

test("copy and SMS recipients use the same unique valid numbers", () => {
  const contacts = [
    { phone: " 06 00 00 00 01 " },
    { phone: "+33 6 00 00 00 01" },
    { phone: "0600000002" },
    { phone: null },
    { phone: " " },
    { phone: "non renseigné" },
  ];
  assert.deepEqual(matchContactPhones(contacts), [
    "06 00 00 00 01",
    "0600000002",
  ]);
  assert.equal(matchContactSmsHref(contacts), "sms:0600000001,0600000002");
  assert.deepEqual(matchContactPhones([{ phone: null }]), []);
});

test("reports reuse calendar contacts, include swap opponents and refresh pending decisions before retrieving numbers", async () => {
  const [service, reportPage, contacts, reservations, calendarContacts] =
    await Promise.all([
      read(
        "src/features/admin/tournaments/services/adminTournamentRescheduleContactsService.ts",
      ),
      read(
        "src/features/admin/tournaments/pages/AdminTournamentReschedulePage.tsx",
      ),
      read(
        "src/features/admin/tournaments/components/AdminTournamentRescheduleContacts.tsx",
      ),
      read("src/features/reservations/pages/ReservationsPage.tsx"),
      read("src/features/reservations/components/MatchContactsDialog.tsx"),
    ]);
  assert.match(
    service,
    /adminTournamentRescheduleService\.list\(\s*tournamentId,\s*clubId/,
  );
  assert.match(service, /item\.status === "pending"/);
  assert.match(service, /approval\.decision === "pending"/);
  assert.match(
    service,
    /request\.swap\s*\?\s*\[request\.original, request\.target\]/,
  );
  assert.match(service, /loadAdminCalendarMatchContacts\(/);
  assert.match(service, /pendingTeamIds\.has\(contact\.team\)/);
  assert.match(service, /admin_list_tournament_teams_v3_for_club/);
  assert.match(service, /teamIds\.has\(team\.id\)/);
  assert.match(
    reportPage,
    /pendingApprovals\.length > 0 && request\.status === "pending" && \(\s*<AdminTournamentRescheduleContacts/,
  );
  assert.match(contacts, /approval\.pushActiveCount === 0/);
  assert.match(contacts, /navigator\.clipboard\.writeText/);
  assert.match(contacts, /matchContactSmsHref\(contacts\)/);
  assert.match(reservations, /<MatchContactsDialog/);
  assert.match(calendarContacts, /matchContactSmsHref\(matchContacts\)/);
});
