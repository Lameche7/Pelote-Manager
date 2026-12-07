// Experimental read-only provider adapter. Never authorizes a new charge.
type Observation =
  | { kind: "unavailable" }
  | { kind: "no_order" }
  | { kind: "order_present"; orderId: number };

function record(value: unknown): Record<string, unknown> | null {
  return value !== null && typeof value === "object" && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : null;
}

export async function inspectHelloAssoTournamentCheckout(
  input: {
    environment: "production" | "sandbox";
    organizationSlug: string;
    attemptId: string;
    checkoutIntentId: number;
    accessToken: string;
  },
  request: typeof fetch,
): Promise<Observation> {
  const unavailable = { kind: "unavailable" } as const;
  if (
    (input.environment !== "production" && input.environment !== "sandbox") ||
    !/^[A-Za-z0-9][A-Za-z0-9_-]*$/.test(input.organizationSlug) ||
    !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(
      input.attemptId,
    ) ||
    !Number.isSafeInteger(input.checkoutIntentId) ||
    input.checkoutIntentId <= 0 ||
    input.checkoutIntentId > 2147483647 ||
    !input.accessToken.trim() ||
    /\s/.test(input.accessToken)
  ) {
    return unavailable;
  }
  const domain =
    input.environment === "production"
      ? "helloasso.com"
      : "helloasso-sandbox.com";
  try {
    const response = await request(
      `https://api.${domain}/v5/organizations/${encodeURIComponent(input.organizationSlug)}/checkout-intents/${input.checkoutIntentId}`,
      {
        method: "GET",
        redirect: "error",
        headers: {
          Authorization: `Bearer ${input.accessToken}`,
          Accept: "application/json",
        },
        signal: AbortSignal.timeout(10000),
      },
    );
    if (!response.ok) return unavailable;
    const row = record(await response.json());
    if (!row || row.id !== input.checkoutIntentId) return unavailable;
    const metadata = record(
      typeof row.metadata === "string"
        ? JSON.parse(row.metadata)
        : row.metadata,
    );
    if (metadata?.pilotokiTournamentAttemptId !== input.attemptId) {
      return unavailable;
    }
    // Only an explicit null/absent order on a verified intent is an
    // observation of absence. It is not proof of expiration by itself.
    if (row.order === null || row.order === undefined) {
      return { kind: "no_order" };
    }
    const order = record(row.order);
    if (
      !order ||
      typeof order.id !== "number" ||
      !Number.isSafeInteger(order.id) ||
      order.id <= 0 ||
      order.checkoutIntentId !== input.checkoutIntentId ||
      order.organizationSlug !== input.organizationSlug ||
      order.formType !== "Checkout"
    ) {
      return unavailable;
    }
    // Do not infer settlement from the presence of an order.
    return { kind: "order_present", orderId: order.id };
  } catch {
    // No provider data, payer details, or token is exposed.
    return unavailable;
  }
}
