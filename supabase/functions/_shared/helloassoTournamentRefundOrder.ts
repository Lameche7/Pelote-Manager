// Experimental independent order verification. Read-only, no live wiring.
type Expected = {
  environment: "production" | "sandbox";
  organizationSlug: string;
  orderId: number;
  paymentId: number;
  amountCents: number;
  providerRefundId: number;
  accessToken: string;
};

const positive = (value: number) =>
  Number.isSafeInteger(value) && value > 0 && value <= 2147483647;

function record(value: unknown): Record<string, unknown> | null {
  return value && typeof value === "object" && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : null;
}

export async function verifyHelloAssoRefundOrder(
  expected: Expected,
  request: typeof fetch,
): Promise<boolean> {
  if (
    (expected.environment !== "production" &&
      expected.environment !== "sandbox") ||
    !/^[A-Za-z0-9][A-Za-z0-9_-]*$/.test(expected.organizationSlug) ||
    ![
      expected.orderId,
      expected.paymentId,
      expected.amountCents,
      expected.providerRefundId,
    ].every(positive) ||
    typeof expected.accessToken !== "string" ||
    !expected.accessToken ||
    /\s/.test(expected.accessToken)
  ) {
    return false;
  }
  const host =
    expected.environment === "production"
      ? "api.helloasso.com"
      : "api.helloasso-sandbox.com";
  try {
    const response = await request(
      `https://${host}/v5/orders/${expected.orderId}`,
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
    if (!response.ok) return false;
    const order = record(await response.json());
    if (
      !order ||
      order.id !== expected.orderId ||
      order.organizationSlug !== expected.organizationSlug ||
      order.formType !== "Checkout" ||
      !Array.isArray(order.payments) ||
      order.payments.length !== 1
    ) {
      return false;
    }
    const payment = record(order.payments[0]);
    if (
      !payment ||
      payment.id !== expected.paymentId ||
      payment.amount !== expected.amountCents ||
      payment.type !== "Credit" ||
      payment.state !== "Refunded" ||
      !Array.isArray(payment.refundOperations) ||
      payment.refundOperations.length !== 1
    ) {
      return false;
    }
    const refund = record(payment.refundOperations[0]);
    return (
      refund !== null &&
      refund.id === expected.providerRefundId &&
      refund.amount === expected.amountCents &&
      refund.amountTip === 0 &&
      (refund.status === "Processed" || refund.status === "PROCESSED")
    );
  } catch {
    return false;
  }
}
