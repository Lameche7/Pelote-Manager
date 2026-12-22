export type PlanningPoolInput = {
  id: string;
  seriesId: string;
  displayOrder: number;
  teamIds: string[];
};

export type PlanningMatch = {
  id: string;
  poolId: string;
  seriesId: string;
  teamAId: string;
  teamBId: string;
  displayOrder: number;
};

export type PlanningSlot = {
  id: string;
  resourceId: string;
  resourceName: string;
  date: string;
  startsAt: string;
  endsAt: string;
  absoluteStartMinute?: number;
  absoluteEndMinute?: number;
};

export type TeamPlanningAvailability = {
  teamId: string;
  slots: Array<{
    date: string;
    startsAt: string;
    endsAt: string;
  }>;
};

export type PlanningAssignment = {
  matchId: string;
  slotId: string;
};

export type PlanningDiagnostic = {
  severity: "info" | "warning" | "error";
  code:
    | "complete"
    | "no_common_availability"
    | "capacity_conflict"
    | "invalid_assignment";
  message: string;
  matchId?: string;
};

export type PlanningQuality = {
  score: number;
  completionRate: number;
  availabilityRate: number;
  restRate: number;
  distributionRate: number;
  weeklyExcess?: number;
  scheduledMatches: number;
  totalMatches: number;
};

export type PlanningProposal = {
  assignments: PlanningAssignment[];
  unscheduledMatchIds: string[];
  diagnostics: PlanningDiagnostic[];
  quality: PlanningQuality;
  lateHourComparison?: { before: number; after: number };
  weeklySearch?: {
    strictScheduled: number;
    totalMatches: number;
    unavoidableTeamIds: string[];
    strictAttempts: number;
  };
};

export type GeneratePlanningOptions = {
  matches: PlanningMatch[];
  slots: PlanningSlot[];
  availability: TeamPlanningAvailability[];
  minimumRestMinutes?: number;
  allowedSlotIdsByMatch?: ReadonlyMap<string, ReadonlySet<string>>;
  playerIdsByTeam?: ReadonlyMap<string, readonly string[]>;
  repairUnscheduled?: boolean;
  optimizeLateHours?: boolean;
  optimizeWeeklyRhythm?: boolean;
  iterations?: number;
  random?: () => number;
};

export type PlanningValidation = {
  valid: boolean;
  diagnostics: PlanningDiagnostic[];
};

const clamp = (value: number, minimum: number, maximum: number) =>
  Math.max(minimum, Math.min(maximum, value));

const availabilityKey = (slot: {
  date: string;
  startsAt: string;
  endsAt: string;
}) => `${slot.date}|${slot.startsAt}|${slot.endsAt}`;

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

// Calendar weeks start on Monday (including across month/year boundaries).
export const planningWeekKey = (date: string) =>
  Math.floor((dateOrdinal(date) + 3) / 7);

export const planningSlotRange = (slot: PlanningSlot) => {
  if (
    typeof slot.absoluteStartMinute === "number" &&
    typeof slot.absoluteEndMinute === "number"
  )
    return { start: slot.absoluteStartMinute, end: slot.absoluteEndMinute };
  const day = dateOrdinal(slot.date) * 1_440;
  return {
    start: day + timeToMinutes(slot.startsAt),
    end: day + timeToMinutes(slot.endsAt),
  };
};

const matchTeams = (match: PlanningMatch) => [match.teamAId, match.teamBId];

const sameMatchPair = (left: PlanningMatch, right: PlanningMatch) =>
  left.poolId === right.poolId &&
  ((left.teamAId === right.teamAId && left.teamBId === right.teamBId) ||
    (left.teamAId === right.teamBId && left.teamBId === right.teamAId));

export const buildRoundRobinMatches = (
  pools: PlanningPoolInput[],
): PlanningMatch[] => {
  const matches: PlanningMatch[] = [];

  for (const pool of pools) {
    let displayOrder = 0;
    for (let left = 0; left < pool.teamIds.length; left += 1) {
      for (let right = left + 1; right < pool.teamIds.length; right += 1) {
        const teamAId = pool.teamIds[left];
        const teamBId = pool.teamIds[right];
        if (!teamAId || !teamBId || teamAId === teamBId) continue;
        matches.push({
          id: `${pool.id}:${teamAId}:${teamBId}`,
          poolId: pool.id,
          seriesId: pool.seriesId,
          teamAId,
          teamBId,
          displayOrder,
        });
        displayOrder += 1;
      }
    }
  }

  return matches;
};

const buildAvailabilityMap = (availability: TeamPlanningAvailability[]) =>
  new Map(
    availability.map((team) => [
      team.teamId,
      new Set(team.slots.map(availabilityKey)),
    ]),
  );

const compatibleSlotsForMatch = (
  match: PlanningMatch,
  slots: PlanningSlot[],
  availabilityMap: Map<string, Set<string>>,
) => {
  const teamA = availabilityMap.get(match.teamAId) ?? new Set<string>();
  const teamB = availabilityMap.get(match.teamBId) ?? new Set<string>();
  return slots.filter((slot) => {
    const key = availabilityKey(slot);
    return teamA.has(key) && teamB.has(key);
  });
};

const hasSufficientRest = (
  match: PlanningMatch,
  slot: PlanningSlot,
  assignments: PlanningAssignment[],
  matchById: Map<string, PlanningMatch>,
  slotById: Map<string, PlanningSlot>,
  minimumRestMinutes: number,
  playerIdsByTeam?: ReadonlyMap<string, readonly string[]>,
) => {
  const candidate = planningSlotRange(slot);
  const teams = new Set(matchTeams(match));
  const players = new Set(
    matchTeams(match).flatMap((teamId) => playerIdsByTeam?.get(teamId) ?? []),
  );

  for (const assignment of assignments) {
    const otherMatch = matchById.get(assignment.matchId);
    const otherSlot = slotById.get(assignment.slotId);
    if (!otherMatch || !otherSlot) continue;
    const other = planningSlotRange(otherSlot);
    if (
      slot.resourceId === otherSlot.resourceId &&
      candidate.start < other.end &&
      candidate.end > other.start
    ) {
      return false;
    }
    const sharedTeam = matchTeams(otherMatch).some((teamId) =>
      teams.has(teamId),
    );
    const sharedPlayer = matchTeams(otherMatch).some((teamId) =>
      (playerIdsByTeam?.get(teamId) ?? []).some((id) => players.has(id)),
    );
    if (sharedTeam && slot.date === otherSlot.date) return false;
    if (!sharedTeam && !sharedPlayer) continue;
    const gap =
      candidate.start >= other.end
        ? candidate.start - other.end
        : other.start >= candidate.end
          ? other.start - candidate.end
          : -1;
    if (gap < minimumRestMinutes) return false;
  }

  return true;
};

const teamDayLoads = (
  assignments: PlanningAssignment[],
  matchById: Map<string, PlanningMatch>,
  slotById: Map<string, PlanningSlot>,
) => {
  const loads = new Map<string, number>();
  for (const assignment of assignments) {
    const match = matchById.get(assignment.matchId);
    const slot = slotById.get(assignment.slotId);
    if (!match || !slot) continue;
    for (const teamId of matchTeams(match)) {
      const key = `${teamId}|${slot.date}`;
      loads.set(key, (loads.get(key) ?? 0) + 1);
    }
  }
  return loads;
};

const candidateLoadScore = (
  match: PlanningMatch,
  slot: PlanningSlot,
  assignments: PlanningAssignment[],
  matchById: Map<string, PlanningMatch>,
  slotById: Map<string, PlanningSlot>,
) => {
  const loads = teamDayLoads(assignments, matchById, slotById);
  const teamLoad = matchTeams(match).reduce(
    (sum, teamId) => sum + (loads.get(`${teamId}|${slot.date}`) ?? 0),
    0,
  );
  const week = planningWeekKey(slot.date);
  const weeklyLoad = assignments.reduce((count, assignment) => {
    const assignedSlot = slotById.get(assignment.slotId);
    const assignedMatch = matchById.get(assignment.matchId);
    if (!assignedSlot || !assignedMatch) return count;
    if (planningWeekKey(assignedSlot.date) !== week) return count;
    return (
      count +
      matchTeams(match).filter((id) => matchTeams(assignedMatch).includes(id))
        .length
    );
  }, 0);
  const globalDayLoad = assignments.reduce((count, assignment) => {
    const assignedSlot = slotById.get(assignment.slotId);
    return count + (assignedSlot?.date === slot.date ? 1 : 0);
  }, 0);
  return (
    weeklyLoad * 100_000 +
    teamLoad * 10_000 +
    globalDayLoad * 100 +
    timeToMinutes(slot.startsAt)
  );
};

const weeklyExcessFor = (
  assignments: PlanningAssignment[],
  matchById: Map<string, PlanningMatch>,
  slotById: Map<string, PlanningSlot>,
) => {
  const loads = new Map<string, number>();
  for (const assignment of assignments) {
    const match = matchById.get(assignment.matchId);
    const slot = slotById.get(assignment.slotId);
    if (!match || !slot) continue;
    for (const id of matchTeams(match)) {
      const key = JSON.stringify([id, planningWeekKey(slot.date)]);
      loads.set(key, (loads.get(key) ?? 0) + 1);
    }
  }
  return [...loads.values()].reduce(
    (sum, count) => sum + Math.max(0, count - 1),
    0,
  );
};

const distributionRate = (
  assignments: PlanningAssignment[],
  matchById: Map<string, PlanningMatch>,
  slotById: Map<string, PlanningSlot>,
) => {
  const loads = [...teamDayLoads(assignments, matchById, slotById).values()];
  if (loads.length === 0) return 100;
  const penalty = loads.reduce(
    (sum, load) => sum + Math.max(0, load - 1) * 12,
    0,
  );
  return clamp(Math.round(100 - penalty / loads.length), 0, 100);
};

const qualityFor = (
  matches: PlanningMatch[],
  assignments: PlanningAssignment[],
  matchById: Map<string, PlanningMatch>,
  slotById: Map<string, PlanningSlot>,
): PlanningQuality => {
  const totalMatches = matches.length;
  const scheduledMatches = assignments.length;
  const completionRate =
    totalMatches === 0
      ? 100
      : Math.round((scheduledMatches / totalMatches) * 100);
  const distribution = distributionRate(assignments, matchById, slotById);
  const score = Math.round(completionRate * 0.8 + distribution * 0.2);
  return {
    score,
    completionRate,
    availabilityRate: scheduledMatches === 0 && totalMatches > 0 ? 0 : 100,
    restRate: scheduledMatches === 0 && totalMatches > 0 ? 0 : 100,
    distributionRate: distribution,
    weeklyExcess: weeklyExcessFor(assignments, matchById, slotById),
    scheduledMatches,
    totalMatches,
  };
};

const proposalIsBetter = (left: PlanningProposal, right: PlanningProposal) => {
  if (left.unscheduledMatchIds.length !== right.unscheduledMatchIds.length) {
    return left.unscheduledMatchIds.length < right.unscheduledMatchIds.length;
  }
  const leftWeekly = left.quality.weeklyExcess ?? 0;
  const rightWeekly = right.quality.weeklyExcess ?? 0;
  if (leftWeekly !== rightWeekly) return leftWeekly < rightWeekly;
  if (left.quality.score !== right.quality.score) {
    return left.quality.score > right.quality.score;
  }
  return left.quality.distributionRate > right.quality.distributionRate;
};

const buildDiagnostics = (
  matches: PlanningMatch[],
  unscheduledMatchIds: string[],
  compatibleSlotCount: Map<string, number>,
): PlanningDiagnostic[] => {
  if (unscheduledMatchIds.length === 0) {
    return [
      {
        severity: "info",
        code: "complete",
        message: `Les ${matches.length} parties de poules sont planifiées.`,
      },
    ];
  }

  return unscheduledMatchIds.map((matchId) => {
    const commonSlots = compatibleSlotCount.get(matchId) ?? 0;
    return commonSlots === 0
      ? {
          severity: "error" as const,
          code: "no_common_availability" as const,
          matchId,
          message:
            "Aucun créneau de disponibilité commun pour cette rencontre.",
        }
      : {
          severity: "error" as const,
          code: "capacity_conflict" as const,
          matchId,
          message: `${commonSlots} créneau(x) commun(s), mais les conflits de terrain, d’équipe ou de repos empêchent le placement.`,
        };
  });
};

export const validatePlanning = ({
  matches,
  slots,
  availability,
  assignments,
  minimumRestMinutes = 0,
  allowedSlotIdsByMatch,
  playerIdsByTeam,
}: Omit<GeneratePlanningOptions, "iterations" | "random"> & {
  assignments: PlanningAssignment[];
}): PlanningValidation => {
  const diagnostics: PlanningDiagnostic[] = [];
  const matchById = new Map(matches.map((match) => [match.id, match]));
  const slotById = new Map(slots.map((slot) => [slot.id, slot]));
  const availabilityMap = buildAvailabilityMap(availability);
  const seenMatches = new Set<string>();
  const seenSlots = new Set<string>();
  const accepted: PlanningAssignment[] = [];

  for (const assignment of assignments) {
    const match = matchById.get(assignment.matchId);
    const slot = slotById.get(assignment.slotId);
    let valid = true;

    if (
      !match ||
      !slot ||
      seenMatches.has(assignment.matchId) ||
      seenSlots.has(assignment.slotId)
    ) {
      valid = false;
    } else {
      const key = availabilityKey(slot);
      const teamA = availabilityMap.get(match.teamAId) ?? new Set<string>();
      const teamB = availabilityMap.get(match.teamBId) ?? new Set<string>();
      if (!teamA.has(key) || !teamB.has(key)) valid = false;
      if (
        allowedSlotIdsByMatch &&
        !allowedSlotIdsByMatch.get(match.id)?.has(slot.id)
      ) {
        valid = false;
      }
      if (
        valid &&
        !hasSufficientRest(
          match,
          slot,
          accepted,
          matchById,
          slotById,
          minimumRestMinutes,
          playerIdsByTeam,
        )
      ) {
        valid = false;
      }
    }

    if (!valid) {
      diagnostics.push({
        severity: "error",
        code: "invalid_assignment",
        matchId: assignment.matchId,
        message:
          "Cette affectation crée un conflit ou ne respecte pas les disponibilités.",
      });
      continue;
    }

    seenMatches.add(assignment.matchId);
    seenSlots.add(assignment.slotId);
    accepted.push(assignment);
  }

  return { valid: diagnostics.length === 0, diagnostics };
};

// Preview edits against a known-valid baseline. Only the affected assignments
// need pairwise checks; the complete plan is validated again when applied.
export const createPlanningEditCheck = (
  options: Omit<GeneratePlanningOptions, "iterations" | "random"> & {
    assignments: PlanningAssignment[];
  },
) => {
  const matchById = new Map(options.matches.map((match) => [match.id, match]));
  const slotById = new Map(options.slots.map((slot) => [slot.id, slot]));
  const availability = buildAvailabilityMap(options.availability);
  const baseline = options.assignments;
  return (removed: ReadonlySet<string>, replacements: PlanningAssignment[]) => {
    const accepted = baseline.filter((entry) => !removed.has(entry.matchId));
    for (const entry of replacements) {
      const match = matchById.get(entry.matchId);
      const slot = slotById.get(entry.slotId);
      if (
        !match ||
        !slot ||
        accepted.some(
          (other) =>
            other.matchId === entry.matchId || other.slotId === entry.slotId,
        ) ||
        !availability.get(match.teamAId)?.has(availabilityKey(slot)) ||
        !availability.get(match.teamBId)?.has(availabilityKey(slot)) ||
        (options.allowedSlotIdsByMatch &&
          !options.allowedSlotIdsByMatch.get(match.id)?.has(slot.id)) ||
        !hasSufficientRest(
          match,
          slot,
          accepted,
          matchById,
          slotById,
          options.minimumRestMinutes ?? 0,
          options.playerIdsByTeam,
        )
      )
        return false;
      accepted.push(entry);
    }
    return true;
  };
};

// Evaluate a manually edited proposal with exactly the same validation and
// quality functions as automatic generation, without running the optimizer.
export const evaluatePlanningAssignments = (
  options: Omit<GeneratePlanningOptions, "iterations" | "random"> & {
    assignments: PlanningAssignment[];
  },
): { proposal: PlanningProposal; validation: PlanningValidation } => {
  const { matches, slots, availability, allowedSlotIdsByMatch, assignments } =
    options;
  const validation = validatePlanning(options);
  if (!validation.valid) {
    throw new Error(
      validation.diagnostics[0]?.message ?? "Affectation invalide.",
    );
  }
  const availabilityMap = buildAvailabilityMap(availability);
  const scheduled = new Set(assignments.map((entry) => entry.matchId));
  const unscheduledMatchIds = matches
    .filter((match) => !scheduled.has(match.id))
    .map((match) => match.id);
  const counts = new Map(
    matches
      .filter((match) => !scheduled.has(match.id))
      .map((match) => [
        match.id,
        compatibleSlotsForMatch(match, slots, availabilityMap).filter(
          (slot) =>
            !allowedSlotIdsByMatch ||
            allowedSlotIdsByMatch.get(match.id)?.has(slot.id),
        ).length,
      ]),
  );
  return {
    validation,
    proposal: {
      assignments,
      unscheduledMatchIds,
      diagnostics:
        unscheduledMatchIds.length === 0
          ? buildDiagnostics(matches, [], counts)
          : unscheduledMatchIds.map((matchId) => ({
              severity: "warning",
              code:
                (counts.get(matchId) ?? 0) === 0
                  ? "no_common_availability"
                  : "capacity_conflict",
              matchId,
              message:
                (counts.get(matchId) ?? 0) === 0
                  ? "Aucun créneau de disponibilité commun pour cette rencontre."
                  : `${counts.get(matchId)} créneau(x) commun(s) déclaré(s). Rencontre non placée après modification manuelle.`,
            })),
      quality: qualityFor(
        matches,
        assignments,
        new Map(matches.map((match) => [match.id, match])),
        new Map(slots.map((slot) => [slot.id, slot])),
      ),
    },
  };
};

// Keep the capacity-first plan intact, then look for safe improvements of
// repeated late starts. A single-match team cannot have repeated late starts.
const improveLateHourEquity = (
  options: Omit<GeneratePlanningOptions, "iterations" | "random">,
  initial: PlanningAssignment[],
  compatibleSlots: Map<string, PlanningSlot[]>,
) => {
  const matchById = new Map(options.matches.map((match) => [match.id, match]));
  const slotById = new Map(options.slots.map((slot) => [slot.id, slot]));
  const totals = new Map<string, number>();
  for (const match of options.matches) {
    for (const id of matchTeams(match)) {
      totals.set(id, (totals.get(id) ?? 0) + 1);
    }
  }
  const isLate = (slot: PlanningSlot) => timeToMinutes(slot.startsAt) >= 1260;
  const inspect = (assignments: PlanningAssignment[]) => {
    const stats = new Map(
      [...totals].map(([id, total]) => [
        id,
        {
          total,
          scheduled: 0,
          late: 0,
          days: new Map<string, number>(),
          weeks: new Map<number, number>(),
        },
      ]),
    );
    for (const entry of assignments) {
      const match = matchById.get(entry.matchId)!;
      const slot = slotById.get(entry.slotId)!;
      for (const id of matchTeams(match)) {
        const value = stats.get(id)!;
        value.scheduled++;
        if (isLate(slot)) value.late++;
        value.days.set(slot.date, (value.days.get(slot.date) ?? 0) + 1);
        const week = planningWeekKey(slot.date);
        value.weeks.set(week, (value.weeks.get(week) ?? 0) + 1);
      }
    }
    return new Map(
      [...stats].map(([id, value]) => [
        id,
        {
          total: value.total,
          late: value.late,
          allLate:
            value.total >= 2 &&
            value.scheduled === value.total &&
            value.late === value.total,
          excess:
            value.total < 2
              ? 0
              : Math.max(0, value.late - Math.floor(value.total / 2)),
          dayPenalty: [...value.days.values()].reduce(
            (sum, count) => sum + (count * (count - 1)) / 2,
            0,
          ),
          maximumDaily: Math.max(0, ...value.days.values()),
          weeklyExcess: [...value.weeks.values()].reduce(
            (sum, count) => sum + Math.max(0, count - 1),
            0,
          ),
        },
      ]),
    );
  };
  const countAllLate = (assignments: PlanningAssignment[]) =>
    [...inspect(assignments).values()].filter((stats) => stats.allLate).length;
  const before = countAllLate(initial);
  let assignments = initial;
  let checks = 0;
  // Bound the extra work even for large multi-tournament simulations.
  for (let improvement = 0; improvement < 30 && checks < 1500; improvement++) {
    const before = inspect(assignments);
    const burdened = new Set(
      [...before]
        .filter(([, value]) => value.allLate || value.excess > 0)
        .map(([id]) => id),
    );
    if (burdened.size === 0) break;
    const occupied = new Map(assignments.map((entry) => [entry.slotId, entry]));
    const canEdit = createPlanningEditCheck({ ...options, assignments });
    let accepted: PlanningAssignment[] | undefined;
    search: for (const entry of assignments) {
      const match = matchById.get(entry.matchId)!;
      const slot = slotById.get(entry.slotId)!;
      if (!isLate(slot) || !matchTeams(match).some((id) => burdened.has(id)))
        continue;
      for (const early of compatibleSlots.get(match.id) ?? []) {
        if (isLate(early)) continue;
        if (checks >= 1500) break search;
        checks++;
        const other = occupied.get(early.id);
        const removed = new Set([entry.matchId]);
        const replacements = [{ matchId: entry.matchId, slotId: early.id }];
        if (other) {
          removed.add(other.matchId);
          replacements.push({ matchId: other.matchId, slotId: slot.id });
        }
        if (!canEdit(removed, replacements)) continue;
        const candidate = [
          ...assignments.filter((item) => !removed.has(item.matchId)),
          ...replacements,
        ];
        const after = inspect(candidate);
        let resolvesAllLate = false;
        let reducesExcess = false;
        let increasesExcess = false;
        let worse = false;
        for (const [id, next] of after) {
          const previous = before.get(id)!;
          if (
            (!previous.allLate && next.allLate) ||
            next.weeklyExcess > previous.weeklyExcess ||
            next.dayPenalty > previous.dayPenalty ||
            next.maximumDaily > previous.maximumDaily
          ) {
            worse = true;
            break;
          }
          if (previous.allLate && !next.allLate) resolvesAllLate = true;
          if (next.excess < previous.excess) reducesExcess = true;
          if (next.excess > previous.excess) {
            increasesExcess = true;
            // For an odd number of games, allow the upper half only
            // when this exchange removes an exclusively late schedule.
            if (next.late > Math.ceil(next.total / 2)) {
              worse = true;
              break;
            }
          }
        }
        if (
          !worse &&
          (resolvesAllLate || (reducesExcess && !increasesExcess))
        ) {
          accepted = candidate;
          break search;
        }
      }
    }
    if (!accepted) break;
    assignments = accepted;
  }
  return {
    assignments,
    comparison: { before, after: countAllLate(assignments) },
  };
};

export const generatePlanningProposal = ({
  matches,
  slots,
  availability,
  minimumRestMinutes = 0,
  allowedSlotIdsByMatch,
  playerIdsByTeam,
  repairUnscheduled = false,
  optimizeLateHours = true,
  optimizeWeeklyRhythm = true,
  iterations = 250,
  random = Math.random,
}: GeneratePlanningOptions): PlanningProposal => {
  const matchById = new Map(matches.map((match) => [match.id, match]));
  const slotById = new Map(slots.map((slot) => [slot.id, slot]));
  const availabilityMap = buildAvailabilityMap(availability);
  const compatibleSlots = new Map(
    matches.map((match) => [
      match.id,
      compatibleSlotsForMatch(match, slots, availabilityMap).filter(
        (slot) =>
          !allowedSlotIdsByMatch ||
          allowedSlotIdsByMatch.get(match.id)?.has(slot.id),
      ),
    ]),
  );
  const compatibleSlotCount = new Map(
    [...compatibleSlots.entries()].map(([matchId, values]) => [
      matchId,
      values.length,
    ]),
  );

  // A local bipartite matching proves impossibility only when a team
  // cannot allocate its fixtures to distinct compatible weeks, ignoring
  // other teams' competition for slots. Passing this check is not a proof
  // of global feasibility.
  const weeksByMatch = new Map(
    [...compatibleSlots].map(([id, candidates]) => [
      id,
      [...new Set(candidates.map((slot) => planningWeekKey(slot.date)))],
    ]),
  );
  const matchesByTeam = new Map<string, string[]>();
  for (const match of matches) {
    for (const team of matchTeams(match)) {
      const entries = matchesByTeam.get(team) ?? [];
      entries.push(match.id);
      matchesByTeam.set(team, entries);
    }
  }
  const unavoidableTeamIds = [...matchesByTeam]
    .filter(([, ids]) => {
      const occupied = new Map<number, string>();
      const place = (id: string, seen: Set<number>): boolean => {
        for (const week of weeksByMatch.get(id) ?? []) {
          if (seen.has(week)) continue;
          seen.add(week);
          const prior = occupied.get(week);
          if (!prior || place(prior, seen)) {
            occupied.set(week, id);
            return true;
          }
        }
        return false;
      };
      return ids.some((id) => !place(id, new Set()));
    })
    .map(([id]) => id);

  const weeklyAllowed = (
    match: PlanningMatch,
    slot: PlanningSlot,
    assignments: PlanningAssignment[],
    limit: number,
  ) => {
    if (!Number.isFinite(limit)) return true;
    const week = planningWeekKey(slot.date);
    const teams = matchTeams(match);
    const counts = [0, 0];
    for (const entry of assignments) {
      const priorSlot = slotById.get(entry.slotId)!;
      if (planningWeekKey(priorSlot.date) !== week) continue;
      const priorTeams = matchTeams(matchById.get(entry.matchId)!);
      for (let i = 0; i < teams.length; i++) {
        if (priorTeams.includes(teams[i]) && ++counts[i] >= limit) return false;
      }
    }
    return true;
  };

  const attempt = (
    weeklyLimit = Infinity,
    diversify = false,
  ): PlanningProposal => {
    const assignments: PlanningAssignment[] = [];
    const usedSlots = new Set<string>();
    const order = [...matches].sort((left, right) => {
      const difference =
        (compatibleSlotCount.get(left.id) ?? 0) -
        (compatibleSlotCount.get(right.id) ?? 0);
      if (Number.isFinite(weeklyLimit)) {
        const weekDifference =
          (weeksByMatch.get(left.id)?.length ?? 0) -
          (weeksByMatch.get(right.id)?.length ?? 0);
        if (weekDifference !== 0) return weekDifference;
      }
      return difference !== 0 ? difference : random() - 0.5;
    });

    for (const match of order) {
      const candidates = (compatibleSlots.get(match.id) ?? [])
        .filter((slot) => !usedSlots.has(slot.id))
        .filter((slot) => weeklyAllowed(match, slot, assignments, weeklyLimit))
        .filter((slot) =>
          hasSufficientRest(
            match,
            slot,
            assignments,
            matchById,
            slotById,
            minimumRestMinutes,
            playerIdsByTeam,
          ),
        )
        .map((slot) => ({
          slot,
          score:
            candidateLoadScore(match, slot, assignments, matchById, slotById) +
            random() * (diversify ? 800 : 1),
        }))
        .sort((left, right) => left.score - right.score);

      const selected = candidates[0]?.slot;
      if (!selected) continue;
      assignments.push({ matchId: match.id, slotId: selected.id });
      usedSlots.add(selected.id);
    }

    const scheduled = new Set(
      assignments.map((assignment) => assignment.matchId),
    );
    const unscheduledMatchIds = matches
      .filter((match) => !scheduled.has(match.id))
      .map((match) => match.id);
    const quality = qualityFor(matches, assignments, matchById, slotById);
    return {
      assignments,
      unscheduledMatchIds,
      diagnostics: buildDiagnostics(
        matches,
        unscheduledMatchIds,
        compatibleSlotCount,
      ),
      quality,
    };
  };

  // Keep the existing capacity-first pass as a safety net. Strict search
  // runs only when that pass could not already satisfy the weekly target.
  let best = attempt();
  for (let index = 1; index < Math.max(1, iterations); index += 1) {
    const candidate = attempt();
    if (proposalIsBetter(candidate, best)) best = candidate;
    if (
      best.unscheduledMatchIds.length === 0 &&
      (best.quality.weeklyExcess === 0 || index >= 7)
    )
      break;
  }
  if (repairUnscheduled && best.unscheduledMatchIds.length > 0) {
    // Bounded one-displacement repair, isolated to experimental callers.
    const assignments = [...best.assignments];
    const canPlace = (
      match: PlanningMatch,
      slot: PlanningSlot,
      others: PlanningAssignment[],
    ) =>
      hasSufficientRest(
        match,
        slot,
        others,
        matchById,
        slotById,
        minimumRestMinutes,
        playerIdsByTeam,
      );
    for (const matchId of best.unscheduledMatchIds) {
      const match = matchById.get(matchId)!;
      for (const slot of compatibleSlots.get(matchId) ?? []) {
        const blockers = assignments.filter(
          (entry) => !canPlace(match, slot, [entry]),
        );
        if (blockers.length > 1) continue;
        const candidate = { matchId, slotId: slot.id };
        if (blockers.length === 0) {
          assignments.push(candidate);
          break;
        }
        const blocker = blockers[0]!;
        const others = assignments.filter((entry) => entry !== blocker);
        const displaced = matchById.get(blocker.matchId)!;
        const replacement = (compatibleSlots.get(displaced.id) ?? []).find(
          (alternative) =>
            canPlace(displaced, alternative, [...others, candidate]),
        );
        if (!replacement) continue;
        assignments.splice(assignments.indexOf(blocker), 1, {
          matchId: displaced.id,
          slotId: replacement.id,
        });
        assignments.push(candidate);
        break;
      }
    }
    const scheduled = new Set(assignments.map((entry) => entry.matchId));
    const unscheduledMatchIds = matches
      .filter((match) => !scheduled.has(match.id))
      .map((match) => match.id);
    best = {
      assignments,
      unscheduledMatchIds,
      diagnostics: buildDiagnostics(
        matches,
        unscheduledMatchIds,
        compatibleSlotCount,
      ),
      quality: qualityFor(matches, assignments, matchById, slotById),
    };
  }
  if (
    optimizeWeeklyRhythm &&
    (best.quality.weeklyExcess !== 0 || best.unscheduledMatchIds.length > 0)
  ) {
    const proposalFrom = (
      assignments: PlanningAssignment[],
    ): PlanningProposal => {
      const scheduled = new Set(assignments.map((entry) => entry.matchId));
      const unscheduledMatchIds = matches
        .filter((match) => !scheduled.has(match.id))
        .map((match) => match.id);
      return {
        assignments,
        unscheduledMatchIds,
        diagnostics: buildDiagnostics(
          matches,
          unscheduledMatchIds,
          compatibleSlotCount,
        ),
        quality: qualityFor(matches, assignments, matchById, slotById),
      };
    };
    // Depth-limited displacement search: every returned candidate preserves
    // all existing fixtures plus the requested fixture. Failed branches
    // leave the previous plan unchanged.
    let budget = 6000;
    const repair = (proposal: PlanningProposal, limit: number) => {
      const insert = (
        id: string,
        assignments: PlanningAssignment[],
        depth: number,
        path: ReadonlySet<string>,
      ): PlanningAssignment[] | undefined => {
        const match = matchById.get(id)!;
        for (const slot of compatibleSlots.get(id) ?? []) {
          if (--budget < 0) return undefined;
          const blockers = assignments.filter(
            (entry) =>
              !hasSufficientRest(
                match,
                slot,
                [entry],
                matchById,
                slotById,
                minimumRestMinutes,
                playerIdsByTeam,
              ) ||
              (limit === 1 && !weeklyAllowed(match, slot, [entry], limit)),
          );
          if (blockers.length > 1 || (blockers.length && depth === 0)) continue;
          if (blockers.some((entry) => path.has(entry.matchId))) continue;
          const remaining = assignments.filter(
            (entry) => !blockers.includes(entry),
          );
          if (!weeklyAllowed(match, slot, remaining, limit)) continue;
          const candidate = [...remaining, { matchId: id, slotId: slot.id }];
          if (blockers.length === 0) return candidate;
          const next = insert(
            blockers[0].matchId,
            candidate,
            depth - 1,
            new Set([...path, id]),
          );
          if (next) return next;
        }
        return undefined;
      };
      let assignments = proposal.assignments;
      for (const id of proposal.unscheduledMatchIds) {
        if (budget <= 0) break;
        const next = insert(id, assignments, 2, new Set());
        if (next) assignments = next;
      }
      return proposalFrom(assignments);
    };
    let strict = attempt(1);
    let strictAttempts = 1;
    const maxStrict = Math.min(
      unavoidableTeamIds.length ? 2 : 12,
      Math.max(1, iterations),
    );
    while (strict.unscheduledMatchIds.length && strictAttempts < maxStrict) {
      const candidate = attempt(1, true);
      strictAttempts++;
      if (proposalIsBetter(candidate, strict)) strict = candidate;
    }
    if (repairUnscheduled && strict.unscheduledMatchIds.length)
      strict = repair(strict, 1);
    if (proposalIsBetter(strict, best)) best = strict;
    if (repairUnscheduled && strict.unscheduledMatchIds.length) {
      // Continue from the strictly spaced partial plan, first allowing
      // at most two matches per team/week, then unrestricted if needed.
      const relaxed = repair(strict, 2);
      if (proposalIsBetter(relaxed, best)) best = relaxed;
      if (relaxed.unscheduledMatchIds.length) {
        const fallback = repair(relaxed, Infinity);
        if (proposalIsBetter(fallback, best)) best = fallback;
      }
    }
    // Repair the complete fallback as well: move a match away from an
    // overloaded week or swap two occupied slots, accepting only a strict
    // decrease in weekly excess and preserving every scheduled fixture.
    let equityBudget = 3000;
    for (
      let pass = 0;
      pass < 40 && equityBudget > 0 && (best.quality.weeklyExcess ?? 0) > 0;
      pass++
    ) {
      const assignments = best.assignments;
      const occupied = new Map(
        assignments.map((entry) => [entry.slotId, entry]),
      );
      const weekLoads = new Map<string, number>();
      const key = (id: string, slot: PlanningSlot) =>
        JSON.stringify([id, planningWeekKey(slot.date)]);
      for (const entry of assignments) {
        const match = matchById.get(entry.matchId)!;
        const slot = slotById.get(entry.slotId)!;
        for (const id of matchTeams(match)) {
          const k = key(id, slot);
          weekLoads.set(k, (weekLoads.get(k) ?? 0) + 1);
        }
      }
      const canEdit = createPlanningEditCheck({
        matches,
        slots,
        availability,
        minimumRestMinutes,
        allowedSlotIdsByMatch,
        playerIdsByTeam,
        assignments,
      });
      let improved: PlanningProposal | undefined;
      search: for (const entry of assignments) {
        const match = matchById.get(entry.matchId)!;
        const current = slotById.get(entry.slotId)!;
        if (
          !matchTeams(match).some(
            (id) => (weekLoads.get(key(id, current)) ?? 0) > 1,
          )
        )
          continue;
        const candidates = (compatibleSlots.get(match.id) ?? [])
          .filter(
            (slot) =>
              planningWeekKey(slot.date) !== planningWeekKey(current.date),
          )
          .sort(
            (a, b) => Number(occupied.has(a.id)) - Number(occupied.has(b.id)),
          );
        for (const slot of candidates) {
          if (--equityBudget < 0) break search;
          const other = occupied.get(slot.id);
          const removed = new Set([entry.matchId]);
          const replacements = [{ matchId: entry.matchId, slotId: slot.id }];
          if (other) {
            removed.add(other.matchId);
            replacements.push({
              matchId: other.matchId,
              slotId: current.id,
            });
          }
          // Check weekly deltas locally before the more expensive validation.
          const deltas = new Map<string, number>();
          const adjust = (assignment: PlanningAssignment, delta: number) => {
            const m = matchById.get(assignment.matchId)!;
            const candidateSlot = slotById.get(assignment.slotId)!;
            for (const id of matchTeams(m)) {
              const k = key(id, candidateSlot);
              deltas.set(k, (deltas.get(k) ?? 0) + delta);
            }
          };
          adjust(entry, -1);
          if (other) adjust(other, -1);
          for (const replacement of replacements) adjust(replacement, 1);
          let delta = 0;
          for (const [k, change] of deltas) {
            const before = weekLoads.get(k) ?? 0;
            delta += Math.max(0, before + change - 1) - Math.max(0, before - 1);
          }
          if (delta >= 0 || !canEdit(removed, replacements)) continue;
          const candidate = proposalFrom([
            ...assignments.filter((item) => !removed.has(item.matchId)),
            ...replacements,
          ]);
          if (proposalIsBetter(candidate, best)) {
            improved = candidate;
            break search;
          }
        }
      }
      if (!improved) break;
      best = improved;
    }
    best = {
      ...best,
      weeklySearch: {
        strictScheduled:
          best.quality.weeklyExcess === 0
            ? Math.max(strict.assignments.length, best.assignments.length)
            : strict.assignments.length,
        totalMatches: matches.length,
        unavoidableTeamIds,
        strictAttempts,
      },
    };
  } else if (optimizeWeeklyRhythm) {
    best = {
      ...best,
      weeklySearch: {
        strictScheduled: best.assignments.length,
        totalMatches: matches.length,
        unavoidableTeamIds,
        strictAttempts: 0,
      },
    };
  }
  if (!optimizeLateHours) return best;
  const optimized = improveLateHourEquity(
    {
      matches,
      slots,
      availability,
      minimumRestMinutes,
      allowedSlotIdsByMatch,
      playerIdsByTeam,
    },
    best.assignments,
    compatibleSlots,
  );
  return {
    ...best,
    assignments: optimized.assignments,
    lateHourComparison: optimized.comparison,
    quality:
      optimized.assignments === best.assignments
        ? best.quality
        : qualityFor(matches, optimized.assignments, matchById, slotById),
  };
};

/** The lab and the actual administrator use this same capacity-first policy.
 * An existing valid plan is an incumbent, never discarded for a worse result.
 */
export const generateAdvancedPlanningProposal = (
  options: GeneratePlanningOptions & { incumbent?: PlanningAssignment[] },
): PlanningProposal => {
  const { incumbent, ...constraints } = options;
  const lateCount = (proposal: PlanningProposal) => {
    const matches = new Map(options.matches.map((match) => [match.id, match]));
    const slots = new Map(options.slots.map((slot) => [slot.id, slot]));
    const counts = new Map<
      string,
      { total: number; scheduled: number; late: number }
    >();
    for (const match of options.matches) {
      for (const id of matchTeams(match)) {
        const count = counts.get(id) ?? { total: 0, scheduled: 0, late: 0 };
        count.total++;
        counts.set(id, count);
      }
    }
    for (const assignment of proposal.assignments) {
      const match = matches.get(assignment.matchId)!;
      const slot = slots.get(assignment.slotId)!;
      for (const id of matchTeams(match)) {
        const count = counts.get(id)!;
        count.scheduled++;
        if (timeToMinutes(slot.startsAt) >= 1260) count.late++;
      }
    }
    return [...counts.values()].filter(
      (count) =>
        count.total >= 2 &&
        count.scheduled === count.total &&
        count.late === count.total,
    ).length;
  };
  const better = (candidate: PlanningProposal, previous: PlanningProposal) => {
    if (
      candidate.unscheduledMatchIds.length !==
      previous.unscheduledMatchIds.length
    )
      return (
        candidate.unscheduledMatchIds.length <
        previous.unscheduledMatchIds.length
      );
    const weekly =
      (candidate.quality.weeklyExcess ?? 0) -
      (previous.quality.weeklyExcess ?? 0);
    if (weekly !== 0) return weekly < 0;
    const late = lateCount(candidate) - lateCount(previous);
    if (late !== 0) return late < 0;
    return proposalIsBetter(candidate, previous);
  };
  let best =
    incumbent &&
    validatePlanning({ ...constraints, assignments: incumbent }).valid
      ? evaluatePlanningAssignments({ ...constraints, assignments: incumbent })
          .proposal
      : undefined;
  // A complete, rhythm-compliant plan with no team playing exclusively late
  // has already attained the main sporting objectives. Preserve its slots.
  if (
    best &&
    !best.unscheduledMatchIds.length &&
    !best.quality.weeklyExcess &&
    !lateCount(best)
  )
    return best;
  const candidate = generatePlanningProposal({
    ...constraints,
    repairUnscheduled: true,
    optimizeLateHours: true,
    optimizeWeeklyRhythm: true,
    iterations: options.iterations ?? 20,
  });
  if (!best || better(candidate, best)) best = candidate;
  return best;
};

export const planningMatchCountForPoolSize = (teamCount: number) =>
  teamCount < 2 ? 0 : (teamCount * (teamCount - 1)) / 2;

export const hasDuplicateMatchPairs = (matches: PlanningMatch[]) =>
  matches.some((match, index) =>
    matches.slice(index + 1).some((other) => sameMatchPair(match, other)),
  );
