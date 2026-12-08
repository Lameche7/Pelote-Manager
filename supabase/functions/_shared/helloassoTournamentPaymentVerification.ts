// Experimental sandbox verification orchestration. No live scheduler.
// Provider observation contracts remain subject to partner validation.
import { verifyHelloAssoTournamentOrder } from "./helloassoTournamentFinancialEvidence.js";
import type { createHelloAssoTournamentWebhookDatabase } from "./helloassoTournamentWebhookDatabase.js";

type Queue = ReturnType<typeof createHelloAssoTournamentWebhookDatabase>;
type Claim = Awaited<ReturnType<Queue["claim"]>>[number];

type Attempt = {
  attemptId: string;
  teamId: string;
  clubId: string;
  environment: "sandbox";
  organizationSlug: string;
  checkoutIntentId: number;
  amountCents: number;
};

type Dependencies = {
  enabled: boolean;
  load: (claim: Claim) => Promise<Attempt | null>;
  inspect: (attempt: Attempt) => Promise<{ orderId: number } | null>;
  readOrder: (attempt: Attempt, orderId: number) => Promise<unknown>;
  confirm: (
    claim: Claim,
    attempt: Attempt,
    orderId: number,
    paymentId: number,
  ) => Promise<boolean>;
};

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function positive(value: number) {
  return Number.isSafeInteger(value) && value > 0 && value <= 2147483647;
}

export async function verifySandboxHelloAssoTournamentPayment(
  claim: Claim,
  environment: "sandbox" | "production",
  deps: Dependencies,
): Promise<"complete" | "retry"> {
  if (
    !deps.enabled ||
    environment !== "sandbox" ||
    !uuid.test(claim.attemptId) ||
    !uuid.test(claim.claimId) ||
    !Number.isSafeInteger(claim.generation) ||
    claim.generation < 1
  ) {
    return "retry";
  }
  try {
    const attempt = await deps.load(claim);
    if (
      !attempt ||
      attempt.attemptId !== claim.attemptId ||
      attempt.environment !== "sandbox" ||
      !uuid.test(attempt.teamId) ||
      !uuid.test(attempt.clubId) ||
      !positive(attempt.checkoutIntentId) ||
      !positive(attempt.amountCents) ||
      !/^[A-Za-z0-9][A-Za-z0-9_-]*$/.test(attempt.organizationSlug)
    ) {
      return "retry";
    }
    const observation = await deps.inspect(attempt);
    if (!observation || !positive(observation.orderId)) return "retry";
    const payload = await deps.readOrder(attempt, observation.orderId);
    const evidence = verifyHelloAssoTournamentOrder(
      {
        environment: "sandbox",
        organizationSlug: attempt.organizationSlug,
        checkoutIntentId: attempt.checkoutIntentId,
        orderId: observation.orderId,
        amountCents: attempt.amountCents,
      },
      payload,
    );
    if (evidence.kind !== "verified") return "retry";
    return (await deps.confirm(
      claim,
      attempt,
      evidence.orderId,
      evidence.paymentId,
    )) === true
      ? "complete"
      : "retry";
  } catch {
    return "retry";
  }
}
