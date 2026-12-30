import assert from "node:assert/strict";
import test from "node:test";
import {
  buildLicenceRoster,
  licenceRosterRows,
} from "../.test-dist/src/features/admin/members/domain/licenceRoster.js";

const requests = [
  {
    id: "request-1",
    memberId: "member-1",
    firstName: "Élodie",
    lastName: "Zubia",
    licenceNumber: "007",
    email: "elodie@example.test",
    status: "pending_payment",
  },
  {
    id: "request-2",
    memberId: null,
    firstName: "Jo",
    lastName: "Arnaud",
    licenceNumber: null,
    email: "",
    status: "ready_for_review",
  },
  {
    id: "request-3",
    memberId: "member-3",
    firstName: "Paul",
    lastName: "Dupont",
    licenceNumber: "015",
    email: "",
    status: "cancelled",
  },
];
const members = [
  {
    id: "member-1",
    firstName: "Élodie",
    lastName: "Zubia",
    licenceNumber: "007",
    registered: false,
  },
  {
    id: "member-3",
    firstName: "Paul",
    lastName: "Dupont",
    licenceNumber: "015",
    registered: false,
  },
  {
    id: "member-4",
    firstName: "René",
    lastName: "Bernet",
    licenceNumber: "031",
    registered: false,
  },
  {
    id: "member-5",
    firstName: "Ana",
    lastName: "Camus",
    licenceNumber: "032",
    registered: true,
  },
];
const rows = buildLicenceRoster(requests, members);
const ids = (rows) =>
  rows.map((row) => (row.kind === "request" ? row.request.id : row.member.id));
test("roster includes every initiated request and uninitiated member, without duplicates", () => {
  assert.deepEqual(ids(licenceRosterRows(rows, "all", "")), [
    "request-2",
    "member-4",
    "member-5",
    "request-3",
    "request-1",
  ]);
  assert.deepEqual(ids(licenceRosterRows(rows, "all", "", false)), [
    "request-1",
    "request-3",
    "member-5",
    "member-4",
    "request-2",
  ]);
  assert.deepEqual(ids(licenceRosterRows(rows, "no_dossier", "")), [
    "member-4",
    "member-5",
  ]);
  assert.deepEqual(ids(licenceRosterRows(rows, "initiated", "")), [
    "request-2",
    "request-3",
    "request-1",
  ]);
});
test("filters and search work across both row types, preserving actual payment/dossier states", () => {
  assert.deepEqual(ids(licenceRosterRows(rows, "all", "rene bernet")), [
    "member-4",
  ]);
  assert.deepEqual(ids(licenceRosterRows(rows, "all", "031")), ["member-4"]);
  assert.deepEqual(ids(licenceRosterRows(rows, "all", "elodie")), [
    "request-1",
  ]);
  assert.deepEqual(ids(licenceRosterRows(rows, "licensed", "")), ["member-5"]);
  assert.deepEqual(ids(licenceRosterRows(rows, "pending_payment", "")), [
    "request-1",
  ]);
  assert.deepEqual(ids(licenceRosterRows(rows, "in_progress", "")), [
    "request-2",
    "request-1",
  ]);
  assert.deepEqual(ids(licenceRosterRows(rows, "cancelled", "")), [
    "request-3",
  ]);
});
test("creating a dossier immediately removes its duplicate placeholder even before the next refresh", () => {
  const newRequest = {
    ...requests[0],
    id: "new",
    memberId: "member-4",
    firstName: "René",
    lastName: "Bernet",
    licenceNumber: "031",
  };
  const updated = buildLicenceRoster([...requests, newRequest], members);
  assert.deepEqual(ids(licenceRosterRows(updated, "all", "031")), ["new"]);
  assert.deepEqual(ids(licenceRosterRows(updated, "no_dossier", "")), [
    "member-5",
  ]);
});
