import assert from "node:assert/strict";
import test from "node:test";
import { homeTournamentPresentation } from "../.test-dist/src/features/home/domain/homeTournamentPresentation.js";

const tournament = {
  status: "registrations_open",
  startsOn: "2027-02-01",
  endsOn: "2027-05-01",
  registrationOpensAt: "2026-12-01T07:00:00Z",
  registrationClosesAt: "2026-12-20T19:00:00Z",
  series: [{ remainingSlots: 0 }],
};
const at = (date) => Date.parse(date);
const presentation = (changes, date) =>
  homeTournamentPresentation({ ...tournament, ...changes }, at(date));

test("full tournaments remain visible and cannot offer a registration CTA", () => {
  assert.deepEqual(presentation({}, "2026-12-13T19:00:00Z"), {
    visible: true,
    state: "full",
    canRegister: false,
  });
  assert.equal(
    presentation({ series: [{ remainingSlots: 2 }] }, "2026-12-13T19:00:00Z")
      .canRegister,
    true,
  );
});

test("registration closure does not hide a future tournament", () => {
  assert.deepEqual(presentation({}, "2026-12-21T12:00:00Z"), {
    visible: true,
    state: "closed",
    canRegister: false,
  });
});

test("Lourdes remains visible through the seventh local calendar day after the end", () => {
  const local = {
    status: "planning_published",
    startsOn: "2026-09-01",
    endsOn: "2026-12-12",
  };
  assert.deepEqual(presentation(local, "2026-12-13T12:00:00Z"), {
    visible: true,
    state: "finished",
    canRegister: false,
  });
  assert.equal(presentation(local, "2026-12-19T22:59:59Z").visible, true);
  assert.equal(presentation(local, "2026-12-19T23:00:00Z").visible, false);
});

test("archived and cancelled tournaments are excluded even during retention", () => {
  for (const status of [
    "archived",
    "cancelled",
    "preparation",
    "configuration",
  ]) {
    assert.equal(
      presentation({ status }, "2026-12-13T12:00:00Z").visible,
      false,
    );
  }
});

test("server registration denial overrides the opening dates", () => {
  assert.deepEqual(
    presentation(
      { canRegister: false, series: [{ remainingSlots: 2 }] },
      "2026-12-13T19:00:00Z",
    ),
    { visible: true, state: "closed", canRegister: false },
  );
});
