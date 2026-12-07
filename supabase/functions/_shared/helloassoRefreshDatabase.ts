// Experimental server-only adapter; no live database connection.
import type { PrivateQuery } from "./helloassoPrivateDatabase.js";
import type { refreshHelloAssoCredential } from "./helloassoRefreshFlow.js";

type Credential = Parameters<typeof refreshHelloAssoCredential>[0];
type Dependencies = Parameters<typeof refreshHelloAssoCredential>[1];

export function createHelloAssoRefreshDatabase(query: PrivateQuery): Pick<
  Dependencies,
  "claim" | "complete" | "fail"
> & {
  loadDue: (
    environment: Credential["environment"],
    dueBefore: number,
    limit: number,
  ) => Promise<readonly Credential[]>;
} {
  async function execute(
    statement: string,
    parameters: readonly (string | number | null)[],
  ): Promise<boolean> {
    try {
      const rows = await query(statement, parameters);
      if (rows.length !== 1 || typeof rows[0].value !== "boolean") {
        throw new Error("Invalid private operation result");
      }
      return rows[0].value;
    } catch {
      throw new Error("Private refresh operation failed");
    }
  }

  return {
    loadDue: async (environment, dueBefore, limit) => {
      try {
        if (
          (environment !== "sandbox" && environment !== "production") ||
          !Number.isSafeInteger(dueBefore) ||
          !Number.isSafeInteger(limit) ||
          limit < 1 ||
          limit > 10
        ) {
          throw new Error("Invalid selection");
        }
        const rows = await query(
          "select to_jsonb(c) as value from pilotoki_payment_private.list_due_helloasso_refresh($1::text,$2::timestamptz,$3::integer) c",
          [environment, new Date(dueBefore).toISOString(), limit],
        );
        if (rows.length > limit) throw new Error("Invalid row count");
        return rows.map(({ value }) => {
          if (!value || typeof value !== "object" || Array.isArray(value)) {
            throw new Error("Invalid credential");
          }
          const row = value as Record<string, unknown>;
          const uuid =
            /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
          const accessExpiresAt = Date.parse(String(row.access_expires_at));
          const refreshExpiresAt = Date.parse(String(row.refresh_expires_at));
          if (
            row.environment !== environment ||
            typeof row.credential_ref !== "string" ||
            !uuid.test(row.credential_ref) ||
            typeof row.club_id !== "string" ||
            !uuid.test(row.club_id) ||
            typeof row.organization_slug !== "string" ||
            !/^[A-Za-z0-9][A-Za-z0-9_-]*$/.test(row.organization_slug) ||
            typeof row.revision !== "number" ||
            !Number.isSafeInteger(row.revision) ||
            row.revision < 1 ||
            !Number.isFinite(accessExpiresAt) ||
            !Number.isFinite(refreshExpiresAt) ||
            refreshExpiresAt < accessExpiresAt ||
            accessExpiresAt > dueBefore ||
            typeof row.key_version !== "string" ||
            typeof row.nonce !== "string" ||
            typeof row.ciphertext !== "string"
          ) {
            throw new Error("Invalid credential");
          }
          return {
            credentialRef: row.credential_ref,
            clubId: row.club_id,
            environment,
            organizationSlug: row.organization_slug,
            revision: row.revision,
            accessExpiresAt,
            refreshExpiresAt,
            envelope: {
              version: 1 as const,
              keyVersion: row.key_version,
              nonce: row.nonce,
              ciphertext: row.ciphertext,
            },
          };
        });
      } catch {
        throw new Error("Private refresh selection failed");
      }
    },
    claim: (credential, claim) =>
      execute(
        "select pilotoki_payment_private.claim_helloasso_refresh($1::uuid,$2::bigint,$3::uuid) as value",
        [credential.credentialRef, credential.revision, claim],
      ),
    complete: (credential, claim, replacement) =>
      execute(
        "select pilotoki_payment_private.complete_helloasso_refresh($1::uuid,$2::bigint,$3::uuid,$4::text,$5::text,$6::text,$7::timestamptz,$8::timestamptz) as value",
        [
          credential.credentialRef,
          credential.revision,
          claim,
          replacement.envelope.keyVersion,
          replacement.envelope.nonce,
          replacement.envelope.ciphertext,
          new Date(replacement.accessExpiresAt).toISOString(),
          new Date(replacement.refreshExpiresAt).toISOString(),
        ],
      ),
    fail: (credential, claim) =>
      execute(
        "select pilotoki_payment_private.fail_helloasso_refresh($1::uuid,$2::bigint,$3::uuid) as value",
        [credential.credentialRef, credential.revision, claim],
      ),
  };
}
