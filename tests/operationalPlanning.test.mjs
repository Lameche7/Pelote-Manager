import assert from "node:assert/strict";
import test from "node:test";
import {
  draftKey,
  operationalConstraints,
  restorePlanningDraft,
  serializePlanningDraft,
} from "../.test-dist/src/features/tournaments/domain/operationalPlanning.js";
import {
  generateAdvancedPlanningProposal,
  validatePlanning,
} from "../.test-dist/src/features/tournaments/domain/planningEngine.js";

function fixture(id, playerId) {
  const match = {
    id,
    seriesId: id,
    poolId: id,
    teamAId: id + "a",
    teamBId: id + "b",
    displayOrder: 0,
  };
  const slot = {
    id,
    resourceId: id,
    resourceName: id,
    date: "2027-01-05",
    startsAt: "18:00",
    endsAt: "19:00",
  };
  return {
    tournament: { minimumRestMinutes: 0 },
    matches: [match],
    slots: [slot],
    availability: [match.teamAId, match.teamBId].map((teamId) => ({
      teamId,
      slots: [slot],
    })),
    playerIdsByTeam: new Map([[match.teamAId, [playerId]]]),
    planning: [],
  };
}

test("les vrais identifiants de joueurs et terrains restent actifs en calcul conjoint", () => {
  const a = fixture("a", "same-player"),
    b = fixture("b", "same-player");
  const constraints = operationalConstraints([a, b]);
  assert.equal(
    validatePlanning({
      ...constraints,
      assignments: [
        { matchId: "a", slotId: "a" },
        { matchId: "b", slotId: "b" },
      ],
    }).valid,
    false,
  );
  assert.equal(
    validatePlanning({
      ...constraints,
      assignments: [{ matchId: "a", slotId: "b" }],
    }).valid,
    false,
  );
});

test("le brouillon incomplet est restauré seulement sur une base officielle inchangée", () => {
  const a = fixture("a", "player1"),
    b = fixture("b", "player2");
  const workspace = {
    ...a,
    matches: [...a.matches, ...b.matches],
    slots: [...a.slots, ...b.slots],
    availability: [...a.availability, ...b.availability],
    playerIdsByTeam: new Map([...a.playerIdsByTeam, ...b.playerIdsByTeam]),
  };
  const assignments = [{ matchId: "a", slotId: "a" }];
  const raw = serializePlanningDraft(workspace, assignments);
  assert.deepEqual(restorePlanningDraft(workspace, raw), {
    assignments,
    stale: false,
  });
  assert.equal(
    restorePlanningDraft(
      { ...workspace, planning: [{ matchId: "b", slotId: "b" }] },
      raw,
    ).stale,
    true,
  );
  assert.equal(
    restorePlanningDraft({ ...workspace, slots: [] }, raw).stale,
    true,
  );
  assert.notEqual(draftKey("a", "club", "t"), draftKey("b", "club", "t"));
});

test("dates de fin indépendantes : anticipation, date générale et prolongation dans le moteur réel", () => {
  const fixtures = [
    fixture("short", "one"),
    fixture("default", "two"),
    fixture("long", "three"),
  ];
  const [short, normal, late] = ["2027-04-04", "2027-04-07", "2027-04-10"].map(
    (date, i) => ({
      id: "slot" + i,
      resourceId: "court",
      resourceName: "court",
      date,
      startsAt: "18:00",
      endsAt: "19:00",
    }),
  );
  const workspace = {
    tournament: { minimumRestMinutes: 0, poolEndsOn: "2027-04-07" },
    series: [
      { id: "short", poolEndsOnOverride: "2027-04-04" },
      { id: "default" },
      { id: "long", poolEndsOnOverride: "2027-04-10" },
    ],
    matches: fixtures.flatMap((x) => x.matches),
    slots: [short, normal, late],
    availability: fixtures.flatMap((x, i) =>
      x.availability.map((t) => ({ ...t, slots: [[short, normal, late][i]] })),
    ),
    playerIdsByTeam: new Map(fixtures.flatMap((x) => [...x.playerIdsByTeam])),
    planning: [],
  };
  const constraints = operationalConstraints([workspace]);
  assert.deepEqual(
    [...constraints.allowedSlotIdsByMatch.get("short")],
    ["slot0"],
  );
  assert.deepEqual(
    [...constraints.allowedSlotIdsByMatch.get("default")],
    ["slot0", "slot1"],
  );
  assert.deepEqual(
    [...constraints.allowedSlotIdsByMatch.get("long")],
    ["slot0", "slot1", "slot2"],
  );
  const result = generateAdvancedPlanningProposal(constraints);
  assert.equal(result.assignments.length, 3);
  assert.equal(
    validatePlanning({ ...constraints, assignments: result.assignments }).valid,
    true,
  );
  assert.equal(
    validatePlanning({
      ...constraints,
      assignments: [{ matchId: "short", slotId: "slot2" }],
    }).valid,
    false,
  );
  const draft = serializePlanningDraft(workspace, result.assignments);
  const changed = {
    ...workspace,
    series: workspace.series.map((s) =>
      s.id === "long" ? { ...s, poolEndsOnOverride: null } : s,
    ),
  };
  assert.equal(restorePlanningDraft(changed, draft).stale, true);
});
