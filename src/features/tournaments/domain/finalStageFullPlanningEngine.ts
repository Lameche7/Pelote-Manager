import type {
  PlanningSlot,
  TeamPlanningAvailability,
} from "./planningEngine.js";
import {
  isFinalStageSlotCommonForNode,
  type FinalStagePlanningAssignment,
  type FinalStagePlanningDiagnostic,
  type FinalStagePlanningNode,
  type FinalStagePlanningProposal,
  type FinalStagePlanningValidation,
} from "./finalStagePlanningEngine.js";

/** Filter automatic candidates only; existing manual/published allocations stay fixed. */
export const automaticFinalPlanningSlots = (
  slots: PlanningSlot[],
  excludeLateStarts: boolean,
): PlanningSlot[] =>
  excludeLateStarts
    ? slots.filter((slot) => slot.startsAt.slice(0, 5) !== "21:30")
    : slots;

const timeToMinutes = (value: string) => {
  const [hours = "0", minutes = "0"] = value.split(":");
  return Number(hours) * 60 + Number(minutes);
};

const dateOrdinal = (date: string) => {
  const [year = "0", month = "1", day = "1"] = date.split("-");
  return Math.floor(
    Date.UTC(Number(year), Number(month) - 1, Number(day)) / 86_400_000,
  );
};

/**
 * Keep each knockout round in its own chronological window.
 * The cut-offs scale with the tournament duration; for Lourdes (Nov 16–Dec 12)
 * they end on Nov 20 (barrages), Nov 27 (1/8), Dec 4 (1/4),
 * Dec 10 (1/2), with the final on Dec 12.
 */
export const finalRoundDateWindow = ({
  node,
  nodes,
  finalsStartsOn,
  finalsEndsOn,
}: {
  node: FinalStagePlanningNode;
  nodes: FinalStagePlanningNode[];
  finalsStartsOn: string;
  finalsEndsOn: string;
}): { earliest: string; latest: string } => {
  const start = dateOrdinal(finalsStartsOn);
  const end = dateOrdinal(finalsEndsOn);
  const days = Math.max(0, end - start);
  const fraction: Record<string, number> = {
    preliminary: 4,
    round_of_32: 8,
    round_of_16: 11,
    quarterfinal: 18,
    semifinal: 24,
    final: 26,
  };
  const offset = (round: string) =>
    Math.min(days, Math.floor((days * (fraction[round] ?? 26)) / 26));
  const rounds = [
    ...new Map(
      nodes
        .filter((candidate) => candidate.seriesId === node.seriesId)
        .map((candidate) => [candidate.roundNumber, candidate.round]),
    ).entries(),
  ].sort((left, right) => left[0] - right[0]);
  const index = rounds.findIndex(([number]) => number === node.roundNumber);
  const previous = index > 0 ? rounds[index - 1]?.[1] : null;
  const firstDay =
    node.round === "final"
      ? end
      : previous
        ? start + offset(previous) + 1
        : start;
  const lastDay = start + offset(node.round);
  const toDate = (ordinal: number) =>
    new Date(ordinal * 86_400_000).toISOString().slice(0, 10);
  return {
    earliest: toDate(
      Math.max(
        firstDay,
        node.poolEndsOnOverride
          ? dateOrdinal(node.poolEndsOnOverride) + 1
          : firstDay,
      ),
    ),
    latest: toDate(lastDay),
  };
};

const slotWithinRound = (
  node: FinalStagePlanningNode,
  slot: PlanningSlot,
  nodes: FinalStagePlanningNode[],
  finalsStartsOn?: string,
  finalsEndsOn?: string,
) => {
  if (node.poolEndsOnOverride && slot.date <= node.poolEndsOnOverride)
    return false;
  if (!finalsStartsOn || !finalsEndsOn) return true;
  const window = finalRoundDateWindow({
    node,
    nodes,
    finalsStartsOn,
    finalsEndsOn,
  });
  return slot.date >= window.earliest && slot.date <= window.latest;
};

/**
 * Only a round lacking *any* common availability in its standard window may
 * use a limited exception. Two days are kept before the next round deadline
 * and the final itself is never moved off its official date.
 */
export const finalRoundExceptionWindow = (args: {
  node: FinalStagePlanningNode;
  nodes: FinalStagePlanningNode[];
  finalsStartsOn: string;
  finalsEndsOn: string;
}) => {
  const normal = finalRoundDateWindow(args);
  const { node, nodes, finalsStartsOn, finalsEndsOn } = args;
  if (node.round === "final" || node.round === "semifinal") return normal;
  const next = nodes
    .filter(
      (candidate) =>
        candidate.seriesId === node.seriesId &&
        candidate.roundNumber > node.roundNumber,
    )
    .sort((a, b) => a.roundNumber - b.roundNumber)[0];
  if (!next) return normal;
  const nextDeadline = finalRoundDateWindow({
    node: next,
    nodes,
    finalsStartsOn,
    finalsEndsOn,
  }).latest;
  const latestOrdinal = Math.min(
    dateOrdinal(normal.latest) + 4,
    dateOrdinal(nextDeadline) - 2,
  );
  return {
    earliest: normal.earliest,
    latest: new Date(
      Math.max(dateOrdinal(normal.latest), latestOrdinal) * 86_400_000,
    )
      .toISOString()
      .slice(0, 10),
  };
};

export const finalRoundAvailableSlots = ({
  node,
  nodes,
  slots,
  availability,
  finalsStartsOn,
  finalsEndsOn,
}: {
  node: FinalStagePlanningNode;
  nodes: FinalStagePlanningNode[];
  slots: PlanningSlot[];
  availability: TeamPlanningAvailability[];
  finalsStartsOn?: string;
  finalsEndsOn?: string;
}) => {
  // A future bracket position is a provisional reservation, not a matchup:
  // do not require every possible winner to share the same availability.
  // Once both opponents are known, ordinary availability rules apply.
  const afterPools = slots.filter(
    (slot) => !node.poolEndsOnOverride || slot.date > node.poolEndsOnOverride,
  );
  const common =
    !node.actualMatchId && node.round !== "preliminary"
      ? afterPools
      : afterPools.filter((slot) =>
          isFinalStageSlotCommonForNode({ node, slot, availability }),
        );
  if (!finalsStartsOn || !finalsEndsOn) {
    return { normal: common, candidates: common, exception: false };
  }
  const normal = common.filter((slot) =>
    slotWithinRound(node, slot, nodes, finalsStartsOn, finalsEndsOn),
  );
  if (normal.length > 0) {
    return { normal, candidates: normal, exception: false };
  }
  const window = finalRoundExceptionWindow({
    node,
    nodes,
    finalsStartsOn,
    finalsEndsOn,
  });
  const candidates = common.filter(
    (slot) => slot.date >= window.earliest && slot.date <= window.latest,
  );
  return {
    normal,
    candidates,
    exception: candidates.length > 0,
  };
};

const slotRange = (slot: PlanningSlot) => {
  const day = dateOrdinal(slot.date) * 1_440;
  return {
    start: day + timeToMinutes(slot.startsAt),
    end: day + timeToMinutes(slot.endsAt),
  };
};

/**
 * An earlier fixture constrains a later one only if its winner can
 * actually reach that fixture. Walk the full dependency chain (not just
 * adjacent rounds). Unrelated barrages and eighths can be interleaved.
 */
const dependsOn = (
  laterNode: FinalStagePlanningNode,
  earlierNodeId: string,
  nodeById: Map<string, FinalStagePlanningNode>,
  seen = new Set<string>(),
): boolean => {
  if (seen.has(laterNode.id)) return false;
  seen.add(laterNode.id);
  return laterNode.dependencyNodeIds.some((dependencyId) => {
    if (dependencyId === earlierNodeId) return true;
    const parent = nodeById.get(dependencyId);
    return parent ? dependsOn(parent, earlierNodeId, nodeById, seen) : false;
  });
};

const stageOrderIsValid = ({
  node,
  slot,
  assignments,
  nodeById,
  slotById,
  minimumRestMinutes,
}: {
  node: FinalStagePlanningNode;
  slot: PlanningSlot;
  assignments: FinalStagePlanningAssignment[];
  nodeById: Map<string, FinalStagePlanningNode>;
  slotById: Map<string, PlanningSlot>;
  minimumRestMinutes: number;
}) => {
  const candidate = slotRange(slot);

  for (const assignment of assignments) {
    if (assignment.nodeId === node.id) continue;
    const otherNode = nodeById.get(assignment.nodeId);
    const otherSlot = slotById.get(assignment.slotId);
    if (!otherNode || !otherSlot || otherNode.seriesId !== node.seriesId) {
      continue;
    }
    if (otherNode.roundNumber === node.roundNumber) continue;

    const other = slotRange(otherSlot);
    if (
      otherNode.roundNumber < node.roundNumber &&
      dependsOn(node, otherNode.id, nodeById) &&
      candidate.start - other.end < minimumRestMinutes
    ) {
      return false;
    }
    if (
      otherNode.roundNumber > node.roundNumber &&
      dependsOn(otherNode, node.id, nodeById) &&
      other.start - candidate.end < minimumRestMinutes
    ) {
      return false;
    }
  }

  return true;
};

export const validateFullFinalStagePlanning = ({
  nodes,
  slots,
  availability,
  assignments,
  minimumRestMinutes = 0,
  respectAvailability = false,
  allowManualRoundDateOverride = false,
  finalsStartsOn,
  finalsEndsOn,
}: {
  nodes: FinalStagePlanningNode[];
  slots: PlanningSlot[];
  availability: TeamPlanningAvailability[];
  assignments: FinalStagePlanningAssignment[];
  minimumRestMinutes?: number;
  respectAvailability?: boolean;
  allowManualRoundDateOverride?: boolean;
  finalsStartsOn?: string;
  finalsEndsOn?: string;
}): FinalStagePlanningValidation => {
  const diagnostics: FinalStagePlanningDiagnostic[] = [];
  const nodeById = new Map(nodes.map((node) => [node.id, node]));
  const slotById = new Map(slots.map((slot) => [slot.id, slot]));
  const seenNodes = new Set<string>();
  const seenSlots = new Set<string>();

  for (const assignment of assignments) {
    const node = nodeById.get(assignment.nodeId);
    const slot = slotById.get(assignment.slotId);
    if (
      !node ||
      !slot ||
      seenNodes.has(assignment.nodeId) ||
      seenSlots.has(assignment.slotId)
    ) {
      diagnostics.push({
        nodeId: assignment.nodeId,
        code: "invalid_assignment",
        message: "Ce créneau crée un doublon ou n’existe plus.",
      });
      continue;
    }
    seenNodes.add(assignment.nodeId);
    seenSlots.add(assignment.slotId);
  }

  for (const assignment of assignments) {
    const node = nodeById.get(assignment.nodeId);
    const slot = slotById.get(assignment.slotId);
    if (!node || !slot) continue;

    if (node.poolEndsOnOverride && slot.date <= node.poolEndsOnOverride) {
      diagnostics.push({
        nodeId: node.id,
        code: "invalid_assignment",
        message:
          "La phase finale doit commencer après la fin des poules de cette série.",
      });
      continue;
    }
    const normalWindow =
      finalsStartsOn && finalsEndsOn
        ? finalRoundDateWindow({ node, nodes, finalsStartsOn, finalsEndsOn })
        : null;
    const exceptionWindow =
      finalsStartsOn && finalsEndsOn
        ? finalRoundExceptionWindow({
            node,
            nodes,
            finalsStartsOn,
            finalsEndsOn,
          })
        : null;
    const withinException =
      exceptionWindow &&
      slot.date >= exceptionWindow.earliest &&
      slot.date <= exceptionWindow.latest;
    const withinNormal =
      normalWindow &&
      slot.date >= normalWindow.earliest &&
      slot.date <= normalWindow.latest;
    if (
      normalWindow &&
      !withinNormal &&
      !allowManualRoundDateOverride &&
      !(withinException && !respectAvailability)
    ) {
      diagnostics.push({
        nodeId: node.id,
        code: "invalid_assignment",
        message: "Ce créneau ne respecte pas la période de ce tour.",
      });
      continue;
    }

    if (
      respectAvailability &&
      !isFinalStageSlotCommonForNode({ node, slot, availability })
    ) {
      diagnostics.push({
        nodeId: node.id,
        code: "invalid_assignment",
        message: "Ce créneau n’est pas commun aux équipes concernées.",
      });
      continue;
    }

    if (
      !stageOrderIsValid({
        node,
        slot,
        assignments,
        nodeById,
        slotById,
        minimumRestMinutes,
      })
    ) {
      diagnostics.push({
        nodeId: node.id,
        code: "invalid_assignment",
        message:
          "Ce créneau précède une rencontre dont il dépend ou ne respecte pas le repos entre ces deux parties.",
      });
    }
  }

  return { valid: diagnostics.length === 0, diagnostics };
};

const signature = (assignments: FinalStagePlanningAssignment[]) =>
  [...assignments]
    .sort((left, right) => left.nodeId.localeCompare(right.nodeId))
    .map((assignment) => `${assignment.nodeId}|${assignment.slotId}`)
    .join(";");

export const generateFullFinalStagePlanning = ({
  nodes,
  slots,
  availability,
  existingAssignments = [],
  fixedNodeIds = [],
  minimumRestMinutes = 0,
  iterations = 400,
  random = Math.random,
  finalsStartsOn,
  finalsEndsOn,
  excludeStartsAt2130 = false,
  nonCandidateSlotIds = [],
}: {
  nodes: FinalStagePlanningNode[];
  slots: PlanningSlot[];
  availability: TeamPlanningAvailability[];
  existingAssignments?: FinalStagePlanningAssignment[];
  fixedNodeIds?: string[];
  minimumRestMinutes?: number;
  iterations?: number;
  random?: () => number;
  finalsStartsOn?: string;
  finalsEndsOn?: string;
  excludeStartsAt2130?: boolean;
  nonCandidateSlotIds?: string[];
}): FinalStagePlanningProposal => {
  const nodeById = new Map(nodes.map((node) => [node.id, node]));
  const slotById = new Map(slots.map((slot) => [slot.id, slot]));
  const fixed = new Set(fixedNodeIds);
  const notAutomatic = new Set(nonCandidateSlotIds);
  const candidateSlots = automaticFinalPlanningSlots(
    slots.filter((slot) => !notAutomatic.has(slot.id)),
    excludeStartsAt2130,
  );
  const commonSlots = new Map(
    nodes.map((node) => [
      node.id,
      finalRoundAvailableSlots({
        node,
        nodes,
        slots: candidateSlots,
        availability,
        finalsStartsOn,
        finalsEndsOn,
      }).candidates,
    ]),
  );
  let best: FinalStagePlanningProposal | null = null;

  const attempt = (): FinalStagePlanningProposal => {
    const assignments = existingAssignments.filter(
      (assignment) =>
        nodeById.has(assignment.nodeId) && slotById.has(assignment.slotId),
    );
    // Bipartite augmenting-path matching rather than first-fit: if a new match
    // needs an occupied slot, move the occupant to another compatible slot.
    // Fixed, manually assigned, validated and published nodes are never moved.
    const byNode = new Map(
      assignments.map((item) => [item.nodeId, item.slotId]),
    );
    const bySlot = new Map(
      assignments.map((item) => [item.slotId, item.nodeId]),
    );
    const editable = nodes
      .filter((node) => !fixed.has(node.id) && !byNode.has(node.id))
      .sort((left, right) => {
        if (left.roundNumber !== right.roundNumber) {
          return left.roundNumber - right.roundNumber;
        }
        const difference =
          (commonSlots.get(left.id)?.length ?? 0) -
          (commonSlots.get(right.id)?.length ?? 0);
        return difference !== 0 ? difference : random() - 0.5;
      });

    const canPlace = (node: FinalStagePlanningNode, slot: PlanningSlot) =>
      stageOrderIsValid({
        node,
        slot,
        assignments: [...byNode.entries()].map(([nodeId, slotId]) => ({
          nodeId,
          slotId,
        })),
        nodeById,
        slotById,
        minimumRestMinutes,
      });

    const moveToSlot = (
      node: FinalStagePlanningNode,
      visited: Set<string>,
    ): boolean => {
      const candidates = [...(commonSlots.get(node.id) ?? [])].sort((a, b) => {
        const time = slotRange(a).start - slotRange(b).start;
        // Alternate early candidates across attempts to avoid local minima.
        return time === 0 ? random() - 0.5 : time;
      });
      for (const slot of candidates) {
        if (visited.has(slot.id) || !canPlace(node, slot)) continue;
        visited.add(slot.id);
        const occupantId = bySlot.get(slot.id);
        if (
          occupantId &&
          (fixed.has(occupantId) ||
            nodeById.get(occupantId)?.roundNumber !== node.roundNumber)
        ) {
          continue;
        }
        if (occupantId) {
          const occupant = nodeById.get(occupantId);
          if (!occupant) continue;
          bySlot.delete(slot.id);
          byNode.delete(occupantId);
          if (!moveToSlot(occupant, visited)) {
            byNode.set(occupantId, slot.id);
            bySlot.set(slot.id, occupantId);
            continue;
          }
        }
        byNode.set(node.id, slot.id);
        bySlot.set(slot.id, node.id);
        return true;
      }
      return false;
    };

    for (const node of editable) {
      moveToSlot(node, new Set<string>());
    }
    assignments.splice(
      0,
      assignments.length,
      ...[...byNode.entries()].map(([nodeId, slotId]) => ({ nodeId, slotId })),
    );
    const assignedNodes = new Set(byNode.keys());

    const unscheduledNodeIds = nodes
      .filter((node) => !assignedNodes.has(node.id))
      .map((node) => node.id);
    const diagnostics = unscheduledNodeIds.map((nodeId) => {
      const node = nodeById.get(nodeId);
      const commonCount = node ? (commonSlots.get(node.id)?.length ?? 0) : 0;
      return commonCount === 0
        ? {
            nodeId,
            code: "no_common_availability" as const,
            message:
              "Aucun créneau commun : la partie reste à programmer manuellement.",
          }
        : {
            nodeId,
            code: "capacity_conflict" as const,
            message:
              "Des créneaux communs existent mais les terrains ou l’ordre des étapes empêchent le placement automatique.",
          };
    });

    return { assignments, unscheduledNodeIds, diagnostics };
  };

  for (let index = 0; index < Math.max(1, iterations); index += 1) {
    const candidate = attempt();
    if (
      !best ||
      candidate.unscheduledNodeIds.length < best.unscheduledNodeIds.length ||
      (candidate.unscheduledNodeIds.length === best.unscheduledNodeIds.length &&
        signature(candidate.assignments) < signature(best.assignments))
    ) {
      best = candidate;
    }
  }

  return (
    best ?? {
      assignments: existingAssignments,
      unscheduledNodeIds: nodes.map((node) => node.id),
      diagnostics: [],
    }
  );
};
