import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const read = (path) => readFile(new URL(`../${path}`, import.meta.url), "utf8");

test("contact action immediately opens a standalone modal and keeps the selected calendar slot", async () => {
  const [reservation, planning, dialog, styles] = await Promise.all([
    read("src/features/reservations/pages/ReservationsPage.tsx"),
    read("src/features/reservations/components/PlanningMatchActions.tsx"),
    read("src/features/reservations/components/MatchContactsDialog.tsx"),
    read("src/features/reservations/components/MatchContactsDialog.css"),
  ]);
  assert.match(
    reservation,
    /aria-haspopup="dialog"\s+onClick=\{\(\) => setContactsOpen\(true\)\}/,
  );
  assert.match(
    planning,
    /aria-haspopup="dialog"\s+onClick=\{\(\) => setContactsOpen\(true\)\}/,
  );
  assert.match(
    reservation,
    /contactsOpen && isAuthenticated && canAdminReservations[\s\S]*?<MatchContactsDialog/,
  );
  assert.match(
    planning,
    /adminClub === clubId && competition[\s\S]*?<MatchContactsDialog[\s\S]*?clubId=\{clubId\}/,
  );
  assert.match(dialog, /<dialog\s+className="match-contacts-dialog"/);
  assert.match(dialog, /if \(!dialog\.open\) dialog\.showModal\(\)/);
  assert.match(dialog, /if \(dialog\.open\) dialog\.close\(\)/);
  assert.match(dialog, /\[loading, setLoading\] = useState\(true\)/);
  assert.match(dialog, /Chargement des coordonnées/);
  assert.match(
    dialog,
    /onCancel=\{\(event\) => \{\s*event\.preventDefault\(\);\s*dismiss\(\);/,
  );
  assert.match(dialog, /loadAdminCalendarMatchContacts\(slot, clubId\)/);
  assert.match(dialog, /if \(active\) setMatchContacts\(contacts\)/);
  assert.match(dialog, /active = false/);
  assert.match(dialog, /navigator\.clipboard\.writeText/);
  assert.match(dialog, /matchContactSmsHref\(matchContacts\)/);
  assert.match(styles, /max-height: calc\(100dvh - 2rem\)/);
  assert.match(styles, /\.match-contacts-dialog::backdrop/);
});
