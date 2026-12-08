// Read-only sandbox return lookup. Never trust callback status or amount.
import type { PrivateQuery } from "./helloassoPrivateDatabase.js";

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function createHelloAssoReturnDatabase(query: PrivateQuery) {
  return {
    async lookup(actorId: string, attemptId: string): Promise<unknown> {
      if (!uuid.test(actorId) || !uuid.test(attemptId))
        throw new Error("Invalid return scope");
      const rows = await query(
        "select pilotoki_payment_private.get_sandbox_tournament_payment_return($1::uuid,$2::uuid) as value",
        [actorId, attemptId],
      );
      if (rows.length !== 1) throw new Error("Invalid return result");
      return rows[0].value;
    },
  };
}

type Dependencies = {
  enabled: boolean;
  environment: "sandbox" | "production";
  authenticate: (request: Request) => Promise<string | null>;
  lookup: (actorId: string, attemptId: string) => Promise<unknown>;
};

const json = (value: unknown, status: number) =>
  Response.json(value, {
    status,
    headers: { "Cache-Control": "no-store", "Referrer-Policy": "no-referrer" },
  });

export async function handleHelloAssoTournamentReturnRequest(
  request: Request,
  deps: Dependencies,
): Promise<Response> {
  const unavailable = { status: "unavailable" };
  if (!deps.enabled || deps.environment !== "sandbox")
    return json(unavailable, 503);
  if (request.method !== "POST") return json(unavailable, 405);
  if (!request.headers.get("authorization")?.startsWith("Bearer "))
    return json(unavailable, 401);
  try {
    const actor = await deps.authenticate(request);
    if (!actor || !uuid.test(actor)) return json(unavailable, 401);
    const raw = await request.text();
    if (raw.length > 1024) return json(unavailable, 400);
    let value: unknown;
    try {
      value = JSON.parse(raw);
    } catch {
      return json(unavailable, 400);
    }
    if (!value || typeof value !== "object" || Array.isArray(value))
      return json(unavailable, 400);
    const body = value as Record<string, unknown>;
    if (
      Object.keys(body).length !== 1 ||
      typeof body.attemptId !== "string" ||
      !uuid.test(body.attemptId)
    ) {
      return json(unavailable, 400);
    }
    const result = await deps.lookup(actor, body.attemptId);
    if (result === null) return json(unavailable, 403);
    if (!result || typeof result !== "object" || Array.isArray(result))
      return json(unavailable, 503);
    const row = result as Record<string, unknown>;
    if (
      typeof row.team_id !== "string" ||
      !uuid.test(row.team_id) ||
      typeof row.tournament_id !== "string" ||
      !uuid.test(row.tournament_id) ||
      typeof row.status !== "string" ||
      ![
        "confirmed",
        "refunded",
        "not_completed",
        "pending_verification",
      ].includes(row.status)
    ) {
      return json(unavailable, 503);
    }
    return json(
      {
        environment: "sandbox",
        teamId: row.team_id,
        tournamentId: row.tournament_id,
        status: row.status,
      },
      200,
    );
  } catch {
    return json(unavailable, 503);
  }
}
