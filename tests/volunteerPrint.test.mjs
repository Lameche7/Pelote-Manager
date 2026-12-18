import assert from "node:assert/strict";
import test from "node:test";
import {
  buildVolunteerPrintHtml,
  filteredPrintDays,
  formatPrintInterval,
  localDay,
  printOptions,
  shiftWarnings,
} from "../.test-dist/src/features/volunteers/volunteerPrint.js";

const shift = {
  id: "s1",
  post: "Bar",
  starts_at: "2027-06-05T22:00:00Z",
  ends_at: "2027-06-06T01:00:00Z",
  team_name: "Équipe 1",
  required_count: 2,
  members: ["Bastien", "Inès"],
  calendar_changed: false,
  needs_review: false,
};
const snapshot = {
  club_name: "Club",
  event_title: "Tournoi",
  generated_at: "2027-06-05T12:00:00Z",
  published_at: "2027-06-05T11:00:00Z",
  shifts: [
    shift,
    {
      ...shift,
      id: "past",
      starts_at: "2027-06-04T10:00:00Z",
      ends_at: "2027-06-04T12:00:00Z",
      members: ["Historique"],
    },
    {
      ...shift,
      id: "s2",
      post: "Cuisine",
      starts_at: "2027-06-06T10:00:00Z",
      ends_at: "2027-06-06T12:00:00Z",
      members: [],
      needs_review: true,
    },
  ],
  gaps: [
    {
      starts_at: "2027-06-07T10:00:00Z",
      ends_at: "2027-06-07T12:00:00Z",
      match_count: 3,
    },
  ],
  official_referees: [
    {
      match_id: "m1",
      resource_id: "r1",
      resource_name: "Trinquet",
      starts_at: "2027-06-06T10:00:00Z",
      ends_at: "2027-06-06T11:00:00Z",
      referee_name: "Alain",
      status: "covered",
    },
  ],
};
const all = { day: "", post: "", includeFinished: false, official: true };

test("les journées sont celles de Paris, y compris au changement de jour UTC", () => {
  assert.equal(localDay(shift.starts_at), "2027-06-06");
  assert.equal(
    formatPrintInterval(shift.starts_at, shift.ends_at),
    "00:00 – 03:00",
  );
  assert.match(
    formatPrintInterval("2027-06-05T20:00:00Z", shift.ends_at),
    /22:00 – 03:00 \(06\/06\)/,
  );
  assert.deepEqual(printOptions(snapshot, false).days, [
    "2027-06-06",
    "2027-06-07",
  ]);
});

test("les filtres conservent les postes vides et les trous du calendrier mais ne réintroduisent pas les anciennes permanences", () => {
  const days = filteredPrintDays(snapshot, all);
  assert.equal(days.length, 2);
  assert.deepEqual(
    days[0].shifts.map((s) => s.id),
    ["s1", "s2"],
  );
  assert.equal(days[0].referees.length, 1);
  assert.equal(days[1].gaps.length, 1);
  const filtered = filteredPrintDays(snapshot, {
    ...all,
    day: "2027-06-06",
    post: "cuisine",
  });
  assert.equal(filtered.length, 1);
  assert.deepEqual(
    filtered[0].shifts.map((s) => s.id),
    ["s2"],
  );
  assert.equal(filtered[0].referees.length, 0);
  assert.equal(
    filteredPrintDays(snapshot, { ...all, includeFinished: true })[0].shifts[0]
      .id,
    "past",
  );
  assert.equal(
    filteredPrintDays({ ...snapshot, published_at: null }, all).length,
    0,
  );
});

test("les arbitres officiels sont facultatifs, et le filtre Arbitrage les isole", () => {
  const filtered = filteredPrintDays(snapshot, {
    ...all,
    day: "2027-06-06",
    post: "arbitrage",
  });
  assert.equal(filtered[0].shifts.length, 0);
  assert.equal(filtered[0].referees[0].referee_name, "Alain");
  assert.equal(
    filteredPrintDays(snapshot, { ...all, official: false })[0].referees.length,
    0,
  );
  assert.equal(
    printOptions({ ...snapshot, official_referees: null }, false).posts.some(
      ([key]) => key === "arbitrage",
    ),
    false,
  );
});

test("le document imprimable indique les places manquantes, signale le calendrier modifié et échappe tous les noms", () => {
  const hostile = "<img src=x onerror=alert(1)>";
  const changed = {
    ...shift,
    members: [hostile],
    post: "Bar & cuisine",
    calendar_changed: true,
    needs_review: true,
  };
  const doc = buildVolunteerPrintHtml(
    { ...snapshot, event_title: hostile, shifts: [changed] },
    all,
  );
  assert.ok(!doc.includes(hostile));
  assert.ok(doc.includes("&lt;img src=x onerror=alert(1)&gt;"));
  assert.ok(doc.includes("Bar &amp; cuisine"));
  assert.ok(doc.includes("1/2"));
  assert.ok(doc.includes("1 poste(s) à pourvoir"));
  assert.ok(doc.includes("Horaire à vérifier"));
  assert.ok(doc.includes("permanence sans planning publié"));
  assert.ok(doc.includes("Arbitrages officiels"));
  assert.ok(doc.includes("@page { size: A4 landscape"));
  assert.ok(doc.includes("Imprimer / Enregistrer en PDF"));
  assert.ok(!doc.includes("<script"));
  assert.deepEqual(shiftWarnings(shift), []);
});
