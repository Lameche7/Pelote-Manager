// Experimental request boundary. Preparation only; no provider call.
type Dependencies = {
  enabled: boolean;
  environment: "sandbox" | "production";
  authenticate: (request: Request) => Promise<string | null>;
  prepare: (
    actorId: string,
    clubId: string,
    tournamentId: string,
    teamId: string,
    attemptId: string,
  ) => Promise<unknown>;
};

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function json(value: unknown, status: number): Response {
  return Response.json(value, {
    status,
    headers: { "Cache-Control": "no-store", "Referrer-Policy": "no-referrer" },
  });
}

export async function handleHelloAssoTournamentRefundRequest(
  request: Request,
  deps: Dependencies,
): Promise<Response> {
  if (!deps.enabled || deps.environment !== "sandbox") {
    return json({ error: "Refund unavailable" }, 503);
  }
  if (request.method !== "POST")
    return json({ error: "Method not allowed" }, 405);
  if (!request.headers.get("authorization")?.startsWith("Bearer "))
    return json({ error: "Authentication required" }, 401);
  try {
    const actor = await deps.authenticate(request);
    if (!actor || !uuid.test(actor))
      return json({ error: "Authentication required" }, 401);
    const raw = await request.text();
    if (raw.length > 2048) return json({ error: "Invalid request" }, 400);
    let value: unknown;
    try {
      value = JSON.parse(raw);
    } catch {
      return json({ error: "Invalid request" }, 400);
    }
    if (!value || typeof value !== "object" || Array.isArray(value))
      return json({ error: "Invalid request" }, 400);
    const body = value as Record<string, unknown>;
    const { clubId, tournamentId, teamId, attemptId } = body;
    if (
      Object.keys(body).some(
        (key) =>
          !["clubId", "tournamentId", "teamId", "attemptId"].includes(key),
      ) ||
      typeof clubId !== "string" ||
      !uuid.test(clubId) ||
      typeof tournamentId !== "string" ||
      !uuid.test(tournamentId) ||
      typeof teamId !== "string" ||
      !uuid.test(teamId) ||
      typeof attemptId !== "string" ||
      !uuid.test(attemptId)
    ) {
      return json({ error: "Invalid request" }, 400);
    }
    const result = await deps.prepare(
      actor,
      clubId,
      tournamentId,
      teamId,
      attemptId,
    );
    if (result === null) return json({ error: "Refund refused" }, 403);
    if (!result || typeof result !== "object" || Array.isArray(result)) {
      throw new Error("Invalid refund result");
    }
    const row = result as Record<string, unknown>;
    if (
      typeof row.refund_id !== "string" ||
      !uuid.test(row.refund_id) ||
      (row.action !== "prepared" && row.action !== "reconcile")
    ) {
      throw new Error("Invalid refund result");
    }
    // A prepared request is not a submitted or completed refund.
    return json(
      {
        status: row.action === "prepared" ? "prepared" : "reconcile",
        refundId: row.refund_id,
      },
      200,
    );
  } catch {
    return json({ error: "Refund not confirmed" }, 503);
  }
}
