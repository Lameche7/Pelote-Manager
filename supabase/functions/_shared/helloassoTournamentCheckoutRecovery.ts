// Experimental recovery decision only. No database mutation or live request.
// A missing order is not proof of failure before the provider's abandonment
// window. Never recreate an attempt whose provider identifier is unknown.
export function decideHelloAssoCheckoutRecovery(input: {
  status: string;
  checkoutIntentId: number | null;
  createdAt: number;
  now: number;
  observation: "not_checked" | "unavailable" | "no_order" | "order_present";
}): "verify" | "wait" | "review_abandoned" | "review_payment" | "blocked" {
  if (
    !Number.isSafeInteger(input.createdAt) ||
    !Number.isSafeInteger(input.now) ||
    input.createdAt < 0 ||
    input.now < input.createdAt ||
    input.checkoutIntentId === null ||
    !Number.isSafeInteger(input.checkoutIntentId) ||
    input.checkoutIntentId <= 0
  ) {
    return "blocked";
  }
  if (input.status === "paid" || input.status === "refunded") {
    return "review_payment";
  }
  if (
    input.status !== "creating" &&
    input.status !== "open" &&
    input.status !== "processing" &&
    input.status !== "uncertain"
  ) {
    return "blocked";
  }
  if (input.observation === "order_present") return "review_payment";
  if (input.observation !== "no_order") return "verify";
  // A read-only recommendation, not permission to expire or charge.
  // The actual provider observation must be fresh and scoped to this intent.
  if (input.now - input.createdAt < 45 * 60 * 1000) return "wait";
  return "review_abandoned";
}
