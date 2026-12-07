import assert from "node:assert/strict";
import { test } from "node:test";
import { ingestHelloAssoTournamentWebhook as ingest } from "../.test-dist/supabase/functions/_shared/helloassoTournamentWebhookIngestion.js";

const attemptId = "00000000-0000-0000-0000-000000000001";
const payload = {
  eventType: "Payment",
  metadata: { pilotokiTournamentAttemptId: attemptId },
  data: { amount: 3000, state: "Authorized", organizationSlug: "other" },
  environment: "production",
};

test("ingestion only forwards the hint and trusted environment", async () => {
  for (const exists of [true, false]) {
    const calls = [];
    assert.equal(
      await ingest(payload, {
        enabled: true,
        environment: "sandbox",
        enqueue: async (...args) => {
          calls.push(args);
          return exists;
        },
      }),
      "accepted",
    );
    assert.deepEqual(calls, [[attemptId, "sandbox", "Payment"]]);
  }
});

test("disabled or unrelated notifications never reach the queue", async () => {
  for (const [body, enabled] of [
    [payload, false],
    [{ eventType: "Order", data: {} }, true],
    [null, true],
  ]) {
    assert.equal(
      await ingest(body, {
        enabled,
        environment: "production",
        enqueue: async () => assert.fail("Unexpected enqueue"),
      }),
      "ignored",
    );
  }
});

test("database failure produces a retryable outcome", async () => {
  assert.equal(
    await ingest(payload, {
      enabled: true,
      environment: "sandbox",
      enqueue: async () => {
        throw new Error("Synthetic outage");
      },
    }),
    "retry",
  );
});
