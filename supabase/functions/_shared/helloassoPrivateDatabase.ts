// Server-only adapter. No public REST schema exposure or live DB connection.
import type {
  ConnectionCandidate,
  ConnectionDependencies,
} from "./helloassoConnectionFlow.js";
import type { CredentialEnvelope } from "./helloassoCredentialEnvelope.js";
import type { CashInCompliance } from "./helloassoOrganizationCompliance.js";

type Binding = Parameters<ConnectionDependencies["authorize"]>[0];
type SqlValue = string | number | null;
export type PrivateQuery = (
  statement: string,
  parameters: readonly SqlValue[],
) => Promise<readonly { value: unknown }[]>;

type Status = {
  connected: boolean;
  compliance: CashInCompliance;
  chargesEnabled: boolean;
  refundsEnabled: boolean;
};

function isRecord(value: unknown): value is Record<string, unknown> {
  return !!value && typeof value === "object" && !Array.isArray(value);
}

function decodeEnvelope(value: unknown): CredentialEnvelope {
  if (
    !isRecord(value) ||
    value.version !== 1 ||
    typeof value.keyVersion !== "string" ||
    typeof value.nonce !== "string" ||
    typeof value.ciphertext !== "string"
  ) {
    throw new Error("Invalid private envelope");
  }
  return {
    version: 1,
    keyVersion: value.keyVersion,
    nonce: value.nonce,
    ciphertext: value.ciphertext,
  };
}

function decodeStatus(value: unknown): Status | null {
  if (value === null) return null;
  if (
    !isRecord(value) ||
    typeof value.connected !== "boolean" ||
    typeof value.chargesEnabled !== "boolean" ||
    typeof value.refundsEnabled !== "boolean" ||
    (value.compliance !== "eligible" &&
      value.compliance !== "not_eligible" &&
      value.compliance !== "unknown")
  ) {
    throw new Error("Invalid connection status");
  }
  return {
    connected: value.connected,
    compliance: value.compliance,
    chargesEnabled: value.chargesEnabled,
    refundsEnabled: value.refundsEnabled,
  };
}

export function createHelloAssoPrivateDatabase(query: PrivateQuery) {
  async function single(statement: string, parameters: readonly SqlValue[]) {
    try {
      const rows = await query(statement, parameters);
      if (rows.length !== 1) throw new Error("Invalid row count");
      return rows[0].value;
    } catch {
      throw new Error("Private connection operation failed");
    }
  }

  async function status(binding: Binding): Promise<Status | null> {
    return decodeStatus(
      await single(
        "select pilotoki_payment_private.get_helloasso_connection_status($1::uuid,$2::uuid,$3::text) as value",
        [binding.actorId, binding.clubId, binding.environment],
      ),
    );
  }

  const authorize: ConnectionDependencies["authorize"] = async (binding) =>
    (await status(binding)) !== null;

  const saveState: ConnectionDependencies["saveState"] = async (pending) => {
    const saved = await single(
      "select pilotoki_payment_private.begin_helloasso_state($1::uuid,$2::uuid,$3::text,$4::text,$5::text,$6::jsonb) as value",
      [
        pending.actorId,
        pending.clubId,
        pending.environment,
        pending.redirectUri,
        pending.stateHash,
        JSON.stringify(pending.verifierEnvelope),
      ],
    );
    if (saved !== true) throw new Error("Authorization state not saved");
  };

  const consumeState: ConnectionDependencies["consumeState"] = async (
    pending,
  ) => {
    const result = await single(
      "select pilotoki_payment_private.consume_authorized_helloasso_state($1::uuid,$2::uuid,$3::text,$4::text,$5::text) as value",
      [
        pending.actorId,
        pending.clubId,
        pending.environment,
        pending.redirectUri,
        pending.stateHash,
      ],
    );
    return result === null ? null : decodeEnvelope(result);
  };

  // Initial connection only. A trusted provider adapter must supply the
  // confirmed refresh expiry, never a browser value or an invented duration.
  async function persistFirst(
    candidate: ConnectionCandidate,
    refreshExpiresAt: string,
  ): Promise<boolean> {
    if (
      candidate.chargesEnabled !== false ||
      candidate.refundsEnabled !== false ||
      !Number.isFinite(Date.parse(candidate.accessExpiresAt)) ||
      !Number.isFinite(Date.parse(refreshExpiresAt)) ||
      Date.parse(refreshExpiresAt) < Date.parse(candidate.accessExpiresAt)
    ) {
      return false;
    }
    const result = await single(
      "select pilotoki_payment_private.finalize_helloasso_connection($1::text,$2::uuid,$3::uuid,$4::text,$5::text,$6::text,$7::uuid,$8::text,$9::text,$10::text,$11::text,$12::timestamptz,$13::timestamptz) as value",
      [
        candidate.stateHash,
        candidate.actorId,
        candidate.clubId,
        candidate.environment,
        candidate.redirectUri,
        candidate.organizationSlug,
        candidate.credentialRef,
        candidate.compliance,
        candidate.envelope.keyVersion,
        candidate.envelope.nonce,
        candidate.envelope.ciphertext,
        candidate.accessExpiresAt,
        refreshExpiresAt,
      ],
    );
    return result === true;
  }

  // The caller must obtain the existing reference and revision from a
  // trusted lookup before encrypting the replacement tokens. SQL rechecks both.
  async function persistReconnect(
    candidate: ConnectionCandidate,
    refreshExpiresAt: string,
    expectedRevision: number,
  ): Promise<boolean> {
    if (
      candidate.chargesEnabled !== false ||
      candidate.refundsEnabled !== false ||
      !Number.isSafeInteger(expectedRevision) ||
      expectedRevision < 1 ||
      !Number.isFinite(Date.parse(candidate.accessExpiresAt)) ||
      !Number.isFinite(Date.parse(refreshExpiresAt)) ||
      Date.parse(refreshExpiresAt) < Date.parse(candidate.accessExpiresAt)
    ) {
      return false;
    }
    const result = await single(
      "select pilotoki_payment_private.reconnect_helloasso_connection($1::text,$2::uuid,$3::uuid,$4::text,$5::text,$6::text,$7::uuid,$8::bigint,$9::text,$10::text,$11::text,$12::text,$13::timestamptz,$14::timestamptz) as value",
      [
        candidate.stateHash,
        candidate.actorId,
        candidate.clubId,
        candidate.environment,
        candidate.redirectUri,
        candidate.organizationSlug,
        candidate.credentialRef,
        expectedRevision,
        candidate.compliance,
        candidate.envelope.keyVersion,
        candidate.envelope.nonce,
        candidate.envelope.ciphertext,
        candidate.accessExpiresAt,
        refreshExpiresAt,
      ],
    );
    return result === true;
  }

  async function resolveTarget(binding: Binding): Promise<
    | { kind: "first" }
    | {
        kind: "existing";
        organizationSlug: string;
        credentialRef: string;
        revision: number;
      }
  > {
    const value = await single(
      "select pilotoki_payment_private.resolve_helloasso_connection_target($1::uuid,$2::uuid,$3::text) as value",
      [binding.actorId, binding.clubId, binding.environment],
    );
    if (!isRecord(value)) throw new Error("Connection target unavailable");
    if (value.kind === "first") return { kind: "first" };
    if (
      value.kind !== "existing" ||
      typeof value.organizationSlug !== "string" ||
      !/^[A-Za-z0-9][A-Za-z0-9_-]*$/.test(value.organizationSlug) ||
      typeof value.credentialRef !== "string" ||
      !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(
        value.credentialRef,
      ) ||
      typeof value.revision !== "number" ||
      !Number.isSafeInteger(value.revision) ||
      value.revision < 1
    ) {
      throw new Error("Invalid connection target");
    }
    return {
      kind: "existing",
      organizationSlug: value.organizationSlug,
      credentialRef: value.credentialRef,
      revision: value.revision,
    };
  }

  return {
    resolveTarget,
    authorize,
    saveState,
    consumeState,
    status,
    persistFirst,
    persistReconnect,
  };
}
