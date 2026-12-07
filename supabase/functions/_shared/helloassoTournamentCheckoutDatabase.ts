// Experimental database adapter. No live database or key configuration.
import type { PrivateQuery } from "./helloassoPrivateDatabase.js";
import { openCredential } from "./helloassoCredentialEnvelope.js";
import type { startHelloAssoTournamentCheckout } from "./helloassoTournamentCheckoutService.js";

type Dependencies = Parameters<typeof startHelloAssoTournamentCheckout>[2];
type Operations = Pick<
  Dependencies,
  "prepare" | "openAccessToken" | "save" | "markUncertain"
>;
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function record(value: unknown): Record<string, unknown> {
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw new Error("Invalid private checkout result");
  }
  return value as Record<string, unknown>;
}

function identifier(value: unknown): string {
  if (typeof value !== "string" || !uuid.test(value)) {
    throw new Error("Invalid private checkout identifier");
  }
  return value;
}

export function createHelloAssoTournamentCheckoutDatabase(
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
      throw new Error("Private checkout database operation failed");
    }
  }

  return {
    prepare: async (actorId, teamId, environment) => {
      const row = record(
        await single(
          "select pilotoki_payment_private.prepare_helloasso_tournament_checkout($1::uuid,$2::uuid,$3::text) as value",
          [identifier(actorId), identifier(teamId), environment],
        ),
      );
      const attemptId = identifier(row.attempt_id);
      if (row.action === "reconcile") {
        return { action: "reconcile", attemptId };
      }
      if (
        row.action !== "create" ||
        row.team_id !== teamId ||
        row.environment !== environment ||
        row.currency !== "eur" ||
        row.status !== "creating" ||
        typeof row.organization_slug !== "string" ||
        !/^[A-Za-z0-9][A-Za-z0-9_-]*$/.test(row.organization_slug) ||
        typeof row.amount_cents !== "number" ||
        !Number.isSafeInteger(row.amount_cents) ||
        row.amount_cents <= 0 ||
        row.amount_cents > 2147483647
      ) {
        throw new Error("Invalid prepared checkout");
      }
      return {
        action: "create",
        attemptId,
        teamId,
        environment,
        clubId: identifier(row.club_id),
        credentialRef: identifier(row.credential_ref),
        organizationSlug: row.organization_slug,
        amountCents: row.amount_cents,
      };
    },
    openAccessToken: async (attempt) => {
      try {
        const row = record(
          await single(
            "select pilotoki_payment_private.load_helloasso_checkout_credential($1::uuid,$2::uuid,$3::text,$4::text,$5::uuid) as value",
            [
              attempt.attemptId,
              attempt.clubId,
              attempt.environment,
              attempt.organizationSlug,
              attempt.credentialRef,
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
        throw new Error("Checkout credential unavailable");
      }
    },
    save: async (attempt, result) =>
      (await single(
        "select pilotoki_payment_private.save_helloasso_tournament_checkout($1::uuid,$2::text,$3::text,$4::bigint,$5::text) as value",
        [
          attempt.attemptId,
          attempt.environment,
          attempt.organizationSlug,
          result.checkoutIntentId,
          result.redirectUrl,
        ],
      )) === true,
    markUncertain: async (attempt) =>
      (await single(
        "select pilotoki_payment_private.mark_helloasso_checkout_uncertain($1::uuid,$2::text,$3::text) as value",
        [attempt.attemptId, attempt.environment, attempt.organizationSlug],
      )) === true,
  };
}
