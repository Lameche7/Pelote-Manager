// Experimental webhook ingestion service. No live endpoint is installed.
// Authentication and request size/rate limits belong to the future endpoint.
import { parseHelloAssoTournamentWebhook } from "./helloassoTournamentWebhookHint.js";

export async function ingestHelloAssoTournamentWebhook(
  payload: unknown,
  deps: {
    enabled: boolean;
    environment: "production" | "sandbox";
    enqueue: (
      attemptId: string,
      environment: "production" | "sandbox",
      eventType: "Order" | "Payment",
    ) => Promise<boolean>;
  },
): Promise<"accepted" | "ignored" | "retry"> {
  if (
    !deps.enabled ||
    (deps.environment !== "production" && deps.environment !== "sandbox")
  ) {
    return "ignored";
  }
  const hint = parseHelloAssoTournamentWebhook(payload);
  if (!hint) return "ignored";
  try {
    await deps.enqueue(hint.attemptId, deps.environment, hint.eventType);
    // Do not distinguish known and unknown attempt IDs to external callers.
    return "accepted";
  } catch {
    // The future endpoint must return a retryable failure, not acknowledge
    // a notification whose queue insertion could not be confirmed.
    return "retry";
  }
}
