// Experimental request boundary. Not an exposed Edge Function.
import type { createHelloAssoActivityPreferencesDatabase } from "./helloassoActivityPreferencesDatabase.js";

type Dependencies = ReturnType<
  typeof createHelloAssoActivityPreferencesDatabase
> & {
  enabled: boolean;
  environment: "sandbox" | "production";
  authenticate: (request: Request) => Promise<string | null>;
};
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function json(value: unknown, status: number): Response {
  return Response.json(value, {
    status,
    headers: { "Cache-Control": "no-store", "Referrer-Policy": "no-referrer" },
  });
}

export async function handleHelloAssoActivityPreferencesRequest(
  request: Request,
  deps: Dependencies,
): Promise<Response> {
  if (!deps.enabled) return json({ error: "Preferences unavailable" }, 503);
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
    if (
      Object.keys(body).some((key) => key !== "action" && key !== "clubId") ||
      typeof body.clubId !== "string" ||
      !uuid.test(body.clubId) ||
      (body.action !== "read" &&
        body.action !== "setSandboxTournamentHelloAsso" &&
        body.action !== "clearSandboxTournamentHelloAsso")
    ) {
      return json({ error: "Invalid request" }, 400);
    }
    if (deps.environment !== "sandbox" && deps.environment !== "production")
      return json({ error: "Preferences unavailable" }, 503);
    if (body.action !== "read") {
      if (deps.environment !== "sandbox")
        return json({ error: "Production writes disabled" }, 403);
      const saved =
        body.action === "clearSandboxTournamentHelloAsso"
          ? await deps.clearSandboxTournamentHelloAsso(actor, body.clubId)
          : await deps.setSandboxTournamentHelloAsso(actor, body.clubId);
      return saved === true
        ? json({ saved: true, environment: "sandbox" }, 200)
        : json({ error: "Preference not saved" }, 403);
    }
    const preferences = await deps.read(actor, body.clubId, deps.environment);
    if (preferences === null) return json({ error: "Access denied" }, 403);
    const safe: Record<string, string> = {};
    for (const activity of ["tournament", "licence", "reservation"] as const) {
      const provider = preferences[activity];
      if (provider === "stripe" || provider === "helloasso")
        safe[activity] = provider;
    }
    return json({ environment: deps.environment, preferences: safe }, 200);
  } catch {
    return json({ error: "Preferences unavailable" }, 503);
  }
}
