import assert from "node:assert/strict";
import test from "node:test";
import {
  finalRoundDateWindow,
  finalRoundAvailableSlots,
  validateFullFinalStagePlanning,
} from "../.test-dist/src/features/tournaments/domain/finalStageFullPlanningEngine.js";

test("une série prolongée ne peut pas commencer les finales avant sa propre échéance", () => {
  const node = {
    id: "n",
    seriesId: "S",
    poolEndsOnOverride: "2027-04-10",
    round: "quarterfinal",
    roundNumber: 1,
    displayOrder: 0,
    dependencyNodeIds: [],
    possibleTeamIds: [],
    possibleTeamLabels: [],
    actualMatchId: null,
    teamAId: null,
    teamALabel: null,
    teamBId: null,
    teamBLabel: null,
    locked: false,
  };
  const slots = ["2027-04-10", "2027-04-11"].map((date, i) => ({
    id: String(i),
    resourceId: "court",
    resourceName: "court",
    date,
    startsAt: "18:00",
    endsAt: "19:00",
  }));
  const args = {
    node,
    nodes: [node],
    slots,
    availability: [],
    finalsStartsOn: "2027-04-08",
    finalsEndsOn: "2027-05-04",
  };
  assert.equal(finalRoundDateWindow(args).earliest, "2027-04-11");
  assert.deepEqual(
    finalRoundAvailableSlots(args).candidates.map((s) => s.id),
    ["1"],
  );
  assert.equal(
    validateFullFinalStagePlanning({
      ...args,
      assignments: [{ nodeId: "n", slotId: "0" }],
      allowManualRoundDateOverride: true,
    }).valid,
    false,
  );
  assert.equal(
    validateFullFinalStagePlanning({
      ...args,
      assignments: [{ nodeId: "n", slotId: "1" }],
    }).valid,
    true,
  );
});
