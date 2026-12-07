import assert from "node:assert/strict";
import { test } from "node:test";
import { runHelloAssoTournamentVerificationBatch as run } from "../.test-dist/supabase/functions/_shared/helloassoTournamentVerificationBatch.js";

const claims = Array.from({ length: 4 }, (_, i) => ({
  attemptId: `attempt-${i}`,
  claimId: `claim-${i}`,
  generation: 1,
}));

test("bounded batch isolates errors and acknowledges only completed checks", async () => {
  const calls = [];
  const result = await run({
    enabled: true,
    environment: "sandbox",
    limit: 4,
    queue: {
      claim: async (environment, limit) => {
        assert.equal(environment, "sandbox");
        assert.equal(limit, 4);
        return claims;
      },
      finish: async (claim, complete) => {
        calls.push([claim.attemptId, complete]);
        return claim !== claims[3];
      },
    },
    verify: async (claim, environment) => {
      assert.equal(environment, "sandbox");
      if (claim === claims[1]) throw new Error("fixture unavailable");
      return claim === claims[2] ? "retry" : "complete";
    },
  });
  assert.deepEqual(result, {
    enabled: true,
    processed: 4,
    counts: { completed: 1, deferred: 2, stale: 1, errors: 1 },
  });
  assert.deepEqual(calls.sort(), [
    ["attempt-0", true],
    ["attempt-1", false],
    ["attempt-2", false],
    ["attempt-3", true],
  ]);
});

test("disabled batch does not touch queue or provider", async () => {
  const forbidden = async () => assert.fail("Unexpected operation");
  const result = await run({
    enabled: false,
    environment: "production",
    limit: 4,
    queue: { claim: forbidden, finish: forbidden },
    verify: forbidden,
  });
  assert.equal(result.processed, 0);
});

test("invalid or duplicate batches never reach the verifier", async () => {
  const forbidden = async () => assert.fail("Unexpected operation");
  for (const [limit, rows] of [
    [11, []],
    [1, claims],
    [2, [claims[0], claims[0]]],
  ]) {
    await assert.rejects(
      run({
        enabled: true,
        environment: "sandbox",
        limit,
        queue: { claim: async () => rows, finish: forbidden },
        verify: forbidden,
      }),
    );
  }
});

test("failed acknowledgment does not stop another verification", async () => {
  const result = await run({
    enabled: true,
    environment: "production",
    limit: 2,
    queue: {
      claim: async () => claims.slice(0, 2),
      finish: async (claim) => {
        if (claim === claims[0]) throw new Error("fixture database outage");
        return true;
      },
    },
    verify: async () => "complete",
  });
  assert.deepEqual(result.counts, {
    completed: 1,
    deferred: 0,
    stale: 0,
    errors: 1,
  });
});
