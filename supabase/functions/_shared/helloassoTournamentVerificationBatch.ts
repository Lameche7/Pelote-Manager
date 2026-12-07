// Experimental batch orchestration. No scheduler or financial writes.
// The verifier may acknowledge only after a durable, authoritative outcome.
import type { createHelloAssoTournamentWebhookDatabase } from "./helloassoTournamentWebhookDatabase.js";

type Queue = ReturnType<typeof createHelloAssoTournamentWebhookDatabase>;
type Claim = Awaited<ReturnType<Queue["claim"]>>[number];

export async function runHelloAssoTournamentVerificationBatch(config: {
  enabled: boolean;
  environment: "production" | "sandbox";
  limit: number;
  queue: Pick<Queue, "claim" | "finish">;
  verify: (
    claim: Claim,
    environment: "production" | "sandbox",
  ) => Promise<"complete" | "retry">;
}) {
  const counts = { completed: 0, deferred: 0, stale: 0, errors: 0 };
  if (!config.enabled) return { enabled: false, processed: 0, counts };
  if (
    (config.environment !== "production" &&
      config.environment !== "sandbox") ||
    !Number.isSafeInteger(config.limit) ||
    config.limit < 1 ||
    config.limit > 10
  ) {
    throw new Error("Invalid verification batch configuration");
  }
  const claims = await config.queue.claim(config.environment, config.limit);
  if (
    claims.length > config.limit ||
    new Set(claims.map((claim) => claim.attemptId)).size !== claims.length
  ) {
    throw new Error("Invalid verification batch claims");
  }
  // Run a bounded batch concurrently so later claims do not spend their
  // two-minute lease waiting for earlier network calls.
  await Promise.all(
    claims.map(async (claim) => {
      let complete = false;
      try {
        complete =
          (await config.verify(claim, config.environment)) === "complete";
      } catch {
        counts.errors++;
      }
      try {
        if (!(await config.queue.finish(claim, complete))) {
          counts.stale++;
        } else if (complete) {
          counts.completed++;
        } else {
          counts.deferred++;
        }
      } catch {
        // Leave the lease to expire. Never remove an unacknowledged task.
        counts.errors++;
      }
    }),
  );
  return { enabled: true, processed: claims.length, counts };
}
