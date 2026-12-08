// Experimental sandbox route adapter and authenticated read boundary.
import type { PrivateQuery } from "./helloassoPrivateDatabase.js";

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const reasons = new Set([
  "conflicting_attempts",
  "existing_stripe",
  "registration_unavailable",
  "not_configured",
  "connection_unavailable",
]);

export function createHelloAssoPlayerRouteDatabase(query: PrivateQuery) {
  return {
    async resolve(actorId: string, teamId: string): Promise<unknown> {
      if (!uuid.test(actorId) || !uuid.test(teamId))
        throw new Error("Invalid route scope");
      const rows = await query(
        "select pilotoki_payment_private.resolve_sandbox_tournament_payment_route($1::uuid,$2::uuid) as value",
        [actorId, teamId],
      );
      if (rows.length !== 1) throw new Error("Invalid route result");
      return rows[0].value;
    },
  };
}

export function createHelloAssoPlayerDispatchDatabase(query: PrivateQuery) {
  return {
    async resolve(actorId: string, teamId: string): Promise<unknown> {
      if (!uuid.test(actorId) || !uuid.test(teamId))
        throw new Error("Invalid dispatch scope");
      const rows = await query(
        "select pilotoki_payment_private.resolve_sandbox_tournament_payment_dispatch($1::uuid,$2::uuid) as value",
        [actorId, teamId],
      );
      if (rows.length !== 1) throw new Error("Invalid dispatch result");
      return rows[0].value;
    },
  };
}

type Dependencies = {
  enabled: boolean;
  environment: "production" | "sandbox";
  authenticate: (request: Request) => Promise<string | null>;
  resolve: (actorId: string, teamId: string) => Promise<unknown>;
  mixedDispatch?: boolean;
};

const json = (value: unknown, status: number) =>
  Response.json(value, {
    status,
    headers: { "Cache-Control": "no-store", "Referrer-Policy": "no-referrer" },
  });

export async function handleHelloAssoPlayerRouteRequest(
  request: Request,
  deps: Dependencies,
): Promise<Response> {
  const unavailable = { route: "blocked", reason: "unavailable" };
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
      typeof body.teamId !== "string" ||
      !uuid.test(body.teamId)
    ) {
      return json(unavailable, 400);
    }
    const result = await deps.resolve(actor, body.teamId);
    if (result === null) return json(unavailable, 403);
    if (!result || typeof result !== "object" || Array.isArray(result))
      return json(unavailable, 503);
    const row = result as Record<string, unknown>;
    if (
      row.route === "helloasso" &&
      (row.action === "start" || row.action === "review")
    ) {
      return json({ route: "helloasso", action: row.action }, 200);
    }
    if (
      deps.mixedDispatch === true &&
      row.route === "stripe" &&
      row.action === undefined
    ) {
      return json({ route: "stripe" }, 200);
    }
    if (
      deps.mixedDispatch === true &&
      row.route === "blocked" &&
      row.reason === undefined
    ) {
      return json({ route: "blocked" }, 200);
    }
    if (
      row.route === "blocked" &&
      typeof row.reason === "string" &&
      reasons.has(row.reason)
    ) {
      return json({ route: "blocked", reason: row.reason }, 200);
    }
    return json(unavailable, 503);
  } catch {
    return json(unavailable, 503);
  }
}
