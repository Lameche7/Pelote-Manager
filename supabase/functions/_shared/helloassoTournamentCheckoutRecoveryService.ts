// Experimental read-only recovery orchestration. No new charge or expiry.
import { inspectHelloAssoTournamentCheckout } from "./helloassoTournamentCheckoutInspection.js";
import { decideHelloAssoCheckoutRecovery } from "./helloassoTournamentCheckoutRecovery.js";

type Environment = "sandbox" | "production";
type Attempt = {
  attemptId: string;
  teamId: string;
  clubId: string;
  credentialRef: string;
  organizationSlug: string;
  environment: Environment;
  checkoutIntentId: number | null;
  status: string;
  createdAt: number;
};
type Dependencies = {
  enabled: boolean;
  environment: Environment;
  loadAuthorizedAttempt: (
    actorId: string,
    teamId: string,
    environment: Environment,
  ) => Promise<Attempt | null>;
  openInspectionToken: (attempt: Attempt) => Promise<string>;
  request: typeof fetch;
  now: () => number;
};

type Result =
  | { status: "unavailable" }
  | {
      status:
        | "verify"
        | "wait"
        | "review_abandoned"
        | "review_payment"
        | "blocked";
      attemptId: string;
    };

export async function reviewHelloAssoTournamentCheckout(
  actorId: string,
  teamId: string,
  deps: Dependencies,
): Promise<Result> {
  if (!deps.enabled || !actorId || !teamId) return { status: "unavailable" };
  try {
    const attempt = await deps.loadAuthorizedAttempt(
      actorId,
      teamId,
      deps.environment,
    );
    if (
      !attempt ||
      attempt.teamId !== teamId ||
      attempt.environment !== deps.environment
    ) {
      return { status: "unavailable" };
    }
    const decide = (
      observation: "not_checked" | "unavailable" | "no_order" | "order_present",
    ): Result => ({
      status: decideHelloAssoCheckoutRecovery({
        status: attempt.status,
        checkoutIntentId: attempt.checkoutIntentId,
        createdAt: attempt.createdAt,
        now: deps.now(),
        observation,
      }),
      attemptId: attempt.attemptId,
    });
    const preliminary = decide("not_checked");
    if (preliminary.status !== "verify" || attempt.checkoutIntentId === null) {
      return preliminary;
    }
    try {
      const accessToken = await deps.openInspectionToken(attempt);
      const observation = await inspectHelloAssoTournamentCheckout(
        {
          environment: attempt.environment,
          organizationSlug: attempt.organizationSlug,
          attemptId: attempt.attemptId,
          checkoutIntentId: attempt.checkoutIntentId,
          accessToken,
        },
        deps.request,
      );
      return decide(observation.kind);
    } catch {
      return decide("unavailable");
    }
  } catch {
    return { status: "unavailable" };
  }
}
