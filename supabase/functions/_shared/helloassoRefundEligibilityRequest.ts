// Experimental authenticated sandbox-only eligibility lookup, not a live endpoint.
type Dependencies = {
  enabled: boolean;
  environment: "sandbox" | "production";
  authenticate: (request: Request) => Promise<string | null>;
  list: (
    actorId: string,
    clubId: string,
    tournamentId: string,
    teamId: string,
  ) => Promise<unknown>;
};

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const json = (value: unknown, status: number) =>
  Response.json(value, {
    status,
    headers: { "Cache-Control": "no-store", "Referrer-Policy": "no-referrer" },
  });

export async function handleHelloAssoRefundEligibilityRequest(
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
    const { clubId, tournamentId, teamId } = body;
    if (
      Object.keys(body).some(
        (key) => !["clubId", "tournamentId", "teamId"].includes(key),
      ) ||
      typeof clubId !== "string" ||
      !uuid.test(clubId) ||
      typeof tournamentId !== "string" ||
      !uuid.test(tournamentId) ||
      typeof teamId !== "string" ||
      !uuid.test(teamId)
    ) {
      return json({ error: "Invalid request" }, 400);
    }
    const result = await deps.list(actor, clubId, tournamentId, teamId);
    if (result === null) return json({ error: "Access denied" }, 403);
    if (!Array.isArray(result) || result.length > 1)
      throw new Error("Invalid source list");
    const sources = result.map((row: Record<string, unknown>) => {
      if (
        !row ||
        typeof row.attempt_id !== "string" ||
        !uuid.test(row.attempt_id) ||
        typeof row.amount_cents !== "number" ||
        !Number.isSafeInteger(row.amount_cents) ||
        row.amount_cents <= 0 ||
        row.amount_cents > 2147483647 ||
        row.environment !== "sandbox"
      ) {
        throw new Error("Invalid refund source");
      }
      return {
        attemptId: row.attempt_id,
        amountCents: row.amount_cents,
        environment: "sandbox",
      };
    });
    return json({ sources }, 200);
  } catch {
    return json({ error: "Eligibility unavailable" }, 503);
  }
}
