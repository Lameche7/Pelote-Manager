// Experimental server-only orchestration. No live endpoint is registered.
import { createHelloAssoTournamentCheckout } from "./helloassoTournamentCheckoutProvider.js";

type Environment = "sandbox" | "production";
type Prepared = {
  action: "create";
  attemptId: string;
  teamId: string;
  clubId: string;
  credentialRef: string;
  environment: Environment;
  organizationSlug: string;
  amountCents: number;
};
type Reconcile = { action: "reconcile"; attemptId: string };
type Dependencies = {
  enabled: boolean;
  environment: Environment;
  prepare: (
    actorId: string,
    teamId: string,
    environment: Environment,
  ) => Promise<Prepared | Reconcile>;
  openAccessToken: (attempt: Prepared) => Promise<string>;
  save: (
    attempt: Prepared,
    result: { checkoutIntentId: number; redirectUrl: string },
  ) => Promise<boolean>;
  markUncertain: (attempt: Prepared) => Promise<boolean>;
  request: typeof fetch;
};

export async function startHelloAssoTournamentCheckout(
  actorId: string,
  teamId: string,
  deps: Dependencies,
): Promise<
  | { status: "unavailable" }
  | { status: "reconcile"; attemptId: string }
  | { status: "redirect"; attemptId: string; redirectUrl: string }
> {
  if (!deps.enabled || !actorId || !teamId) return { status: "unavailable" };
  let prepared: Prepared | Reconcile;
  try {
    prepared = await deps.prepare(actorId, teamId, deps.environment);
  } catch {
    return { status: "unavailable" };
  }
  if (prepared.action === "reconcile") {
    return { status: "reconcile", attemptId: prepared.attemptId };
  }
  try {
    if (
      prepared.environment !== deps.environment ||
      prepared.teamId !== teamId
    ) {
      throw new Error("Checkout scope mismatch");
    }
    const accessToken = await deps.openAccessToken(prepared);
    const result = await createHelloAssoTournamentCheckout(
      {
        environment: prepared.environment,
        organizationSlug: prepared.organizationSlug,
        attemptId: prepared.attemptId,
        amountCents: prepared.amountCents,
        accessToken,
      },
      deps.request,
    );
    if (await deps.save(prepared, result)) {
      return {
        status: "redirect",
        attemptId: prepared.attemptId,
        redirectUrl: result.redirectUrl,
      };
    }
  } catch {
    // No provider error, credential or response is exposed to the caller.
  }
  try {
    await deps.markUncertain(prepared);
  } catch {
    // The existing creating attempt still prevents a duplicate payment.
  }
  return { status: "reconcile", attemptId: prepared.attemptId };
}
