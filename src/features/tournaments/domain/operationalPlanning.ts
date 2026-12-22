import {
  validatePlanning,
  type PlanningAssignment,
  type PlanningSlot,
} from "./planningEngine.js";
import type {
  PlanningMatch,
  TeamPlanningAvailability,
} from "./planningEngine.js";

type TournamentPlanningWorkspace = {
  tournament: { minimumRestMinutes: number };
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

export function operationalConstraints(
  workspaces: TournamentPlanningWorkspace[],
) {
  const slots = new Map<string, PlanningSlot>();
  const allowedSlotIdsByMatch = new Map<string, Set<string>>();
  const playerIdsByTeam = new Map<string, readonly string[]>();
  for (const workspace of workspaces) {
    const allowed = new Set(workspace.slots.map((slot) => slot.id));
    for (const slot of workspace.slots) slots.set(slot.id, slot);
    for (const match of workspace.matches)
      allowedSlotIdsByMatch.set(match.id, allowed);
    for (const [teamId, keys] of workspace.playerIdsByTeam)
      playerIdsByTeam.set(teamId, keys);
  }
  return {
    matches: workspaces.flatMap((workspace) => workspace.matches),
    slots: [...slots.values()],
    availability: workspaces.flatMap((workspace) => workspace.availability),
    minimumRestMinutes: Math.max(
      0,
      ...workspaces.map((workspace) => workspace.tournament.minimumRestMinutes),
    ),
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
