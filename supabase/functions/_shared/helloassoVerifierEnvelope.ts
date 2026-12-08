// Server-only PKCE envelope, domain-separated from credential envelopes.
import {
  openCredential,
  sealCredential,
} from "./helloassoCredentialEnvelope.js";
import type { CredentialEnvelope } from "./helloassoCredentialEnvelope.js";

type StateContext = {
  actorId: string;
  clubId: string;
  environment: "sandbox" | "production";
  redirectUri: string;
  stateHash: string;
  keyVersion: string;
};

async function deriveContext(context: StateContext) {
  if (
    !context.actorId.trim() ||
    !context.clubId.trim() ||
    !context.redirectUri.trim() ||
    !/^[a-f0-9]{64}$/.test(context.stateHash)
  ) {
    throw new Error("Invalid authorization context");
  }
  const bytes = new TextEncoder().encode(
    JSON.stringify([
      "helloasso-pkce-v1",
      context.actorId,
      context.clubId,
      context.environment,
      context.redirectUri,
      context.stateHash,
    ]),
  );
  const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", bytes));
  const ref = Array.from(digest, (byte) =>
    byte.toString(16).padStart(2, "0"),
  ).join("");
  return {
    clubId: context.clubId,
    environment: context.environment,
    organizationSlug: "pkce:authorization-state",
    credentialRef: ref,
    keyVersion: context.keyVersion,
  };
}

export async function sealHelloAssoVerifier(
  verifier: string,
  context: StateContext,
  key: Uint8Array<ArrayBuffer>,
): Promise<CredentialEnvelope> {
  if (!/^[A-Za-z0-9._~-]{43,128}$/.test(verifier)) {
    throw new Error("Invalid authorization proof");
  }
  return sealCredential(verifier, await deriveContext(context), key);
}

export async function openHelloAssoVerifier(
  envelope: CredentialEnvelope,
  context: StateContext,
  key: Uint8Array<ArrayBuffer>,
): Promise<string> {
  try {
    const value = await openCredential(
      envelope,
      await deriveContext(context),
      key,
    );
    if (!/^[A-Za-z0-9._~-]{43,128}$/.test(value)) {
      throw new Error("Invalid authorization proof");
    }
    return value;
  } catch {
    throw new Error("Authorization proof unavailable");
  }
}
