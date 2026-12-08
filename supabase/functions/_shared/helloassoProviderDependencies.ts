// Experimental composition. No default live transport or production activation.
import type { ConnectionDependencies } from "./helloassoConnectionFlow.js";
import {
  createPartnerAuthorizationProof,
  exchangePartnerAuthorizationCode,
  productionAuthorizationUrl,
} from "./helloassoPartnerOAuth.js";
import { sealCredential } from "./helloassoCredentialEnvelope.js";
import {
  openHelloAssoVerifier,
  sealHelloAssoVerifier,
} from "./helloassoVerifierEnvelope.js";
import { getHelloAssoCashInCompliance } from "./helloassoOrganizationCompliance.js";

type Config = {
  clientId: string;
  clientSecret: string;
  redirectUri: string;
  keyVersion: string;
  key: Uint8Array<ArrayBuffer>;
  // Explicit transport required; use mocks until partner access is confirmed.
  request: typeof fetch;
};

export function createHelloAssoProviderDependencies(
  config: Config,
): Omit<
  ConnectionDependencies,
  "authorize" | "saveState" | "consumeState" | "resolveTarget" | "persist"
> {
  const redirect = new URL(config.redirectUri);
  if (
    redirect.protocol !== "https:" ||
    redirect.username ||
    redirect.password ||
    redirect.hash ||
    !config.clientId.trim() ||
    !config.clientSecret.trim() ||
    !config.keyVersion.trim() ||
    config.key.byteLength !== 32
  ) {
    throw new Error("Invalid partner configuration");
  }
  const key = new Uint8Array(config.key);
  function checkBinding(
    binding: Parameters<ConnectionDependencies["authorize"]>[0],
  ) {
    // No sandbox URL is guessed or substituted.
    if (
      binding.environment !== "production" ||
      binding.redirectUri !== config.redirectUri
    ) {
      throw new Error("Unsupported partner environment or callback");
    }
  }

  return {
    proof: createPartnerAuthorizationProof,
    authorizationUrl: (binding, state, challenge) => {
      checkBinding(binding);
      return productionAuthorizationUrl({
        clientId: config.clientId,
        redirectUri: config.redirectUri,
        state,
        challenge,
      });
    },
    sealVerifier: async (binding, verifier) => {
      checkBinding(binding);
      return sealHelloAssoVerifier(
        verifier,
        { ...binding, keyVersion: config.keyVersion },
        key,
      );
    },
    openVerifier: async (binding, envelope) => {
      checkBinding(binding);
      return openHelloAssoVerifier(
        envelope,
        { ...binding, keyVersion: config.keyVersion },
        key,
      );
    },
    hashState: async (state) =>
      Array.from(
        new Uint8Array(
          await crypto.subtle.digest(
            "SHA-256",
            new TextEncoder().encode(state),
          ),
        ),
        (byte) => byte.toString(16).padStart(2, "0"),
      ).join(""),
    exchange: async (binding, code, verifier) => {
      checkBinding(binding);
      return exchangePartnerAuthorizationCode(
        {
          clientId: config.clientId,
          clientSecret: config.clientSecret,
          redirectUri: config.redirectUri,
          code,
          verifier,
        },
        config.request,
      );
    },
    compliance: async (binding, tokens) => {
      checkBinding(binding);
      return getHelloAssoCashInCompliance(
        {
          environment: binding.environment,
          organizationSlug: tokens.organizationSlug,
          accessToken: tokens.accessToken,
        },
        config.request,
      );
    },
    sealTokens: async (binding, credentialRef, tokens) => {
      checkBinding(binding);
      return sealCredential(
        JSON.stringify({
          accessToken: tokens.accessToken,
          refreshToken: tokens.refreshToken,
        }),
        {
          clubId: binding.clubId,
          environment: binding.environment,
          organizationSlug: tokens.organizationSlug,
          credentialRef,
          keyVersion: config.keyVersion,
        },
        key,
      );
    },
    newCredentialRef: () => crypto.randomUUID(),
    now: () => Date.now(),
  };
}
