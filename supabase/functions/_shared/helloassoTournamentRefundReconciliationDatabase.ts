// Experimental refund database adapter. No live database or key configuration.
import type { PrivateQuery } from "./helloassoPrivateDatabase.js";
import { openCredential } from "./helloassoCredentialEnvelope.js";
import type { reconcileHelloAssoTournamentRefund } from "./helloassoTournamentRefundReconciliation.js";

type Dependencies = Parameters<typeof reconcileHelloAssoTournamentRefund>[2];
type Operations = Pick<Dependencies, "load" | "openAccessToken" | "confirm">;
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function record(value: unknown): Record<string, unknown> {
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw new Error("Invalid private refund result");
  }
  return value as Record<string, unknown>;
}

function identifier(value: unknown): string {
  if (typeof value !== "string" || !uuid.test(value)) {
    throw new Error("Invalid private refund identifier");
  }
  return value;
}

function positiveInteger(value: unknown): value is number {
  return (
    typeof value === "number" &&
    Number.isSafeInteger(value) &&
    value > 0 &&
    value <= 2147483647
  );
}

export function createHelloAssoTournamentRefundReconciliationDatabase(
  query: PrivateQuery,
  resolveKey: (version: string) => Promise<Uint8Array<ArrayBuffer>>,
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
      throw new Error("Private refund database operation failed");
    }
  }

  return {
    load: async (refundId, clubId, environment) => {
      if (environment !== "production" && environment !== "sandbox") {
        throw new Error("Invalid refund environment");
      }
      const result = await single(
        "select pilotoki_payment_private.load_helloasso_refund_reconciliation($1::uuid,$2::uuid,$3::text) as value",
        [identifier(refundId), identifier(clubId), environment],
      );
      if (result === null) return null;
      const row = record(result);
      if (
        row.refund_id !== refundId ||
        row.club_id !== clubId ||
        row.environment !== environment ||
        typeof row.organization_slug !== "string" ||
        !/^[A-Za-z0-9][A-Za-z0-9_-]*$/.test(row.organization_slug) ||
        !positiveInteger(row.order_id) ||
        !positiveInteger(row.payment_id) ||
        !positiveInteger(row.amount_cents)
      ) {
        throw new Error("Invalid claimed refund");
      }
      return {
        refundId,
        clubId,
        environment,
        submissionId: identifier(row.submission_id),
        orderId: row.order_id,
        credentialRef: identifier(row.credential_ref),
        organizationSlug: row.organization_slug,
        paymentId: row.payment_id,
        amountCents: row.amount_cents,
      };
    },
    openAccessToken: async (claim) => {
      try {
        const row = record(
          await single(
            "select pilotoki_payment_private.load_helloasso_refund_reconciliation_credential($1::uuid,$2::uuid,$3::uuid,$4::text,$5::text,$6::uuid,$7::bigint,$8::bigint,$9::integer) as value",
            [
              claim.refundId,
              claim.submissionId,
              claim.clubId,
              claim.environment,
              claim.organizationSlug,
              claim.credentialRef,
              claim.orderId,
              claim.paymentId,
              claim.amountCents,
            ],
          ),
        );
        if (
          typeof row.key_version !== "string" ||
          typeof row.nonce !== "string" ||
          typeof row.ciphertext !== "string"
        ) {
          throw new Error("Invalid credential envelope");
        }
        const plaintext = await openCredential(
          {
            version: 1,
            keyVersion: row.key_version,
            nonce: row.nonce,
            ciphertext: row.ciphertext,
          },
          {
            clubId: claim.clubId,
            environment: claim.environment,
            organizationSlug: claim.organizationSlug,
            credentialRef: claim.credentialRef,
            keyVersion: row.key_version,
          },
          await resolveKey(row.key_version),
        );
        const tokens = record(JSON.parse(plaintext));
        if (
          typeof tokens.accessToken !== "string" ||
          !tokens.accessToken ||
          /\s/.test(tokens.accessToken)
        ) {
          throw new Error("Invalid access token");
        }
        return tokens.accessToken;
      } catch {
        throw new Error("Refund credential unavailable");
      }
    },
    confirm: async (claim, providerRefundId, observedAt) =>
      (await single(
        "select pilotoki_payment_private.record_helloasso_verified_refund($1::uuid,$2::uuid,$3::uuid,$4::text,$5::text,$6::bigint,$7::bigint,$8::integer,$9::timestamptz) as value",
        [
          claim.refundId,
          claim.submissionId,
          claim.clubId,
          claim.environment,
          claim.organizationSlug,
          claim.paymentId,
          providerRefundId,
          claim.amountCents,
          observedAt,
        ],
      )) === true,
  };
}
