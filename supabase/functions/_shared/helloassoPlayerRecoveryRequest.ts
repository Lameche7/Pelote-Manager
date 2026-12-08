// Sandbox-only authenticated review. No expiry, payment creation or mutation.
import { reviewHelloAssoTournamentCheckout } from "./helloassoTournamentCheckoutRecoveryService.js";

type Dependencies = Parameters<typeof reviewHelloAssoTournamentCheckout>[2] & {
  authenticate: (request: Request) => Promise<string | null>;
};

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const json = (value: unknown, status: number) =>
  Response.json(value, {
    status,
    headers: { "Cache-Control": "no-store", "Referrer-Policy": "no-referrer" },
  });

export async function handleHelloAssoPlayerRecoveryRequest(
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
      typeof body.teamId !== "string" ||
      !uuid.test(body.teamId)
    ) {
      return json(unavailable, 400);
    }
    const result = await reviewHelloAssoTournamentCheckout(
      actor,
      body.teamId,
      deps,
    );
    if (result.status === "unavailable") return json(unavailable, 503);
    if (!uuid.test(result.attemptId)) return json(unavailable, 503);
    // All observations, including possible abandonment, are advisory.
    // The browser receives no permission to expire or recreate an attempt.
    return json(
      {
        status:
          result.status === "review_payment"
            ? "payment_review"
            : result.status === "review_abandoned"
              ? "abandonment_review"
              : "pending_verification",
        attemptId: result.attemptId,
      },
      200,
    );
  } catch {
    return json(unavailable, 503);
  }
}
