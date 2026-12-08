// Experimental owner-only database adapter. No live database wiring.
import type { PrivateQuery } from "./helloassoPrivateDatabase.js";
import type { verifySandboxHelloAssoTournamentPayment } from "./helloassoTournamentPaymentVerification.js";

type Dependencies = Parameters<
  typeof verifySandboxHelloAssoTournamentPayment
>[2];
type Operations = Pick<Dependencies, "load" | "confirm">;
type Attempt = NonNullable<Awaited<ReturnType<Operations["load"]>>>;

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function identifier(value: unknown): string {
  if (typeof value !== "string" || !uuid.test(value))
    throw new Error("Invalid verification identifier");
  return value;
}

function positive(value: unknown): value is number {
  return (
    typeof value === "number" &&
    Number.isSafeInteger(value) &&
    value > 0 &&
    value <= 2147483647
  );
}

export function createHelloAssoPaymentVerificationDatabase(
  query: PrivateQuery,
): Operations {
  async function single(
    statement: string,
    parameters: readonly (string | number | null)[],
  ): Promise<unknown> {
    try {
      const rows = await query(statement, parameters);
      if (rows.length !== 1) throw new Error("Invalid row count");
      return rows[0].value;
    } catch {
      throw new Error("Private payment verification unavailable");
    }
  }

  return {
    load: async (claim) => {
      if (!Number.isSafeInteger(claim.generation) || claim.generation < 1)
        throw new Error("Invalid generation");
      const value = await single(
        "select pilotoki_payment_private.load_sandbox_helloasso_verification_attempt($1::uuid,$2::bigint,$3::uuid) as value",
        [
          identifier(claim.attemptId),
          claim.generation,
          identifier(claim.claimId),
        ],
      );
      if (value === null) return null;
      if (!value || typeof value !== "object" || Array.isArray(value))
        throw new Error("Invalid verification attempt");
      const row = value as Record<string, unknown>;
      if (
        row.attempt_id !== claim.attemptId ||
        row.environment !== "sandbox" ||
        typeof row.organization_slug !== "string" ||
        !/^[A-Za-z0-9][A-Za-z0-9_-]*$/.test(row.organization_slug) ||
        !positive(row.checkout_intent_id) ||
        !positive(row.amount_cents)
      ) {
        throw new Error("Invalid verification attempt");
      }
      return {
        attemptId: claim.attemptId,
        teamId: identifier(row.team_id),
        clubId: identifier(row.club_id),
        environment: "sandbox",
        organizationSlug: row.organization_slug,
        checkoutIntentId: row.checkout_intent_id,
        amountCents: row.amount_cents,
      } satisfies Attempt;
    },
    confirm: async (claim, attempt, orderId, paymentId) => {
      if (
        attempt.attemptId !== claim.attemptId ||
        attempt.environment !== "sandbox" ||
        !positive(orderId) ||
        !positive(paymentId) ||
        !positive(attempt.checkoutIntentId) ||
        !positive(attempt.amountCents) ||
        !Number.isSafeInteger(claim.generation) ||
        claim.generation < 1
      ) {
        return false;
      }
      return (
        (await single(
          "select pilotoki_payment_private.record_helloasso_verified_payment($1::uuid,$2::uuid,$3::uuid,$4::text,$5::text,$6::bigint,$7::bigint,$8::bigint,$9::integer,$10::bigint,$11::uuid) as value",
          [
            identifier(attempt.attemptId),
            identifier(attempt.teamId),
            identifier(attempt.clubId),
            "sandbox",
            attempt.organizationSlug,
            attempt.checkoutIntentId,
            orderId,
            paymentId,
            attempt.amountCents,
            claim.generation,
            identifier(claim.claimId),
          ],
        )) === true
      );
    },
  };
}
