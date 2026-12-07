// Experimental read-only refund verification. No live credentials or scheduler.
type Expected = {
  environment: "production" | "sandbox";
  paymentId: number;
  amountCents: number;
  accessToken: string;
};
type Observation =
  | { kind: "verified"; providerRefundId: number }
  | { kind: "review" };
const positive = (value: unknown): value is number =>
  typeof value === "number" &&
  Number.isSafeInteger(value) &&
  value > 0 &&
  value <= 2147483647;
function record(value: unknown): Record<string, unknown> | null {
  return value && typeof value === "object" && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : null;
}

export async function inspectHelloAssoTournamentRefund(
  expected: Expected,
  request: typeof fetch,
): Promise<Observation> {
  const review = { kind: "review" } as const;
  if (
    (expected.environment !== "production" &&
      expected.environment !== "sandbox") ||
    !positive(expected.paymentId) ||
    !positive(expected.amountCents) ||
    typeof expected.accessToken !== "string" ||
    !expected.accessToken ||
    /\s/.test(expected.accessToken)
  ) {
    return review;
  }
  const host =
    expected.environment === "production"
      ? "api.helloasso.com"
      : "api.helloasso-sandbox.com";
  try {
    const response = await request(
      `https://${host}/v5/payments/${expected.paymentId}`,
      {
        method: "GET",
        redirect: "error",
        headers: {
          Authorization: `Bearer ${expected.accessToken}`,
          Accept: "application/json",
        },
        signal: AbortSignal.timeout(10000),
      },
    );
    if (!response.ok) return review;
    const payment = record(await response.json());
    if (
      !payment ||
      payment.id !== expected.paymentId ||
      payment.amount !== expected.amountCents ||
      payment.paymentMeans !== "Card" ||
      payment.state !== "Refunded" ||
      !Array.isArray(payment.refundOperations) ||
      payment.refundOperations.length !== 1
    ) {
      return review;
    }
    const refund = record(payment.refundOperations[0]);
    if (
      !refund ||
      !positive(refund.id) ||
      refund.amount !== expected.amountCents ||
      (refund.status !== "Processed" && refund.status !== "PROCESSED")
    ) {
      return review;
    }
    // This is payment-level evidence only. A future trusted caller must also
    // verify the original organization/order and bind the SQL submission.
    return { kind: "verified", providerRefundId: refund.id };
  } catch {
    return review;
  }
}
