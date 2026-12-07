// Experimental financial evidence validator. Input must come from a trusted
// authenticated provider read, never directly from a webhook or browser.
type Expected = {
  orderId: number;
  checkoutIntentId: number;
  organizationSlug: string;
  amountCents: number;
  environment: "production" | "sandbox";
};
type Result =
  | { kind: "verified"; paymentId: number; orderId: number }
  | { kind: "review" };

function record(value: unknown): Record<string, unknown> | null {
  return value !== null && typeof value === "object" && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : null;
}

function positiveInteger(value: unknown): value is number {
  return (
    typeof value === "number" &&
    Number.isSafeInteger(value) &&
    value > 0 &&
    value <= 2147483647
  );
}

export function verifyHelloAssoTournamentOrder(
  expected: Expected,
  payload: unknown,
): Result {
  const review = { kind: "review" } as const;
  if (
    !positiveInteger(expected.orderId) ||
    !positiveInteger(expected.checkoutIntentId) ||
    !positiveInteger(expected.amountCents) ||
    !/^[A-Za-z0-9][A-Za-z0-9_-]*$/.test(expected.organizationSlug) ||
    (expected.environment !== "production" &&
      expected.environment !== "sandbox")
  ) {
    return review;
  }
  const order = record(payload);
  if (
    !order ||
    order.id !== expected.orderId ||
    order.checkoutIntentId !== expected.checkoutIntentId ||
    order.organizationSlug !== expected.organizationSlug ||
    order.formType !== "Checkout" ||
    !Array.isArray(order.payments) ||
    order.payments.length !== 1
  ) {
    return review;
  }
  const payment = record(order.payments[0]);
  if (
    !payment ||
    !positiveInteger(payment.id) ||
    payment.amount !== expected.amountCents ||
    payment.paymentMeans !== "Card" ||
    payment.type !== "Credit" ||
    payment.state !==
      (expected.environment === "production"
        ? "Authorized"
        : "AuthorizedPreprod") ||
    (payment.refundOperations !== null &&
      (!Array.isArray(payment.refundOperations) ||
        payment.refundOperations.length !== 0)) ||
    !["MoneyIn", "Transfered", "CashedOut"].includes(
      String(payment.cashOutState),
    )
  ) {
    return review;
  }
  // Restrict initial activation to a single full card payment. Installments,
  // tips, currency semantics and provider contract need real fixture checks.
  if (
    (payment.amountTip !== null && payment.amountTip !== 0) ||
    (payment.installmentNumber !== null && payment.installmentNumber !== 1)
  ) {
    return review;
  }
  return {
    kind: "verified",
    paymentId: payment.id,
    orderId: expected.orderId,
  };
}
