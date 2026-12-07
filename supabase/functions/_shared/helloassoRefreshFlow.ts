// Experimental orchestration. No scheduler or live provider transport.
import type { CredentialEnvelope } from "./helloassoCredentialEnvelope.js";

type Credential = {
  credentialRef: string;
  clubId: string;
  environment: "production" | "sandbox";
  organizationSlug: string;
  revision: number;
  accessExpiresAt: number;
  refreshExpiresAt: number;
  envelope: CredentialEnvelope;
};

type Dependencies = {
  now: () => number;
  newClaim: () => string;
  claim: (credential: Credential, claim: string) => Promise<boolean>;
  open: (credential: Credential) => Promise<string>;
  exchange: (
    credential: Credential,
    refreshToken: string,
  ) => Promise<{
    organizationSlug: string;
    accessToken: string;
    refreshToken: string;
    expiresIn: number;
    refreshLifetimeSeconds: number;
  }>;
  seal: (
    credential: Credential,
    tokens: { accessToken: string; refreshToken: string },
  ) => Promise<CredentialEnvelope>;
  complete: (
    credential: Credential,
    claim: string,
    replacement: {
      envelope: CredentialEnvelope;
      accessExpiresAt: number;
      refreshExpiresAt: number;
    },
  ) => Promise<boolean>;
  fail: (credential: Credential, claim: string) => Promise<boolean>;
};

export async function refreshHelloAssoCredential(
  credential: Credential,
  deps: Dependencies,
): Promise<
  "not_due" | "expired" | "busy" | "renewed" | "reconnect" | "uncertain"
> {
  const now = deps.now();
  if (credential.refreshExpiresAt <= now) return "expired";
  if (credential.accessExpiresAt > now + 5 * 60 * 1000) return "not_due";
  const claim = deps.newClaim();
  if (!(await deps.claim(credential, claim))) return "busy";
  try {
    const refreshToken = await deps.open(credential);
    const startedAt = deps.now();
    const tokens = await deps.exchange(credential, refreshToken);
    if (
      tokens.organizationSlug !== credential.organizationSlug ||
      !tokens.accessToken.trim() ||
      !tokens.refreshToken.trim() ||
      !Number.isSafeInteger(tokens.expiresIn) ||
      tokens.expiresIn <= 0 ||
      !Number.isSafeInteger(tokens.refreshLifetimeSeconds) ||
      tokens.refreshLifetimeSeconds < tokens.expiresIn
    ) {
      throw new Error("Invalid replacement credentials");
    }
    const accessExpiresAt = startedAt + tokens.expiresIn * 1000;
    const refreshExpiresAt = startedAt + tokens.refreshLifetimeSeconds * 1000;
    if (
      !Number.isSafeInteger(accessExpiresAt) ||
      !Number.isSafeInteger(refreshExpiresAt) ||
      accessExpiresAt <= deps.now()
    ) {
      throw new Error("Invalid replacement expiry");
    }
    const envelope = await deps.seal(credential, {
      accessToken: tokens.accessToken,
      refreshToken: tokens.refreshToken,
    });
    if (
      await deps.complete(credential, claim, {
        envelope,
        accessExpiresAt,
        refreshExpiresAt,
      })
    ) {
      return "renewed";
    }
  } catch {
    // A provider may have rotated its token even when the response was lost.
    // Never automatically retry the previous refresh token.
  }
  try {
    return (await deps.fail(credential, claim)) ? "reconnect" : "uncertain";
  } catch {
    return "uncertain";
  }
}
