// Experimental sandbox credential adapter. No real key configuration.
import type { PrivateQuery } from "./helloassoPrivateDatabase.js";
import { openCredential } from "./helloassoCredentialEnvelope.js";
import type { verifySandboxHelloAssoTournamentPayment } from "./helloassoTournamentPaymentVerification.js";

type Claim = Parameters<typeof verifySandboxHelloAssoTournamentPayment>[0];
type Dependencies = Parameters<
  typeof verifySandboxHelloAssoTournamentPayment
>[2];
type Attempt = NonNullable<Awaited<ReturnType<Dependencies["load"]>>>;

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function createSandboxVerificationCredentialReader(
  query: PrivateQuery,
  resolveKey: (version: string) => Promise<Uint8Array<ArrayBuffer>>,
  claim: Claim,
) {
  return async (attempt: Attempt): Promise<string> => {
    try {
      if (
        attempt.environment !== "sandbox" ||
        attempt.attemptId !== claim.attemptId ||
        !uuid.test(claim.attemptId) ||
        !uuid.test(claim.claimId) ||
        !Number.isSafeInteger(claim.generation) ||
        claim.generation < 1 ||
        !uuid.test(attempt.clubId)
      ) {
        throw new Error("Invalid scope");
      }
      const rows = await query(
        "select pilotoki_payment_private.load_sandbox_helloasso_verification_credential($1::uuid,$2::bigint,$3::uuid) as value",
        [claim.attemptId, claim.generation, claim.claimId],
      );
      const value = rows[0]?.value;
      if (
        rows.length !== 1 ||
        !value ||
        typeof value !== "object" ||
        Array.isArray(value)
      ) {
        throw new Error("Missing credential");
      }
      const row = value as Record<string, unknown>;
      if (
        row.club_id !== attempt.clubId ||
        row.organization_slug !== attempt.organizationSlug ||
        row.environment !== "sandbox" ||
        typeof row.credential_ref !== "string" ||
        !uuid.test(row.credential_ref) ||
        typeof row.key_version !== "string" ||
        typeof row.nonce !== "string" ||
        typeof row.ciphertext !== "string"
      ) {
        throw new Error("Invalid credential scope");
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
          environment: "sandbox",
          organizationSlug: attempt.organizationSlug,
          credentialRef: row.credential_ref,
          keyVersion: row.key_version,
        },
        await resolveKey(row.key_version),
      );
      const tokens = JSON.parse(plaintext);
      if (
        typeof tokens?.accessToken !== "string" ||
        !tokens.accessToken ||
        /\s/.test(tokens.accessToken)
      ) {
        throw new Error("Invalid token");
      }
      return tokens.accessToken;
    } catch {
      throw new Error("Verification credential unavailable");
    }
  };
}
