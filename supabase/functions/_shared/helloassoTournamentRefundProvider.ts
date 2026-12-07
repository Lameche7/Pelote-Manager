// Experimental refund transport. No live endpoint or credentials are wired.
// A successful HTTP response is not proof of a completed refund.
type RefundInput = {
  enabled: boolean;
  environment: "production" | "sandbox";
  paymentId: number;
  amountCents: number;
  accessToken: string;
};

export async function submitHelloAssoTournamentRefund(
  input: RefundInput,
  request: typeof fetch,
): Promise<"disabled" | "invalid" | "pending" | "uncertain"> {
  if (!input.enabled) return "disabled";
  if (
    (input.environment !== "production" && input.environment !== "sandbox") ||
    !Number.isSafeInteger(input.paymentId) ||
    input.paymentId < 1 ||
    input.paymentId > 2147483647 ||
    !Number.isSafeInteger(input.amountCents) ||
    input.amountCents < 1 ||
    input.amountCents > 2147483647 ||
    typeof input.accessToken !== "string" ||
    !input.accessToken ||
    /\s/.test(input.accessToken)
  ) {
    return "invalid";
  }
  const host =
    input.environment === "production"
      ? "api.helloasso.com"
      : "api.helloasso-sandbox.com";
  const url = new URL(`https://${host}/v5/payments/${input.paymentId}/refund`);
  // Full refund: omit amount as required by the provider contract.
  url.searchParams.set("cancelOrder", "false");
  url.searchParams.set("sendRefundMail", "true");
  try {
    const response = await request(url.toString(), {
      method: "POST",
      redirect: "error",
      headers: {
        Authorization: `Bearer ${input.accessToken}`,
        Accept: "application/json",
      },
      signal: AbortSignal.timeout(10000),
    });
    // Even a rejection is reconciled independently. Never repeat the POST.
    return response.ok ? "pending" : "uncertain";
  } catch {
    return "uncertain";
  }
}
