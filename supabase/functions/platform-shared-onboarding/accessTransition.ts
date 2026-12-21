// Trusted server-side coordination. The technical pause endpoint is
// separately opt-in and does not change commercial subscription status.
type Rpc = (name: string, args: Record<string, unknown>) => Promise<unknown>;
type AccessState = { paused: boolean; revision: number };
type Mirror = {
  business_access_paused: boolean;
  business_access_revision: number;
  pending_access_paused: boolean | null;
  pending_access_revision: number | null;
};

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const isRevision = (value: unknown): value is number =>
  typeof value === "number" && Number.isSafeInteger(value) && value >= 0;

export function parseAccessState(value: unknown): AccessState {
  const state = value as AccessState | null;
  if (
    !state ||
    typeof state.paused !== "boolean" ||
    !isRevision(state.revision)
  )
    throw new Error("Invalid business access state");
  return { paused: state.paused, revision: state.revision };
}

export function classifySharedAccess(mirror: Mirror, observed: AccessState) {
  const before =
    mirror.business_access_paused === observed.paused &&
    mirror.business_access_revision === observed.revision;
  const after =
    mirror.pending_access_paused === observed.paused &&
    mirror.pending_access_revision === observed.revision;
  const state =
    mirror.pending_access_revision === null
      ? before
        ? "confirmed"
        : "mismatch"
      : before || after
        ? "pending"
        : "mismatch";
  return { ...observed, state };
}

export type SharedAccessCommand = {
  expectedRevision: number;
  targetPaused: boolean;
};

// Use the acknowledged revision, even if the business database already
// applied a pending transition. Never derive the opposite command from a
// partially applied state. Block divergence and unverified reactivation.
export function deriveSharedAccessCommand(
  mirror: Mirror,
  observed: AccessState,
  firstAdminReady: boolean,
  pauseBlockers: number,
): SharedAccessCommand | null {
  if (
    !isRevision(mirror.business_access_revision) ||
    !isRevision(pauseBlockers) ||
    typeof mirror.business_access_paused !== "boolean" ||
    (mirror.pending_access_revision === null
      ? mirror.pending_access_paused !== null
      : mirror.pending_access_revision !==
          mirror.business_access_revision + 1 ||
        typeof mirror.pending_access_paused !== "boolean" ||
        mirror.pending_access_paused === mirror.business_access_paused) ||
    classifySharedAccess(mirror, observed).state === "mismatch"
  )
    return null;

  const targetPaused =
    mirror.pending_access_paused ?? !mirror.business_access_paused;
  if (
    (targetPaused && !observed.paused && pauseBlockers > 0) ||
    (!targetPaused && observed.paused && !firstAdminReady)
  )
    return null;
  return { expectedRevision: mirror.business_access_revision, targetPaused };
}

export function matchesSharedAccessCommand(
  payload: unknown,
  command: SharedAccessCommand | null,
): boolean {
  if (!payload || typeof payload !== "object" || !command) return false;
  const input = payload as Record<string, unknown>;
  return (
    input.confirm === true &&
    input.expectedRevision === command.expectedRevision &&
    input.targetPaused === command.targetPaused
  );
}

export async function coordinateSharedAccessTransition({
  central,
  business,
  clubId,
  actorId,
  expectedRevision,
  targetPaused,
}: {
  central: Rpc;
  business: Rpc;
  clubId: string;
  actorId: string;
  expectedRevision: number;
  targetPaused: boolean;
}): Promise<AccessState> {
  if (
    !uuid.test(clubId) ||
    !uuid.test(actorId) ||
    !isRevision(expectedRevision) ||
    expectedRevision >= Number.MAX_SAFE_INTEGER ||
    typeof targetPaused !== "boolean"
  )
    throw new Error("Invalid access transition");

  const plan = (await central("platform_prepare_shared_access_transition", {
    target_club_id: clubId,
    actor_id: actorId,
    expected_revision: expectedRevision,
    target_paused: targetPaused,
  })) as {
    businessClubId: string;
    expectedRevision: number;
    targetRevision: number;
    paused: boolean;
    pending: boolean;
  } | null;
  if (
    !plan ||
    typeof plan.businessClubId !== "string" ||
    !uuid.test(plan.businessClubId) ||
    !isRevision(plan.expectedRevision) ||
    !isRevision(plan.targetRevision) ||
    plan.paused !== targetPaused ||
    typeof plan.pending !== "boolean" ||
    (plan.pending
      ? plan.expectedRevision !== expectedRevision ||
        plan.targetRevision !== expectedRevision + 1
      : plan.expectedRevision !== plan.targetRevision ||
        ![expectedRevision, expectedRevision + 1].includes(plan.targetRevision))
  )
    throw new Error("Invalid access plan");

  const mapping = {
    target_platform_club_id: clubId,
    target_business_club_id: plan.businessClubId,
  };
  const read = async () =>
    parseAccessState(
      await business("business_get_shared_access_state", mapping),
    );
  const matches = (state: AccessState) =>
    state.revision === plan.targetRevision && state.paused === targetPaused;

  const before = await read();
  if (!matches(before)) {
    if (
      !plan.pending ||
      before.revision !== plan.expectedRevision ||
      before.paused === targetPaused
    )
      throw new Error("Business access diverged from plan");

    const applied = parseAccessState(
      await business("business_set_shared_access_state", {
        ...mapping,
        expected_revision: plan.expectedRevision,
        target_paused: targetPaused,
      }),
    );
    if (!matches(applied)) throw new Error("Business transition not applied");
  }

  // Never acknowledge solely on the mutation response. Read committed state
  // again; reject any later revision instead of rolling it back.
  const observed = await read();
  if (!matches(observed)) throw new Error("Business access not confirmed");
  const ack = (await central("platform_confirm_shared_access_transition", {
    target_club_id: clubId,
    actor_id: actorId,
    target_business_club_id: plan.businessClubId,
    observed_revision: observed.revision,
    observed_paused: observed.paused,
  })) as (AccessState & { pending: boolean }) | null;
  if (!ack || ack.pending !== false || !matches(parseAccessState(ack)))
    throw new Error("Central acknowledgement not confirmed");
  return observed;
}
