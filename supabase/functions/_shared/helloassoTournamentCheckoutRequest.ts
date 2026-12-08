// Experimental authenticated sandbox-only checkout boundary. No live endpoint.
import { startHelloAssoTournamentCheckout } from "./helloassoTournamentCheckoutService.js";

type Dependencies = Parameters<typeof startHelloAssoTournamentCheckout>[2] & {
  authenticate: (request: Request) => Promise<string | null>;
};

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const json = (value: unknown, status: number) =>
  Response.json(value, {
    status,
    headers: { "Cache-Control": "no-store", "Referrer-Policy": "no-referrer" },
  });

export async function handleHelloAssoTournamentCheckoutRequest(
  request: Request,
  deps: Dependencies,
): Promise<Response> {
  if (!deps.enabled || deps.environment !== "sandbox") {
    return json({ status: "unavailable" }, 503);
  }
  if (request.method !== "POST") return json({ status: "unavailable" }, 405);
  if (!request.headers.get("authorization")?.startsWith("Bearer "))
    return json({ status: "unavailable" }, 401);
  try {
    const actor = await deps.authenticate(request);
    if (!actor || !uuid.test(actor))
      return json({ status: "unavailable" }, 401);
    const raw = await request.text();
    if (raw.length > 1024) return json({ status: "unavailable" }, 400);
    let value: unknown;
    try {
      value = JSON.parse(raw);
    } catch {
      return json({ status: "unavailable" }, 400);
    }
    if (!value || typeof value !== "object" || Array.isArray(value))
      return json({ status: "unavailable" }, 400);
    const body = value as Record<string, unknown>;
    if (
      Object.keys(body).length !== 1 ||
      typeof body.teamId !== "string" ||
      !uuid.test(body.teamId)
    ) {
      return json({ status: "unavailable" }, 400);
    }
    const result = await startHelloAssoTournamentCheckout(
      actor,
      body.teamId,
      deps,
    );
    if (result.status === "unavailable") return json(result, 503);
    if (!uuid.test(result.attemptId))
      return json({ status: "unavailable" }, 503);
    if (result.status === "reconcile") {
      return json({ status: "reconcile", attemptId: result.attemptId }, 200);
    }
    return json(
      {
        status: "redirect",
        attemptId: result.attemptId,
        redirectUrl: result.redirectUrl,
      },
      200,
    );
  } catch {
    return json({ status: "unavailable" }, 503);
  }
}
