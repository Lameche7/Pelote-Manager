// Experimental composition: no scheduler, endpoint or production access.
import type { PrivateQuery } from "./helloassoPrivateDatabase.js";
import { createHelloAssoTournamentWebhookDatabase } from "./helloassoTournamentWebhookDatabase.js";
import { runHelloAssoTournamentVerificationBatch } from "./helloassoTournamentVerificationBatch.js";
import { createHelloAssoPaymentVerificationDatabase } from "./helloassoTournamentPaymentVerificationDatabase.js";
import { verifySandboxHelloAssoTournamentPayment } from "./helloassoTournamentPaymentVerification.js";
import { createSandboxVerificationCredentialReader } from "./helloassoTournamentVerificationCredential.js";
import { createSandboxHelloAssoVerificationProvider } from "./helloassoTournamentVerificationProvider.js";

export async function runSandboxHelloAssoVerificationWorker(config: {
  enabled: boolean;
  limit: number;
  query: PrivateQuery;
  resolveKey: (version: string) => Promise<Uint8Array<ArrayBuffer>>;
  request: typeof fetch;
}) {
  const queue = createHelloAssoTournamentWebhookDatabase(config.query);
  const database = createHelloAssoPaymentVerificationDatabase(config.query);
  return runHelloAssoTournamentVerificationBatch({
    enabled: config.enabled,
    environment: "sandbox",
    limit: config.limit,
    queue,
    verify: async (claim, environment) => {
      const openAccessToken = createSandboxVerificationCredentialReader(
        config.query,
        config.resolveKey,
        claim,
      );
      const provider = createSandboxHelloAssoVerificationProvider(
        openAccessToken,
        config.request,
      );
      return verifySandboxHelloAssoTournamentPayment(claim, environment, {
        enabled: config.enabled,
        ...database,
        ...provider,
      });
    },
  });
}
