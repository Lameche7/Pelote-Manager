// Experimental checkout transport. No live caller or automatic retry.
export async function createHelloAssoTournamentCheckout(
  input: {
    environment: "production" | "sandbox";
    organizationSlug: string;
    attemptId: string;
    amountCents: number;
    accessToken: string;
  },
  request: typeof fetch,
): Promise<{ checkoutIntentId: number; redirectUrl: string }> {
  if (
    (input.environment !== "production" && input.environment !== "sandbox") ||
    !/^[A-Za-z0-9][A-Za-z0-9_-]*$/.test(input.organizationSlug) ||
    !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(
      input.attemptId,
    ) ||
    !Number.isSafeInteger(input.amountCents) ||
    input.amountCents <= 0 ||
    input.amountCents > 2147483647 ||
    !input.accessToken.trim() ||
    /\s/.test(input.accessToken)
  ) {
    throw new Error("Invalid HelloAsso checkout configuration");
  }
  const domain =
    input.environment === "production"
      ? "helloasso.com"
      : "helloasso-sandbox.com";
  // Callback paths are reserved for the future partner-only return handler.
  // Never accept a browser-supplied return URL or treat a return as payment.
  const callback = new URL(
    "https://app.pelotemanager.fr/helloasso/tournament-return",
  );
  callback.searchParams.set("attempt", input.attemptId);
  const returnUrl = callback.toString();
  try {
    const response = await request(
      `https://api.${domain}/v5/organizations/${encodeURIComponent(input.organizationSlug)}/checkout-intents`,
      {
        method: "POST",
        redirect: "error",
        headers: {
          Authorization: `Bearer ${input.accessToken}`,
          "Content-Type": "application/json",
          Accept: "application/json",
        },
        body: JSON.stringify({
          totalAmount: input.amountCents,
          initialAmount: input.amountCents,
          itemName: "Inscription au tournoi - Pilotoki",
          backUrl: returnUrl,
          errorUrl: returnUrl,
          returnUrl,
          containsDonation: false,
          metadata: { pilotokiTournamentAttemptId: input.attemptId },
        }),
        signal: AbortSignal.timeout(10000),
      },
    );
    if (!response.ok) throw new Error("Provider rejected checkout");
    const data: unknown = await response.json();
    if (!data || typeof data !== "object" || Array.isArray(data)) {
      throw new Error("Invalid checkout response");
    }
    const row = data as Record<string, unknown>;
    if (
      typeof row.id !== "number" ||
      !Number.isSafeInteger(row.id) ||
      row.id <= 0 ||
      typeof row.redirectUrl !== "string"
    ) {
      throw new Error("Invalid checkout response");
    }
    const url = new URL(row.redirectUrl);
    if (
      url.protocol !== "https:" ||
      (url.hostname !== domain && url.hostname !== `www.${domain}`) ||
      url.username ||
      url.password ||
      url.port
    ) {
      throw new Error("Untrusted checkout redirect");
    }
    return { checkoutIntentId: row.id, redirectUrl: url.toString() };
  } catch {
    // The provider may have accepted the request before a timeout.
    // The caller must retain the attempt and reconcile; never retry blindly.
    throw new Error("HelloAsso checkout outcome requires reconciliation");
  }
}
