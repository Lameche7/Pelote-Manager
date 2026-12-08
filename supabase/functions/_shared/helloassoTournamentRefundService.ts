// Experimental orchestration. No live endpoint or database grants.
import { submitHelloAssoTournamentRefund } from "./helloassoTournamentRefundProvider.js";

type Environment = "production" | "sandbox";
type Claim = {
  refundId: string;
  submissionId: string;
  attemptId: string;
  clubId: string;
  environment: Environment;
  organizationSlug: string;
  credentialRef: string;
  paymentId: number;
  amountCents: number;
};
type Outcome = "pending" | "uncertain";
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export async function executeHelloAssoTournamentRefund(
  actorId: string,
  refundId: string,
  clubId: string,
  deps: {
    enabled: boolean;
    environment: Environment;
    claim: (
      refundId: string,
      actorId: string,
      clubId: string,
      environment: Environment,
    ) => Promise<Claim | null>;
    openAccessToken: (claim: Claim, actorId: string) => Promise<string>;
    saveOutcome: (claim: Claim, outcome: Outcome) => Promise<boolean>;
    request: typeof fetch;
  },
): Promise<"disabled" | "unavailable" | "reconcile" | Outcome> {
  if (!deps.enabled) return "disabled";
  if (
    ![actorId, refundId, clubId].every((id) => uuid.test(id)) ||
    (deps.environment !== "production" && deps.environment !== "sandbox")
  ) {
    return "unavailable";
  }
  let claim: Claim | null;
  try {
    claim = await deps.claim(refundId, actorId, clubId, deps.environment);
  } catch {
    return "reconcile";
  }
  if (!claim) return "reconcile";
  if (
    claim.refundId !== refundId ||
    claim.clubId !== clubId ||
    claim.environment !== deps.environment ||
    !uuid.test(claim.submissionId) ||
    !uuid.test(claim.attemptId) ||
    !uuid.test(claim.credentialRef) ||
    !/^[A-Za-z0-9][A-Za-z0-9_-]*$/.test(claim.organizationSlug)
  ) {
    return "reconcile";
  }
  let outcome: Outcome = "uncertain";
  try {
    const accessToken = await deps.openAccessToken(claim, actorId);
    const result = await submitHelloAssoTournamentRefund(
      {
        enabled: true,
        environment: claim.environment,
        paymentId: claim.paymentId,
        amountCents: claim.amountCents,
        accessToken,
      },
      deps.request,
    );
    if (result === "pending") outcome = "pending";
  } catch {
    // The durable submission claim remains held. No retry.
  }
  try {
    return (await deps.saveOutcome(claim, outcome)) ? outcome : "reconcile";
  } catch {
    return "reconcile";
  }
}
