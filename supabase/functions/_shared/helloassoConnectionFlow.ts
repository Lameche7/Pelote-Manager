// Orchestration only. No HTTP endpoint or live database adapter is enabled.
import type { CredentialEnvelope } from "./helloassoCredentialEnvelope.js";
import type { CashInCompliance } from "./helloassoOrganizationCompliance.js";

type Binding = {
  actorId: string;
  clubId: string;
  environment: "production" | "sandbox";
  redirectUri: string;
};

type PendingState = Binding & {
  stateHash: string;
  verifierEnvelope: CredentialEnvelope;
};

type Tokens = {
  accessToken: string;
  refreshToken: string;
  organizationSlug: string;
  expiresIn: number;
};

export type ConnectionTarget =
  | { kind: "first" }
  | {
      kind: "existing";
      organizationSlug: string;
      credentialRef: string;
      revision: number;
    };

export type ConnectionCandidate = Binding & {
  expectedRevision: number | null;
  stateHash: string;
  organizationSlug: string;
  credentialRef: string;
  envelope: CredentialEnvelope;
  accessExpiresAt: string;
  compliance: CashInCompliance;
  chargesEnabled: false;
  refundsEnabled: false;
};

export type ConnectionDependencies = {
  authorize: (binding: Binding) => Promise<boolean>;
  proof: () => Promise<{
    state: string;
    stateHash: string;
    verifier: string;
    challenge: string;
  }>;
  authorizationUrl: (
    binding: Binding,
    state: string,
    challenge: string,
  ) => string;
  sealVerifier: (
    state: Binding & { stateHash: string },
    verifier: string,
  ) => Promise<CredentialEnvelope>;
  saveState: (state: PendingState) => Promise<void>;
  hashState: (state: string) => Promise<string>;
  consumeState: (
    binding: Binding & { stateHash: string },
  ) => Promise<CredentialEnvelope | null>;
  openVerifier: (
    binding: Binding & { stateHash: string },
    envelope: CredentialEnvelope,
  ) => Promise<string>;
  exchange: (
    binding: Binding,
    code: string,
    verifier: string,
  ) => Promise<Tokens>;
  compliance: (binding: Binding, tokens: Tokens) => Promise<CashInCompliance>;
  sealTokens: (
    binding: Binding,
    credentialRef: string,
    tokens: Tokens,
  ) => Promise<CredentialEnvelope>;
  // Must recheck authorization and consumed state in the same DB transaction,
  // reject existing different beneficiaries and conflicting refresh claims,
  // and persist the encrypted credential and connection atomically.
  persist: (candidate: ConnectionCandidate) => Promise<boolean>;
  resolveTarget: (binding: Binding) => Promise<ConnectionTarget>;
  newCredentialRef: () => string;
  now: () => number;
};

export async function beginHelloAssoConnection(
  binding: Binding,
  deps: ConnectionDependencies,
): Promise<{ authorizationUrl: string }> {
  if (!(await deps.authorize(binding))) throw new Error("Access denied");
  const proof = await deps.proof();
  const authorizationUrl = deps.authorizationUrl(
    binding,
    proof.state,
    proof.challenge,
  );
  const pending = { ...binding, stateHash: proof.stateHash };
  const verifierEnvelope = await deps.sealVerifier(pending, proof.verifier);
  await deps.saveState({ ...pending, verifierEnvelope });
  return { authorizationUrl };
}

export async function finishHelloAssoConnection(
  binding: Binding,
  state: string,
  code: string,
  deps: ConnectionDependencies,
): Promise<{ compliance: CashInCompliance }> {
  if (
    !/^[A-Za-z0-9_-]{43}$/.test(state) ||
    !code.trim() ||
    code.length > 4096 ||
    !(await deps.authorize(binding))
  ) {
    throw new Error("Invalid authorization");
  }
  const pending = { ...binding, stateHash: await deps.hashState(state) };
  const verifierEnvelope = await deps.consumeState(pending);
  if (!verifierEnvelope) throw new Error("Invalid authorization");
  try {
    const verifier = await deps.openVerifier(pending, verifierEnvelope);
    const issuedAt = deps.now();
    const tokens = await deps.exchange(binding, code, verifier);
    if (!/^[A-Za-z0-9][A-Za-z0-9_-]*$/.test(tokens.organizationSlug))
      throw new Error("Invalid association");
    const compliance = await deps.compliance(binding, tokens);
    if (!(await deps.authorize(binding))) throw new Error("Access denied");
    const target = await deps.resolveTarget(binding);
    if (
      target.kind === "existing" &&
      target.organizationSlug !== tokens.organizationSlug
    ) {
      throw new Error("Beneficiary mismatch");
    }
    const credentialRef =
      target.kind === "existing"
        ? target.credentialRef
        : deps.newCredentialRef();
    const envelope = await deps.sealTokens(binding, credentialRef, tokens);
    const saved = await deps.persist({
      ...pending,
      expectedRevision: target.kind === "existing" ? target.revision : null,
      organizationSlug: tokens.organizationSlug,
      credentialRef,
      envelope,
      accessExpiresAt: new Date(
        issuedAt + tokens.expiresIn * 1000,
      ).toISOString(),
      compliance,
      chargesEnabled: false,
      refundsEnabled: false,
    });
    if (!saved) throw new Error("Connection conflict");
    return { compliance };
  } catch {
    throw new Error("HelloAsso connection could not be completed");
  }
}
