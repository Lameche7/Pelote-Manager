// Experimental webhook hint parser. Incoming notifications are untrusted.
// A hint only schedules verification of a previously stored checkout.
// Never accept amounts, organization, payment status or credentials from it.
export function parseHelloAssoTournamentWebhook(
  payload: unknown,
): { attemptId: string; eventType: "Order" | "Payment" } | null {
  if (!payload || typeof payload !== "object" || Array.isArray(payload)) {
    return null;
  }
  const row = payload as Record<string, unknown>;
  if (row.eventType !== "Order" && row.eventType !== "Payment") return null;
  if (!row.data || typeof row.data !== "object" || Array.isArray(row.data)) {
    return null;
  }
  if (
    !row.metadata ||
    typeof row.metadata !== "object" ||
    Array.isArray(row.metadata)
  ) {
    return null;
  }
  const metadata = row.metadata as Record<string, unknown>;
  const attemptId = metadata.pilotokiTournamentAttemptId;
  if (
    typeof attemptId !== "string" ||
    !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(
      attemptId,
    )
  ) {
    return null;
  }
  return { attemptId: attemptId.toLowerCase(), eventType: row.eventType };
}
