// Experimental refund reconciliation. No live endpoint or scheduler.
import { inspectHelloAssoTournamentRefund } from "./helloassoTournamentRefundInspection.js";
import { verifyHelloAssoRefundOrder } from "./helloassoTournamentRefundOrder.js";

type Environment = "production" | "sandbox";
type Refund = {
  refundId: string;
  submissionId: string;
  clubId: string;
  credentialRef: string;
  environment: Environment;
  organizationSlug: string;
  orderId: number;
  paymentId: number;
  amountCents: number;
};
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export async function reconcileHelloAssoTournamentRefund(
  refundId: string,
  clubId: string,
  deps: {
    enabled: boolean;
    environment: Environment;
    load: (
      refundId: string,
      clubId: string,
      environment: Environment,
    ) => Promise<Refund | null>;
    openAccessToken: (refund: Refund) => Promise<string>;
    confirm: (
      refund: Refund,
      providerRefundId: number,
      observedAt: string,
    ) => Promise<boolean>;
    request: typeof fetch;
    now: () => number;
  },
): Promise<"disabled" | "review" | "confirmed"> {
  if (!deps.enabled) return "disabled";
  if (
    !uuid.test(refundId) ||
    !uuid.test(clubId) ||
    (deps.environment !== "production" && deps.environment !== "sandbox")
  ) {
    return "review";
  }
  try {
    const refund = await deps.load(refundId, clubId, deps.environment);
    if (
      !refund ||
      refund.refundId !== refundId ||
      refund.clubId !== clubId ||
      refund.environment !== deps.environment ||
      !uuid.test(refund.submissionId) ||
      !uuid.test(refund.credentialRef)
    ) {
      return "review";
    }
    const accessToken = await deps.openAccessToken(refund);
    const started = deps.now();
    const evidence = await inspectHelloAssoTournamentRefund(
      { ...refund, accessToken },
      deps.request,
    );
    if (evidence.kind !== "verified") return "review";
    if (
      !(await verifyHelloAssoRefundOrder(
        { ...refund, accessToken, providerRefundId: evidence.providerRefundId },
        deps.request,
      ))
    ) {
      return "review";
    }
    const observed = deps.now();
    if (
      !Number.isFinite(started) ||
      !Number.isFinite(observed) ||
      observed < started ||
      observed - started > 30000
    ) {
      return "review";
    }
    return (await deps.confirm(
      refund,
      evidence.providerRefundId,
      new Date(observed).toISOString(),
    ))
      ? "confirmed"
      : "review";
  } catch {
    return "review";
  }
}
