import assert from "node:assert/strict";
import { test } from "node:test";
import {
  buildFinalStagePlan,
  validateFinalStageSplit,
} from "../.test-dist/src/features/tournaments/domain/finalStageEngine.js";

test("split finals accepts choices of organizer without eliminating every team", () => {
  for (const [main, secondary] of [
    [6, 6],
    [8, 4],
    [4, 8],
    [2, 10],
    [4, 4],
  ]) {
    assert.equal(validateFinalStageSplit(main, secondary, 12, false), true);
    for (const count of [main, secondary]) {
      const plan = buildFinalStagePlan(count);
      assert.equal(
        plan.preliminaryMatches.length + plan.mainBracketSize - 1,
        count - 1,
      );
    }
  }
});
test("split finals rejects over-allocation, one-team brackets, fractions and crossed pools", () => {
  for (const [main, secondary, total] of [
    [8, 6, 12],
    [1, 11, 12],
    [6, 1, 12],
    [4.5, 6, 12],
    [2, 2, 3],
    [0, 4, 12],
  ]) {
    assert.equal(validateFinalStageSplit(main, secondary, total, false), false);
  }
  assert.equal(validateFinalStageSplit(6, 6, 12, true), false);
});
