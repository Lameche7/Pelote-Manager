// Experimental server-only adapter; no live database connection.
import type { PrivateQuery } from "./helloassoPrivateDatabase.js";
import type { refreshHelloAssoCredential } from "./helloassoRefreshFlow.js";

type Dependencies = Parameters<typeof refreshHelloAssoCredential>[1];

export function createHelloAssoRefreshDatabase(
  query: PrivateQuery,
): Pick<Dependencies, "claim" | "complete" | "fail"> {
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
