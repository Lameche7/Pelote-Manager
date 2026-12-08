export type PaymentProvider = "stripe" | "helloasso";
export type PaymentActivity = "tournament" | "licence" | "reservation";
export type PaymentEnvironment = "sandbox" | "production";

export type PaymentConnection = {
  clubId: string;
  provider: PaymentProvider;
  environment: PaymentEnvironment;
  beneficiaryId: string;
  verified: boolean;
  chargesEnabled: boolean;
  activities: readonly PaymentActivity[];
};

export type PaymentRoute = {
  clubId: string;
  provider: PaymentProvider;
  environment: PaymentEnvironment;
  beneficiaryId: string;
  activity: PaymentActivity;
};

export type PaymentRoutingInput = {
  clubId: string;
  activity: PaymentActivity;
  environment: PaymentEnvironment;
  selectedProvider: PaymentProvider | null;
  connections: readonly PaymentConnection[];
};

export type PaymentRoutingResult =
  | { ok: true; route: PaymentRoute }
  | {
      ok: false;
      reason:
        | "provider_not_selected"
        | "connection_missing"
        | "connection_ambiguous"
        | "connection_unavailable";
    };

// Pure contract for future server-side integration. Inputs must come from
// authorized, persisted server records, never directly from a checkout request.
// No fallback to another club, environment or provider.
export function resolvePaymentRoute(
  input: PaymentRoutingInput,
): PaymentRoutingResult {
  const { clubId, activity, environment, selectedProvider, connections } =
    input;
  if (!selectedProvider) return { ok: false, reason: "provider_not_selected" };
  const matching = connections.filter(
    (connection) =>
      connection.clubId === clubId &&
      connection.provider === selectedProvider &&
      connection.environment === environment,
  );
  if (matching.length === 0) return { ok: false, reason: "connection_missing" };
  if (matching.length !== 1)
    return { ok: false, reason: "connection_ambiguous" };
  const connection = matching[0];
  if (
    !clubId.trim() ||
    !connection.beneficiaryId.trim() ||
    !connection.verified ||
    !connection.chargesEnabled ||
    !connection.activities.includes(activity)
  )
    return { ok: false, reason: "connection_unavailable" };
  return {
    ok: true,
    route: {
      clubId,
      activity,
      environment,
      provider: selectedProvider,
      beneficiaryId: connection.beneficiaryId,
    },
  };
}

// A stored attempt remains bound to its original route. A different route
// requires reconciliation of the old attempt before creating a new one.
export function samePaymentRoute(
  original: PaymentRoute,
  candidate: PaymentRoute,
): boolean {
  return (
    original.clubId === candidate.clubId &&
    original.activity === candidate.activity &&
    original.environment === candidate.environment &&
    original.provider === candidate.provider &&
    original.beneficiaryId === candidate.beneficiaryId
  );
}
