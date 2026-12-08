// Experimental authenticated sandbox submission. No deployed endpoint.
// MFA requirements must be validated before any real refund activation.
import type { executeHelloAssoTournamentRefund } from "./helloassoTournamentRefundService.js";

type Dependencies = {
  enabled: boolean;
  environment: "sandbox" | "production";
  authenticate: (request: Request) => Promise<string | null>;
  execute: (
    actorId: string,
    refundId: string,
    clubId: string,
  ) => ReturnType<typeof executeHelloAssoTournamentRefund>;
};

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function json(value: unknown, status: number) {
  return Response.json(value, {
    status,
    headers: { "Cache-Control": "no-store" },
  });
}

export async function handleSandboxHelloAssoRefundSubmission(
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
      Object.keys(body).length !== 2 ||
      typeof body.refundId !== "string" ||
      !uuid.test(body.refundId) ||
      typeof body.clubId !== "string" ||
      !uuid.test(body.clubId)
    ) {
      return json(unavailable, 400);
    }
    const result = await deps.execute(actor, body.refundId, body.clubId);
    if (result === "disabled" || result === "unavailable")
      return json(unavailable, 503);
    // Even pending means submitted, never completed. No automatic retry.
    return json(
      { status: result === "pending" ? "pending" : "reconcile" },
      200,
    );
  } catch {
    return json({ status: "reconcile" }, 503);
  }
}
