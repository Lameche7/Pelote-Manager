// Experimental recovery database adapter. No live database configuration.
import type { PrivateQuery } from "./helloassoPrivateDatabase.js";
import { openCredential } from "./helloassoCredentialEnvelope.js";
import type { reviewHelloAssoTournamentCheckout } from "./helloassoTournamentCheckoutRecoveryService.js";

type Dependencies = Parameters<typeof reviewHelloAssoTournamentCheckout>[2];
type Operations = Pick<
  Dependencies,
  "loadAuthorizedAttempt" | "openInspectionToken"
>;
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function record(value: unknown): Record<string, unknown> {
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw new Error("Invalid private recovery result");
  }
  return value as Record<string, unknown>;
}

function identifier(value: unknown): string {
  if (typeof value !== "string" || !uuid.test(value)) {
    throw new Error("Invalid private recovery identifier");
  }
  return value;
}

export function createHelloAssoTournamentRecoveryDatabase(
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
      throw new Error("Private recovery database operation failed");
    }
  }

  return {
    loadAuthorizedAttempt: async (actorId, teamId, environment) => {
      if (environment !== "sandbox" && environment !== "production") {
        throw new Error("Invalid recovery environment");
      }
      const value = await single(
        "select pilotoki_payment_private.load_helloasso_recovery_attempt($1::uuid,$2::uuid,$3::text) as value",
        [identifier(actorId), identifier(teamId), environment],
      );
      if (value === null) return null;
      const row = record(value);
      const intent = row.checkout_intent_id;
      const createdAt =
        typeof row.created_at === "string" ? Date.parse(row.created_at) : NaN;
      if (
        row.team_id !== teamId ||
        row.environment !== environment ||
        typeof row.organization_slug !== "string" ||
        !/^[A-Za-z0-9][A-Za-z0-9_-]*$/.test(row.organization_slug) ||
        typeof row.status !== "string" ||
        ![
          "creating",
          "open",
          "processing",
          "paid",
          "uncertain",
          "refunded",
        ].includes(row.status) ||
        !Number.isSafeInteger(createdAt) ||
        createdAt < 0 ||
        (intent !== null &&
          (typeof intent !== "number" ||
            !Number.isSafeInteger(intent) ||
            intent <= 0 ||
            intent > 2147483647))
      ) {
        throw new Error("Invalid recovery attempt");
      }
      return {
        attemptId: identifier(row.attempt_id),
        teamId,
        clubId: identifier(row.club_id),
        credentialRef: identifier(row.credential_ref),
        organizationSlug: row.organization_slug,
        environment,
        checkoutIntentId: intent,
        status: row.status,
        createdAt,
      };
    },
    openInspectionToken: async (attempt) => {
      try {
        if (attempt.checkoutIntentId === null) {
          throw new Error("Missing provider identifier");
        }
        const row = record(
          await single(
            "select pilotoki_payment_private.load_helloasso_inspection_credential($1::uuid,$2::uuid,$3::text,$4::text,$5::uuid,$6::bigint) as value",
            [
              attempt.attemptId,
              attempt.clubId,
              attempt.environment,
              attempt.organizationSlug,
              attempt.credentialRef,
              attempt.checkoutIntentId,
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
            clubId: attempt.clubId,
            environment: attempt.environment,
            organizationSlug: attempt.organizationSlug,
            credentialRef: attempt.credentialRef,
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
        throw new Error("Inspection credential unavailable");
      }
    },
  };
}
