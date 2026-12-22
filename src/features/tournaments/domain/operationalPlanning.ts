import {
  validatePlanning,
  planningSlotRange,
  type PlanningAssignment,
  type PlanningSlot,
} from "./planningEngine.js";
import type {
  PlanningMatch,
  TeamPlanningAvailability,
} from "./planningEngine.js";

export const OPERATIONAL_PLAYER_REST_MINUTES = 24 * 60;

export type OperationalPlayerCommitment = {
  tournamentId: string;
  matchId: string;
  playerKeys: string[];
  startMinute: number;
  endMinute: number;
};

type TournamentPlanningWorkspace = {
  tournament: { id?: string; minimumRestMinutes: number; poolEndsOn?: string };
  externalCommitments?: OperationalPlayerCommitment[];
  series?: Array<{ id: string; poolEndsOnOverride?: string | null }>;
  matches: PlanningMatch[];
  slots: PlanningSlot[];
  availability: TeamPlanningAvailability[];
  playerIdsByTeam: ReadonlyMap<string, readonly string[]>;
  planning: PlanningAssignment[];
};

export const planningSignature = (assignments: PlanningAssignment[]) =>
  JSON.stringify(
    [...assignments]
      .sort((a, b) => a.matchId.localeCompare(b.matchId))
      .map(({ matchId, slotId }) => [matchId, slotId]),
  );

export function effectivePoolEnd(
  workspace: TournamentPlanningWorkspace,
  seriesId: string,
) {
  return (
    workspace.series?.find((series) => series.id === seriesId)
      ?.poolEndsOnOverride || workspace.tournament.poolEndsOn
  );
}

export function operationalConstraints(
  workspaces: TournamentPlanningWorkspace[],
) {
  const slots = new Map<string, PlanningSlot>();
  const allowedSlotIdsByMatch = new Map<string, Set<string>>();
  const playerIdsByTeam = new Map<string, readonly string[]>();
  const included = new Set(
    workspaces.map((workspace) => workspace.tournament.id).filter(Boolean),
  );
  const blockers = new Map<string, OperationalPlayerCommitment>();
  for (const workspace of workspaces) {
    for (const commitment of workspace.externalCommitments ?? []) {
      if (!included.has(commitment.tournamentId))
        blockers.set(commitment.matchId, commitment);
    }
    for (const [teamId, keys] of workspace.playerIdsByTeam)
      playerIdsByTeam.set(teamId, keys);
  }
  const byPlayer = new Map<string, OperationalPlayerCommitment[]>();
  for (const commitment of blockers.values()) {
    for (const key of commitment.playerKeys) {
      const current = byPlayer.get(key) ?? [];
      current.push(commitment);
      byPlayer.set(key, current);
    }
  }
  const minimumRestMinutes = Math.max(
    OPERATIONAL_PLAYER_REST_MINUTES,
    ...workspaces.map((workspace) => workspace.tournament.minimumRestMinutes),
  );
  for (const workspace of workspaces) {
    const allowedByDeadline = new Map<string | undefined, PlanningSlot[]>();
    for (const slot of workspace.slots) slots.set(slot.id, slot);
    for (const match of workspace.matches) {
      const deadline = effectivePoolEnd(workspace, match.seriesId);
      let candidates = allowedByDeadline.get(deadline);
      if (!candidates) {
        candidates = workspace.slots.filter(
          (slot) => !deadline || slot.date <= deadline,
        );
        allowedByDeadline.set(deadline, candidates);
      }
      const commitments = new Set(
        [
          ...(playerIdsByTeam.get(match.teamAId) ?? []),
          ...(playerIdsByTeam.get(match.teamBId) ?? []),
        ].flatMap((key) => byPlayer.get(key) ?? []),
      );
      const allowed = new Set(
        candidates
          .filter((slot) => {
            if (!commitments.size) return true;
            const range = planningSlotRange(slot);
            return [...commitments].every(
              (other) =>
                range.start >= other.endMinute + minimumRestMinutes ||
                other.startMinute >= range.end + minimumRestMinutes,
            );
          })
          .map((slot) => slot.id),
      );
      allowedSlotIdsByMatch.set(match.id, allowed);
    }
  }
  return {
    matches: workspaces.flatMap((workspace) => workspace.matches),
    slots: [...slots.values()],
    availability: workspaces.flatMap((workspace) => workspace.availability),
    minimumRestMinutes,
    allowedSlotIdsByMatch,
    playerIdsByTeam,
  };
}

const composition = (workspace: TournamentPlanningWorkspace) =>
  JSON.stringify(
    workspace.matches
      .map(({ id, poolId, teamAId, teamBId }) => [id, poolId, teamAId, teamBId])
      .sort((a, b) => a[0].localeCompare(b[0])),
  );

export function draftKey(userId: string, clubScope: string, id: string) {
  return `pilotoki:planning-draft:v1:${userId}:${clubScope}:${id}`;
}

export function serializePlanningDraft(
  workspace: TournamentPlanningWorkspace,
  assignments: PlanningAssignment[],
) {
  return JSON.stringify({
    baseline: planningSignature(workspace.planning),
    composition: composition(workspace),
    assignments,
  });
}

export function restorePlanningDraft(
  workspace: TournamentPlanningWorkspace,
  raw: string | null,
) {
  if (!raw) return { assignments: workspace.planning, stale: false };
  try {
    const value = JSON.parse(raw);
    if (
      value.baseline !== planningSignature(workspace.planning) ||
      value.composition !== composition(workspace) ||
      !Array.isArray(value.assignments) ||
      !value.assignments.every((entry: unknown) =>
        Boolean(
          entry &&
          typeof entry === "object" &&
          "matchId" in entry &&
          typeof entry.matchId === "string" &&
          "slotId" in entry &&
          typeof entry.slotId === "string",
        ),
      ) ||
      !validatePlanning({
        ...operationalConstraints([workspace]),
        assignments: value.assignments,
      }).valid
    )
      return { assignments: workspace.planning, stale: true };
    return {
      assignments: value.assignments as PlanningAssignment[],
      stale: false,
    };
  } catch {
    return { assignments: workspace.planning, stale: true };
  }
}
