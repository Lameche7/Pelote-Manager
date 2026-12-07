// Experimental private webhook queue adapter. No live endpoint or scheduler.
import type { PrivateQuery } from "./helloassoPrivateDatabase.js";

type Environment = "production" | "sandbox";
type Claim = { attemptId: string; generation: number; claimId: string };
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function validId(value: unknown): value is string {
  return typeof value === "string" && uuid.test(value);
}

function decodeClaim(value: unknown): Claim {
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw new Error("Invalid verification claim");
  }
  const row = value as Record<string, unknown>;
  if (
    !validId(row.attempt_id) ||
    !validId(row.claim_id) ||
    typeof row.generation !== "number" ||
    !Number.isSafeInteger(row.generation) ||
    row.generation < 1
  ) {
    throw new Error("Invalid verification claim");
  }
  return {
    attemptId: row.attempt_id,
    claimId: row.claim_id,
    generation: row.generation,
  };
}

export function createHelloAssoTournamentWebhookDatabase(query: PrivateQuery) {
  async function single(
    statement: string,
    parameters: readonly (string | number | null)[],
  ): Promise<unknown> {
    try {
      const rows = await query(statement, parameters);
      if (rows.length !== 1) throw new Error("Invalid row count");
      return rows[0].value;
    } catch {
      throw new Error("Private webhook queue operation failed");
    }
  }

  return {
    async enqueue(
      attemptId: string,
      environment: Environment,
      eventType: "Order" | "Payment",
    ): Promise<boolean> {
      if (
        !validId(attemptId) ||
        (environment !== "production" && environment !== "sandbox") ||
        (eventType !== "Order" && eventType !== "Payment")
      ) {
        return false;
      }
      const result = await single(
        "select pilotoki_payment_private.enqueue_helloasso_tournament_verification($1::uuid,$2::text,$3::text) as value",
        [attemptId, environment, eventType],
      );
      if (typeof result !== "boolean") {
        throw new Error("Invalid enqueue result");
      }
      return result;
    },
    async claim(environment: Environment, limit: number): Promise<Claim[]> {
      if (
        (environment !== "production" && environment !== "sandbox") ||
        !Number.isInteger(limit) ||
        limit < 1 ||
        limit > 10
      ) {
        throw new Error("Invalid verification batch");
      }
      const result = await single(
        "select coalesce(jsonb_agg(to_jsonb(c)), '[]'::jsonb) as value from pilotoki_payment_private.claim_helloasso_tournament_verification($1::text,$2::integer) c",
        [environment, limit],
      );
      if (!Array.isArray(result) || result.length > limit) {
        throw new Error("Invalid verification batch result");
      }
      const claims = result.map(decodeClaim);
      if (new Set(claims.map((c) => c.attemptId)).size !== claims.length) {
        throw new Error("Duplicate verification claim");
      }
      return claims;
    },
    async finish(claim: Claim, complete: boolean): Promise<boolean> {
      if (
        !validId(claim.attemptId) ||
        !validId(claim.claimId) ||
        !Number.isSafeInteger(claim.generation) ||
        claim.generation < 1 ||
        typeof complete !== "boolean"
      ) {
        return false;
      }
      const result = await single(
        "select pilotoki_payment_private.finish_helloasso_tournament_verification($1::uuid,$2::bigint,$3::uuid,$4::boolean) as value",
        [
          claim.attemptId,
          claim.generation,
          claim.claimId,
          complete ? "true" : "false",
        ],
      );
      if (typeof result !== "boolean") {
        throw new Error("Invalid verification acknowledgment");
      }
      return result;
    },
  };
}
