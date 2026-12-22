import {
  buildFinalStagePlan,
  type FinalStageSeedSource,
} from "./finalStageEngine.js";
import {
  generateOptimizedPools,
  type GeneratePoolOptions,
  type PoolDraft,
} from "./poolEngine.js";
import {
  buildRoundRobinMatches,
  generateAdvancedPlanningProposal,
  planningWeekKey,
  evaluatePlanningAssignments,
  createPlanningEditCheck,
  validatePlanning,
  type PlanningAssignment,
  type PlanningMatch,
  type PlanningSlot,
  type TeamPlanningAvailability,
} from "./planningEngine.js";

export type PlanningLabTournament = {
  id: string;
  pools: GeneratePoolOptions;
  slots: PlanningSlot[];
  availability: TeamPlanningAvailability[];
  playerIdsByTeam: ReadonlyMap<string, readonly string[]>;
  minimumRestMinutes?: number;
};

// Test the edited composition without persisting it. All other tournaments
// retain their last saved composition. No pool generation is performed here.
export function selectLabTestPools(
  saved: readonly { tournamentId: string; pools: PoolDraft[] }[],
  draft: { tournamentId: string; pools: PoolDraft[]; dirty: boolean } | null,
) {
  return new Map(
    saved.map(({ tournamentId, pools }) => [
      tournamentId,
      structuredClone(
        draft?.dirty && draft.tournamentId === tournamentId
          ? draft.pools
          : pools,
      ),
    ]),
  );
}

export function simulatePlanningLab(
  tournaments: readonly PlanningLabTournament[],
  options: {
    rounds?: number;
    iterations?: number;
    random?: () => number;
    fixedPoolsByTournament?: ReadonlyMap<string, readonly PoolDraft[]>;
  } = {},
) {
  if (
    tournaments.length === 0 ||
    new Set(tournaments.map((tournament) => tournament.id)).size !==
      tournaments.length
  ) {
    throw new Error("Sélection de tournois invalide.");
  }
  const slots: PlanningSlot[] = [];
  const availability: TeamPlanningAvailability[] = [];
  const playerIdsByTeam = new Map<string, readonly string[]>();
  const slotsByTournament = new Map<string, Set<string>>();
  const teamIds = new Set<string>();
  for (const tournament of tournaments) {
    const allowed = new Set<string>();
    for (const slot of tournament.slots) {
      const id = JSON.stringify([tournament.id, slot.id]);
      if (allowed.has(id)) throw new Error("Créneau dupliqué.");
      allowed.add(id);
      slots.push({ ...slot, id });
    }
    slotsByTournament.set(tournament.id, allowed);
    const localTeams = tournament.pools.series.flatMap(
      (series) => series.teams,
    );
    for (const team of localTeams) {
      if (teamIds.has(team.id)) throw new Error("Équipe dupliquée.");
      teamIds.add(team.id);
      playerIdsByTeam.set(
        team.id,
        tournament.playerIdsByTeam.get(team.id) ?? [],
      );
      availability.push({
        teamId: team.id,
        slots: tournament.availability
          .filter((entry) => entry.teamId === team.id)
          .flatMap((entry) => entry.slots.map((slot) => ({ ...slot }))),
      });
    }
  }
  const minimumRestMinutes = Math.max(
    0,
    ...tournaments.map((tournament) => tournament.minimumRestMinutes ?? 0),
  );
  const attempt = () => {
    const poolsByTournament = new Map<string, PoolDraft[]>();
    const allowedSlotIdsByMatch = new Map<string, ReadonlySet<string>>();
    const matches: PlanningMatch[] = [];
    for (const tournament of tournaments) {
      const fixedPools = options.fixedPoolsByTournament?.get(tournament.id);
      if (options.fixedPoolsByTournament && !fixedPools) {
        throw new Error("Composition simulée manquante pour un tournoi.");
      }
      const pools = fixedPools
        ? fixedPools.map((pool) => ({
            ...pool,
            teams: pool.teams.map((team) => ({ ...team })),
          }))
        : generateOptimizedPools({
            ...tournament.pools,
            ...(options.random ? { random: options.random } : {}),
          });
      const seriesByTeam = new Map(
        tournament.pools.series.flatMap((series) =>
          series.teams.map((team) => [team.id, series.id] as const),
        ),
      );
      if (
        new Set(pools.map((pool) => pool.key)).size !== pools.length ||
        pools.some(
          (pool) =>
            pool.teams.length < 3 ||
            pool.teams.length > 6 ||
            pool.teams.some(
              (team) => seriesByTeam.get(team.teamId) !== pool.seriesId,
            ),
        )
      ) {
        throw new Error("Composition simulée incohérente.");
      }
      const expected = tournament.pools.series.flatMap((series) =>
        series.teams.map((team) => team.id),
      );
      const assigned = pools.flatMap((pool) =>
        pool.teams.map((team) => team.teamId),
      );
      if (
        assigned.length !== expected.length ||
        new Set(assigned).size !== expected.length ||
        expected.some((id) => !assigned.includes(id))
      ) {
        throw new Error(
          "Les poules simulées ne couvrent pas toutes les équipes.",
        );
      }
      poolsByTournament.set(tournament.id, pools);
      const generated = buildRoundRobinMatches(
        pools.map((pool) => ({
          id: JSON.stringify([tournament.id, pool.key]),
          seriesId: pool.seriesId,
          displayOrder: pool.displayOrder,
          teamIds: pool.teams.map((team) => team.teamId),
        })),
      );
      for (const match of generated) {
        allowedSlotIdsByMatch.set(
          match.id,
          slotsByTournament.get(tournament.id)!,
        );
        matches.push(match);
      }
    }
    const constraints = {
      matches,
      slots,
      availability,
      minimumRestMinutes,
      allowedSlotIdsByMatch,
      playerIdsByTeam,
    };
    const proposal = generateAdvancedPlanningProposal({
      ...constraints,
      iterations: options.iterations ?? 20,
      random: options.random,
    });
    const validation = validatePlanning({
      ...constraints,
      assignments: proposal.assignments,
    });
    if (!validation.valid) throw new Error("Simulation incohérente.");
    return {
      poolsByTournament,
      matches,
      slots,
      proposal,
      validation,
      constraints,
    };
  };
  let best = attempt();
  for (let round = 1; round < Math.max(1, options.rounds ?? 3); round += 1) {
    if (best.proposal.unscheduledMatchIds.length === 0) break;
    const candidate = attempt();
    if (
      candidate.proposal.unscheduledMatchIds.length <
        best.proposal.unscheduledMatchIds.length ||
      (candidate.proposal.unscheduledMatchIds.length ===
        best.proposal.unscheduledMatchIds.length &&
        ((candidate.proposal.quality.weeklyExcess ?? 0) <
          (best.proposal.quality.weeklyExcess ?? 0) ||
          ((candidate.proposal.quality.weeklyExcess ?? 0) ===
            (best.proposal.quality.weeklyExcess ?? 0) &&
            candidate.proposal.quality.score > best.proposal.quality.score)))
    ) {
      best = candidate;
    }
  }
  return best;
}

export function labCommonSlots(result: LabSimulation, matchId: string) {
  const match = result.matches.find((item) => item.id === matchId);
  if (!match) return [];
  const allowed = result.constraints.allowedSlotIdsByMatch.get(match.id);
  const key = (slot: { date: string; startsAt: string; endsAt: string }) =>
    JSON.stringify([slot.date, slot.startsAt, slot.endsAt]);
  const availability = (teamId: string) =>
    new Set(
      result.constraints.availability
        .find((team) => team.teamId === teamId)
        ?.slots.map(key) ?? [],
    );
  const a = availability(match.teamAId);
  const b = availability(match.teamBId);
  return result.slots
    .filter(
      (slot) => allowed?.has(slot.id) && a.has(key(slot)) && b.has(key(slot)),
    )
    .sort(
      (a, b) =>
        a.date.localeCompare(b.date) ||
        a.startsAt.localeCompare(b.startsAt) ||
        a.resourceName.localeCompare(b.resourceName),
    );
}

export function changeLabAssignment(
  result: ReturnType<typeof simulatePlanningLab>,
  matchId: string,
  slotId: string | null,
) {
  if (!result.matches.some((match) => match.id === matchId))
    throw new Error("Rencontre simulée inconnue.");
  if (
    slotId !== null &&
    !labCommonSlots(result, matchId).some((slot) => slot.id === slotId)
  )
    throw new Error("Créneau hors tournoi ou hors disponibilités communes.");
  const assignments = [
    ...result.proposal.assignments.filter((entry) => entry.matchId !== matchId),
    ...(slotId === null ? [] : [{ matchId, slotId }]),
  ];
  return {
    ...result,
    ...evaluatePlanningAssignments({ ...result.constraints, assignments }),
  };
}

type LabSimulation = Pick<
  ReturnType<typeof simulatePlanningLab>,
  "matches" | "slots" | "constraints" | "proposal" | "validation"
>;

export type LabMoveOption = {
  slotId: string;
  swapMatchId: string | null;
  returnSlotId: string | null;
  lateDelta: number;
  dayDelta: number;
  weeklyDelta: number;
  fairnessWarnings: string[];
};

const isLateSlot = (slot: PlanningSlot) => slot.startsAt.slice(0, 5) >= "21:00";
const physicalSlotKey = (slot: PlanningSlot) =>
  JSON.stringify([
    slot.resourceId,
    slot.date,
    slot.startsAt.slice(0, 5),
    slot.endsAt.slice(0, 5),
  ]);

// Quality of each team, not just the global average: a better overall plan
// must not disguise a worse distribution for one of the affected teams.
export function inspectLabHours(
  result: LabSimulation,
  assignments = result.proposal.assignments,
) {
  const matchById = new Map(result.matches.map((match) => [match.id, match]));
  const slotById = new Map(result.slots.map((slot) => [slot.id, slot]));
  const stats = new Map<
    string,
    {
      total: number;
      scheduled: number;
      late: number;
      days: Map<string, number>;
      weeks: Map<number, number>;
    }
  >();
  for (const match of result.matches) {
    for (const id of [match.teamAId, match.teamBId]) {
      const current = stats.get(id) ?? {
        total: 0,
        scheduled: 0,
        late: 0,
        days: new Map<string, number>(),
        weeks: new Map<number, number>(),
      };
      current.total++;
      stats.set(id, current);
    }
  }
  for (const entry of assignments) {
    const match = matchById.get(entry.matchId);
    const slot = slotById.get(entry.slotId);
    if (!match || !slot) continue;
    for (const id of [match.teamAId, match.teamBId]) {
      const current = stats.get(id)!;
      current.scheduled++;
      if (isLateSlot(slot)) current.late++;
      current.days.set(slot.date, (current.days.get(slot.date) ?? 0) + 1);
      const week = planningWeekKey(slot.date);
      current.weeks.set(week, (current.weeks.get(week) ?? 0) + 1);
    }
  }
  return new Map(
    [...stats].map(([id, value]) => [
      id,
      {
        total: value.total,
        scheduled: value.scheduled,
        late: value.late,
        allLate:
          value.total >= 2 &&
          value.scheduled === value.total &&
          value.late === value.total,
        lateExcess: Math.max(0, value.late - Math.floor(value.total / 2)),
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
}

function labMoveImpact(
  result: LabSimulation,
  assignments: PlanningAssignment[],
  before = inspectLabHours(result),
) {
  const after = inspectLabHours(result, assignments);
  const warnings: string[] = [];
  let lateDelta = 0;
  let dayDelta = 0;
  let weeklyDelta = 0;
  for (const [id, next] of after) {
    const previous = before.get(id)!;
    lateDelta += next.lateExcess - previous.lateExcess;
    dayDelta += next.dayPenalty - previous.dayPenalty;
    weeklyDelta += next.weeklyExcess - previous.weeklyExcess;
    if (
      (!previous.allLate && next.allLate) ||
      next.lateExcess > previous.lateExcess ||
      next.weeklyExcess > previous.weeklyExcess ||
      next.dayPenalty > previous.dayPenalty ||
      next.maximumDaily > Math.max(1, previous.maximumDaily)
    )
      warnings.push(id);
  }
  return { lateDelta, dayDelta, weeklyDelta, fairnessWarnings: warnings };
}

// A move can place an unplaced fixture or change one existing fixture.
// A swap changes exactly two existing fixtures and must preserve every other
// assignment. Do not silently displace a third fixture or move across courts
// not configured for that tournament.
export function listLabMoveOptions(
  result: LabSimulation,
  matchId: string,
  filters: { earlyOnly?: boolean } = {},
) {
  const current = result.proposal.assignments.find(
    (entry) => entry.matchId === matchId,
  );
  const slotById = new Map(result.slots.map((slot) => [slot.id, slot]));
  const source = current && slotById.get(current.slotId);
  const assignments = result.proposal.assignments;
  const check = createPlanningEditCheck({ ...result.constraints, assignments });
  const before = inspectLabHours(result);
  const options: LabMoveOption[] = [];
  let conflictCount = 0;
  let fairnessCount = 0;
  const common = labCommonSlots(result, matchId).filter(
    (slot) =>
      slot.id !== current?.slotId && (!filters.earlyOnly || !isLateSlot(slot)),
  );
  const currentRemoved = new Set([matchId]);
  const tryOption = (
    slot: PlanningSlot,
    other?: PlanningAssignment,
    back?: PlanningSlot,
  ) => {
    const removed = new Set([matchId, ...(other ? [other.matchId] : [])]);
    const replacements = [
      { matchId, slotId: slot.id },
      ...(other && back ? [{ matchId: other.matchId, slotId: back.id }] : []),
    ];
    if (!check(removed, replacements)) return false;
    const next = [
      ...assignments.filter((entry) => !removed.has(entry.matchId)),
      ...replacements,
    ];
    const impact = labMoveImpact(result, next, before);
    // Filling an unplaced fixture has priority; flag its sporting tradeoffs.
    if (current && impact.fairnessWarnings.length) {
      fairnessCount++;
      return true;
    }
    options.push({
      slotId: slot.id,
      swapMatchId: other?.matchId ?? null,
      returnSlotId: back?.id ?? null,
      ...impact,
    });
    return true;
  };
  for (const slot of common) {
    if (check(currentRemoved, [{ matchId, slotId: slot.id }])) {
      tryOption(slot);
      continue;
    }
    // Only an exact occupied physical interval is offered for a two-way swap.
    // The counterpart must have its own permitted representation of the old slot.
    const occupants = assignments.filter((entry) => {
      const occupied = slotById.get(entry.slotId);
      return (
        entry.matchId !== matchId &&
        occupied &&
        physicalSlotKey(occupied) === physicalSlotKey(slot)
      );
    });
    const other = occupants.length === 1 ? occupants[0] : undefined;
    const back =
      source &&
      other &&
      labCommonSlots(result, other.matchId).find(
        (candidate) => physicalSlotKey(candidate) === physicalSlotKey(source),
      );
    if (other && back && tryOption(slot, other, back)) continue;
    if (!source && other) {
      const relocation = labCommonSlots(result, other.matchId).find(
        (candidate) =>
          physicalSlotKey(candidate) !== physicalSlotKey(slot) &&
          tryOption(slot, other, candidate),
      );
      if (relocation) continue;
    }
    conflictCount++;
  }
  options.sort(
    (a, b) =>
      a.weeklyDelta - b.weeklyDelta ||
      a.lateDelta - b.lateDelta ||
      a.dayDelta - b.dayDelta ||
      Number(!!a.swapMatchId) - Number(!!b.swapMatchId) ||
      slotById
        .get(a.slotId)!
        .date.localeCompare(slotById.get(b.slotId)!.date) ||
      slotById
        .get(a.slotId)!
        .startsAt.localeCompare(slotById.get(b.slotId)!.startsAt),
  );
  return { options, commonCount: common.length, conflictCount, fairnessCount };
}

// Inspect the exact simulated pool composition, not all potential opponents.
// No changes are made to the snapshot. Each option uses the same checks as
// the existing manual editor, including individual weekly fairness.
export function inspectLabEarlyOptions(result: LabSimulation, teamId: string) {
  if (!inspectLabHours(result).get(teamId)?.allLate) return [];
  return result.matches
    .filter((match) => match.teamAId === teamId || match.teamBId === teamId)
    .map((match) => {
      const choices = listLabMoveOptions(result, match.id, { earlyOnly: true });
      const directCount = choices.options.filter(
        (option) => !option.swapMatchId,
      ).length;
      return {
        matchId: match.id,
        opponentId: match.teamAId === teamId ? match.teamBId : match.teamAId,
        commonCount: choices.commonCount,
        conflictCount: choices.conflictCount,
        fairnessCount: choices.fairnessCount,
        directCount,
        swapCount: choices.options.length - directCount,
        bestOption: choices.options[0] ?? null,
      };
    });
}

export function applyLabMoveOption<T extends LabSimulation>(
  result: T,
  matchId: string,
  option: LabMoveOption,
) {
  // Recheck the requested option on the current snapshot before committing.
  const allowed = listLabMoveOptions(result, matchId).options.find(
    (candidate) =>
      candidate.slotId === option.slotId &&
      candidate.swapMatchId === option.swapMatchId &&
      candidate.returnSlotId === option.returnSlotId,
  );
  if (!allowed)
    throw new Error(
      "Cette solution n’est plus compatible avec le planning actuel.",
    );
  const removed = new Set([
    matchId,
    ...(allowed.swapMatchId ? [allowed.swapMatchId] : []),
  ]);
  const assignments = [
    ...result.proposal.assignments.filter(
      (entry) => !removed.has(entry.matchId),
    ),
    { matchId, slotId: allowed.slotId },
  ];
  if (allowed.swapMatchId && allowed.returnSlotId)
    assignments.push({
      matchId: allowed.swapMatchId,
      slotId: allowed.returnSlotId,
    });
  return {
    ...result,
    ...evaluatePlanningAssignments({ ...result.constraints, assignments }),
  };
}

export type LabPublicationWorkspace = {
  tournamentId: string;
  name: string;
  status: string;
  pools: PoolDraft[];
};

function inspectLabPlanning(
  result: ReturnType<typeof simulatePlanningLab> | null,
  poolsByTournament: ReadonlyMap<string, readonly PoolDraft[]>,
) {
  const matchIds = new Set(result?.matches.map((match) => match.id) ?? []);
  const scheduled = new Set(
    result?.proposal.assignments.map((entry) => entry.matchId) ?? [],
  );
  const complete = Boolean(
    result &&
    matchIds.size > 0 &&
    matchIds.size === result.matches.length &&
    result.proposal.unscheduledMatchIds.length === 0 &&
    result.proposal.assignments.length === matchIds.size &&
    scheduled.size === matchIds.size &&
    [...matchIds].every((id) => scheduled.has(id)),
  );
  const coherent = result?.validation.valid === true;
  const compositionMatches = Boolean(
    result &&
    poolsByTournament.size === result.poolsByTournament.size &&
    [...poolsByTournament].every(
      ([id, pools]) =>
        JSON.stringify(pools) ===
        JSON.stringify(result.poolsByTournament.get(id)),
    ),
  );
  return {
    complete,
    coherent,
    compositionMatches,
    scheduledCount: [...matchIds].filter((id) => scheduled.has(id)).length,
    totalCount: matchIds.size,
  };
}

export function inspectLabPublication(
  result: ReturnType<typeof simulatePlanningLab> | null,
  workspaces: readonly LabPublicationWorkspace[],
  draft: { tournamentId: string; dirty: boolean; pending?: boolean } | null,
) {
  const pools = workspaces.map((workspace) => ({
    ...workspace,
    validated:
      workspace.status === "pools_validated" && workspace.pools.length > 0,
    dirty: draft?.tournamentId === workspace.tournamentId && draft.dirty,
  }));
  const planning = inspectLabPlanning(
    result,
    new Map(
      workspaces.map((workspace) => [workspace.tournamentId, workspace.pools]),
    ),
  );
  const ready =
    pools.length > 0 &&
    pools.every((pool) => pool.validated && !pool.dirty) &&
    !draft?.pending &&
    planning.complete &&
    planning.coherent &&
    planning.compositionMatches;
  return { pools, ...planning, ready };
}

export function assertLabPublicationReady(
  result: ReturnType<typeof simulatePlanningLab>,
  validatedPools: ReadonlyMap<string, readonly PoolDraft[]>,
) {
  const check = inspectLabPlanning(result, validatedPools);
  if (!check.complete || !check.coherent) {
    throw new Error("Le planning simulé doit être complet et cohérent.");
  }
  if (!check.compositionMatches) {
    throw new Error("Les poules validées ont changé. Recalculez le planning.");
  }
}

export type LabScoreRules = {
  matchFormat: "single_game" | "best_of_three_sets";
  singleGamePoints: number;
  mainSetPoints: number;
  decidingSetPoints: number;
  baseWinPoints: number;
  baseLossPoints: number;
  offensiveBonusPoints: number;
  defensiveBonusPoints: number;
  offensiveBonusMargin: number;
  defensiveBonusMargin: number;
};

export type LabScore = { sets: { teamA: number; teamB: number }[] };

export function calculateLabScore(rules: LabScoreRules, score: LabScore) {
  const count = score.sets.length;
  const single = rules.matchFormat === "single_game";
  if ((single && count !== 1) || (!single && (count < 2 || count > 3))) {
    throw new Error("Nombre de manches incompatible avec le règlement.");
  }
  let teamASets = 0;
  let teamBSets = 0;
  let teamAPoints = 0;
  let teamBPoints = 0;
  for (const [index, set] of score.sets.entries()) {
    const target = single
      ? rules.singleGamePoints
      : index < 2
        ? rules.mainSetPoints
        : rules.decidingSetPoints;
    if (
      !Number.isInteger(target) ||
      target <= 0 ||
      !Number.isInteger(set.teamA) ||
      !Number.isInteger(set.teamB) ||
      Math.min(set.teamA, set.teamB) < 0 ||
      Math.max(set.teamA, set.teamB) !== target ||
      set.teamA === set.teamB
    ) {
      throw new Error(
        "Le vainqueur de chaque manche doit atteindre exactement la cible.",
      );
    }
    if (set.teamA > set.teamB) teamASets++;
    else teamBSets++;
    teamAPoints += set.teamA;
    teamBPoints += set.teamB;
  }
  if (
    !single &&
    (Math.max(teamASets, teamBSets) !== 2 ||
      (count === 3 &&
        score.sets[0].teamA > score.sets[0].teamB ===
          score.sets[1].teamA > score.sets[1].teamB))
  ) {
    throw new Error(
      "La troisième manche n’est autorisée qu’après une manche gagnée de chaque côté.",
    );
  }
  const winner = teamASets > teamBSets ? "a" : "b";
  const margin = Math.abs(teamAPoints - teamBPoints);
  const winPoints =
    rules.baseWinPoints +
    ((single ? margin >= rules.offensiveBonusMargin : count === 2)
      ? rules.offensiveBonusPoints
      : 0);
  const lossPoints =
    rules.baseLossPoints +
    ((single ? margin <= rules.defensiveBonusMargin : count === 3)
      ? rules.defensiveBonusPoints
      : 0);
  return {
    score: structuredClone(score),
    winner,
    teamASets,
    teamBSets,
    teamAPoints,
    teamBPoints,
    teamARankingPoints: winner === "a" ? winPoints : lossPoints,
    teamBRankingPoints: winner === "b" ? winPoints : lossPoints,
  };
}

export function generateLabScore(
  rules: LabScoreRules,
  random = Math.random,
): LabScore {
  const setFor = (target: number, aWins: boolean) => {
    if (!Number.isInteger(target) || target <= 0)
      throw new Error("Cible de points invalide.");
    const losing = Math.min(
      target - 1,
      Math.max(0, Math.floor(random() * target)),
    );
    return aWins
      ? { teamA: target, teamB: losing }
      : { teamA: losing, teamB: target };
  };
  const aWins = random() < 0.5;
  if (rules.matchFormat === "single_game") {
    return { sets: [setFor(rules.singleGamePoints, aWins)] };
  }
  const first = random() < 0.5;
  const deciding = random() < 0.5;
  return {
    sets: [
      setFor(rules.mainSetPoints, first),
      setFor(rules.mainSetPoints, deciding ? !first : first),
      ...(deciding ? [setFor(rules.decidingSetPoints, aWins)] : []),
    ],
  };
}

type LabRankingRules = {
  rankingMode: "total_points" | "points_per_match";
  goalAverageMode: "point_difference" | "point_difference_per_match";
};

export function rankLabPools(
  pools: readonly PoolDraft[],
  matches: readonly PlanningMatch[],
  scores: Readonly<Record<string, ReturnType<typeof calculateLabScore>>>,
  tournamentId: string,
  labels: ReadonlyMap<string, string>,
  rules: LabRankingRules,
) {
  const ratio = (value: number, count: number) => (count ? value / count : 0);
  const compare = (a: readonly number[], b: readonly number[]) => {
    for (let index = 0; index < a.length; index++) {
      if (a[index] !== b[index]) return b[index] - a[index];
    }
    return 0;
  };
  const rankedPools = pools.map((pool) => {
    const id = JSON.stringify([tournamentId, pool.key]);
    const poolMatches = matches.filter((match) => match.poolId === id);
    const played = poolMatches.filter((match) => scores[match.id]);
    const teams = pool.teams.map(({ teamId }, displayOrder) => {
      let wins = 0,
        losses = 0,
        rankingPoints = 0,
        pointsFor = 0,
        pointsAgainst = 0;
      for (const match of played) {
        if (match.teamAId !== teamId && match.teamBId !== teamId) continue;
        const score = scores[match.id];
        const a = match.teamAId === teamId;
        if (score.winner === (a ? "a" : "b")) wins++;
        else losses++;
        rankingPoints += a
          ? score.teamARankingPoints
          : score.teamBRankingPoints;
        pointsFor += a ? score.teamAPoints : score.teamBPoints;
        pointsAgainst += a ? score.teamBPoints : score.teamAPoints;
      }
      const matchesPlayed = wins + losses;
      return {
        teamId,
        teamLabel: labels.get(teamId) ?? "Équipe",
        displayOrder,
        matchesPlayed,
        wins,
        losses,
        rankingPoints,
        pointsFor,
        pointsAgainst,
        pointDifference: pointsFor - pointsAgainst,
        rankingValue: rankingPoints,
        goalAverageValue: pointsFor - pointsAgainst,
        headToHeadWins: 0,
        pointsForPerMatch: ratio(pointsFor, matchesPlayed),
        winPercentage: ratio(wins * 100, matchesPlayed),
        position: 0,
        isTied: false,
        totalMatches: poolMatches.filter(
          (match) => match.teamAId === teamId || match.teamBId === teamId,
        ).length,
        poolNumber: pool.displayOrder + 1,
      };
    });
    for (const team of teams) {
      team.headToHeadWins = played.filter((match) => {
        if (match.teamAId !== team.teamId && match.teamBId !== team.teamId)
          return false;
        const a = match.teamAId === team.teamId;
        const opponent = teams.find(
          (item) => item.teamId === (a ? match.teamBId : match.teamAId),
        );
        return (
          opponent?.rankingPoints === team.rankingPoints &&
          opponent.pointDifference === team.pointDifference &&
          scores[match.id].winner === (a ? "a" : "b")
        );
      }).length;
    }
    const criteria = (team: (typeof teams)[number]) => [
      team.rankingPoints,
      team.pointDifference,
      team.headToHeadWins,
      team.pointsForPerMatch,
      team.winPercentage,
    ];
    teams.sort(
      (a, b) =>
        compare(criteria(a), criteria(b)) ||
        a.displayOrder - b.displayOrder ||
        a.teamId.localeCompare(b.teamId),
    );
    let position = 0;
    for (const [index, team] of teams.entries()) {
      if (
        index === 0 ||
        compare(criteria(teams[index - 1]), criteria(team)) !== 0
      )
        position++;
      team.position = position;
      team.isTied =
        teams.filter((other) => compare(criteria(team), criteria(other)) === 0)
          .length > 1;
    }
    return {
      id,
      seriesId: pool.seriesId,
      number: pool.displayOrder + 1,
      totalMatches: poolMatches.length,
      validatedMatches: played.length,
      teams,
    };
  });
  const seriesIds = [...new Set(rankedPools.map((pool) => pool.seriesId))];
  const generalSeries = seriesIds.map((id) => {
    const seriesPools = rankedPools.filter((pool) => pool.seriesId === id);
    const teams = seriesPools.flatMap((pool) =>
      pool.teams.map((team) => ({
        ...team,
        poolRank: team.position,
        rankingValue:
          rules.rankingMode === "points_per_match"
            ? ratio(team.rankingPoints, team.matchesPlayed)
            : team.rankingPoints,
        goalAverageValue:
          rules.goalAverageMode === "point_difference_per_match"
            ? ratio(team.pointDifference, team.matchesPlayed)
            : team.pointDifference,
        qualificationStatus: "not_configured" as const,
      })),
    );
    const criteria = (team: (typeof teams)[number]) => [
      -team.poolRank,
      team.rankingValue,
      team.goalAverageValue,
      team.pointsForPerMatch,
      team.winPercentage,
    ];
    teams.sort(
      (a, b) =>
        compare(criteria(a), criteria(b)) ||
        a.teamLabel.localeCompare(b.teamLabel, "fr") ||
        a.teamId.localeCompare(b.teamId),
    );
    for (const [index, team] of teams.entries()) {
      team.position = index + 1;
      team.isTied =
        teams.filter((other) => compare(criteria(team), criteria(other)) === 0)
          .length > 1;
    }
    return {
      id,
      name: "",
      qualifierCount: 0,
      totalTeams: teams.length,
      cutoffTie: false,
      totalMatches: seriesPools.reduce(
        (sum, pool) => sum + pool.totalMatches,
        0,
      ),
      validatedMatches: seriesPools.reduce(
        (sum, pool) => sum + pool.validatedMatches,
        0,
      ),
      teams,
    };
  });
  return { rankedPools, generalSeries };
}

export function qualifyLabSeries(
  ranking: ReturnType<typeof rankLabPools>,
  seriesId: string,
  count: number,
  crossPools: boolean,
) {
  const series = ranking.generalSeries.find((item) => item.id === seriesId);
  if (
    !series ||
    !series.totalMatches ||
    series.validatedMatches !== series.totalMatches
  ) {
    throw new Error(
      "Tous les scores de poules de cette série doivent être saisis.",
    );
  }
  if (!Number.isInteger(count) || count < 2 || count > series.teams.length) {
    throw new Error("Nombre de qualifiés invalide.");
  }
  const boundary = series.teams[count - 1];
  const next = series.teams[count];
  if (
    next &&
    boundary.poolRank === next.poolRank &&
    boundary.rankingValue === next.rankingValue &&
    boundary.goalAverageValue === next.goalAverageValue &&
    boundary.pointsForPerMatch === next.pointsForPerMatch &&
    boundary.winPercentage === next.winPercentage
  ) {
    throw new Error(
      "Égalité absolue à la limite de qualification : départage requis.",
    );
  }
  if (!crossPools)
    return series.teams.slice(0, count).map((team, index) => ({
      seed: index + 1,
      teamId: team.teamId,
      teamLabel: team.teamLabel,
    }));
  const pools = ranking.rankedPools
    .filter((pool) => pool.seriesId === seriesId)
    .sort((a, b) => a.number - b.number);
  if (
    ![6, 8].includes(count) ||
    pools.length !== 2 ||
    pools.some(
      (pool, index) =>
        pool.number !== index + 1 ||
        pool.teams.length !== count / 2 ||
        pool.teams.some((team) => team.isTied),
    )
  ) {
    throw new Error(
      "Le croisement exige deux poules égales, entièrement départagées, de trois ou quatre équipes.",
    );
  }
  return pools
    .flatMap((pool, index) =>
      pool.teams.map((team) => ({
        seed:
          count === 8
            ? 2 * team.position - (index === 0 ? 1 : 0)
            : (index === 0 ? [1, 4, 6] : [2, 3, 5])[team.position - 1],
        teamId: team.teamId,
        teamLabel: team.teamLabel,
      })),
    )
    .sort((a, b) => a.seed - b.seed);
}

export type LabFinalSeed = { seed: number; teamId: string; teamLabel: string };
export type LabFinalScore = {
  teamAId: string;
  teamBId: string;
  calculated: ReturnType<typeof calculateLabScore>;
};

export function projectLabFinals(
  seeds: readonly LabFinalSeed[],
  crossPools: boolean,
  scores: Readonly<Record<string, LabFinalScore>>,
) {
  const plan = buildFinalStagePlan(seeds.length, crossPools);
  if (
    new Set(seeds.map((seed) => seed.seed)).size !== seeds.length ||
    new Set(seeds.map((seed) => seed.teamId)).size !== seeds.length ||
    seeds.some(
      (seed) =>
        !Number.isInteger(seed.seed) ||
        seed.seed < 1 ||
        seed.seed > seeds.length,
    )
  ) {
    throw new Error("Têtes de série incohérentes.");
  }
  type Match = {
    id: string;
    round: string;
    dependencies: string[];
    teamA: LabFinalSeed | null;
    teamB: LabFinalSeed | null;
    score: LabFinalScore | null;
    winner: LabFinalSeed | null;
  };
  const matches: Match[] = [];
  const seed = (number: number) =>
    seeds.find((item) => item.seed === number) ?? null;
  const winnerOf = (id: string) =>
    matches.find((match) => match.id === id)?.winner ?? null;
  const add = (
    id: string,
    round: string,
    teamA: LabFinalSeed | null,
    teamB: LabFinalSeed | null,
    dependencies: string[] = [],
  ) => {
    const saved = scores[id];
    const score =
      teamA &&
      teamB &&
      saved?.teamAId === teamA.teamId &&
      saved.teamBId === teamB.teamId
        ? saved
        : null;
    const winner = score
      ? score.calculated.winner === "a"
        ? teamA
        : teamB
      : null;
    matches.push({ id, round, dependencies, teamA, teamB, score, winner });
    return id;
  };
  for (const match of plan.preliminaryMatches) {
    add(
      "0:" + match.matchIndex,
      "Barrage",
      seed(match.seedA),
      seed(match.seedB),
    );
  }
  const resolve = (source: FinalStageSeedSource) =>
    source.kind === "seed"
      ? seed(source.seed)
      : winnerOf("0:" + source.preliminaryMatchIndex);
  const title = (size: number) =>
    size === 2
      ? "Finale"
      : size === 4
        ? "Demi-finale"
        : size === 8
          ? "Quart de finale"
          : "1/" + size / 2 + " de finale";
  let previous = plan.firstRoundMatches.map((match) =>
    add(
      "1:" + match.matchIndex,
      title(plan.mainBracketSize),
      resolve(match.sideA),
      resolve(match.sideB),
      [match.sideA, match.sideB].flatMap((side) =>
        side.kind === "preliminary_winner"
          ? ["0:" + side.preliminaryMatchIndex]
          : [],
      ),
    ),
  );
  let size = plan.mainBracketSize / 2;
  let round = 2;
  while (size >= 2) {
    const next: string[] = [];
    for (let index = 0; index < previous.length; index += 2) {
      next.push(
        add(
          round + ":" + (index / 2 + 1),
          title(size),
          winnerOf(previous[index]),
          winnerOf(previous[index + 1]),
          [previous[index], previous[index + 1]],
        ),
      );
    }
    previous = next;
    size /= 2;
    round++;
  }
  return { matches, champion: winnerOf(previous[0]) };
}

export type LabFinalAvailability = {
  tournamentId: string;
  slots: PlanningSlot[];
  availability: TeamPlanningAvailability[];
  playerIdsByTeam: ReadonlyMap<string, readonly string[]>;
  minimumRestMinutes?: number;
};

export type LabFinalBracket = {
  tournamentId: string;
  seriesId: string;
  seeds: readonly LabFinalSeed[];
  crossPools: boolean;
  scores: Readonly<Record<string, LabFinalScore>>;
};

export function scheduleLabFinals(
  sources: readonly LabFinalAvailability[],
  brackets: readonly LabFinalBracket[],
  existing: readonly PlanningAssignment[] = [],
  poolSchedule?: Pick<
    ReturnType<typeof simulatePlanningLab>,
    "matches" | "slots" | "proposal"
  >,
) {
  const matchKey = (seriesId: string, matchId: string) =>
    JSON.stringify([seriesId, matchId]);
  const slots = sources.flatMap((source) =>
    source.slots.map((slot) => ({
      ...slot,
      id: JSON.stringify([source.tournamentId, slot.id]),
    })),
  );
  const slotById = new Map(slots.map((slot) => [slot.id, slot]));
  const availability = sources.flatMap((source) => source.availability);
  const playerIdsByTeam = new Map(
    sources.flatMap((source) => [...source.playerIdsByTeam]),
  );
  const minimumRestMinutes = Math.max(
    0,
    ...sources.map((source) => source.minimumRestMinutes ?? 0),
  );
  const allowedSlotIdsByMatch = new Map<string, ReadonlySet<string>>();
  const dependencies = new Map<string, string[]>();
  const matches: PlanningMatch[] = [];
  for (const bracket of brackets) {
    const source = sources.find(
      (item) => item.tournamentId === bracket.tournamentId,
    );
    if (!source)
      throw new Error("Disponibilités de phase finale indisponibles.");
    const allowed = new Set(
      source.slots.map((slot) =>
        JSON.stringify([source.tournamentId, slot.id]),
      ),
    );
    for (const match of projectLabFinals(
      bracket.seeds,
      bracket.crossPools,
      bracket.scores,
    ).matches) {
      if (!match.teamA || !match.teamB) continue;
      const id = matchKey(bracket.seriesId, match.id);
      matches.push({
        id,
        seriesId: bracket.seriesId,
        poolId: bracket.seriesId,
        teamAId: match.teamA.teamId,
        teamBId: match.teamB.teamId,
        displayOrder: Number(match.id.split(":")[0]),
      });
      allowedSlotIdsByMatch.set(id, allowed);
      dependencies.set(
        id,
        match.dependencies.map((dependency) =>
          matchKey(bracket.seriesId, dependency),
        ),
      );
    }
  }
  if (new Set(matches.map((match) => match.id)).size !== matches.length)
    throw new Error("Tableaux simulés dupliqués.");
  const constraints = {
    matches,
    slots,
    availability,
    playerIdsByTeam,
    minimumRestMinutes,
    allowedSlotIdsByMatch,
  };
  const time = (date: string, clock: string) =>
    Date.parse(date + "T" + clock.slice(0, 5) + ":00Z") / 60000;
  const start = (slot: PlanningSlot) => time(slot.date, slot.startsAt);
  const end = (slot: PlanningSlot) => time(slot.date, slot.endsAt);
  const assignments = existing.map((entry) => ({ ...entry }));
  if (!validatePlanning({ ...constraints, assignments }).valid)
    throw new Error("Créneaux existants devenus incohérents.");
  const assignmentByMatch = new Map(
    assignments.map((entry) => [entry.matchId, entry]),
  );
  const afterDependencies = (matchId: string, slot: PlanningSlot) =>
    (dependencies.get(matchId) ?? []).every((dependency) => {
      const prior = slotById.get(
        assignmentByMatch.get(dependency)?.slotId ?? "",
      );
      return prior && start(slot) >= end(prior) + minimumRestMinutes;
    });
  for (const entry of assignments) {
    if (!afterDependencies(entry.matchId, slotById.get(entry.slotId)!))
      throw new Error("Ordre des tours existants incohérent.");
  }
  const availableByTeam = new Map(
    availability.map((team) => [
      team.teamId,
      new Set(
        team.slots.map((slot) =>
          JSON.stringify([slot.date, slot.startsAt, slot.endsAt]),
        ),
      ),
    ]),
  );
  const candidates = new Map(
    matches.map((match) => [
      match.id,
      slots
        .filter((slot) => {
          const key = JSON.stringify([slot.date, slot.startsAt, slot.endsAt]);
          return (
            allowedSlotIdsByMatch.get(match.id)?.has(slot.id) &&
            availableByTeam.get(match.teamAId)?.has(key) &&
            availableByTeam.get(match.teamBId)?.has(key)
          );
        })
        .sort((a, b) => start(a) - start(b)),
    ]),
  );
  const ordered = [...matches].sort(
    (a, b) =>
      a.displayOrder - b.displayOrder ||
      (candidates.get(a.id)?.length ?? 0) - (candidates.get(b.id)?.length ?? 0),
  );
  const matchById = new Map(matches.map((match) => [match.id, match]));
  const pairIsValid = (
    match: PlanningMatch,
    slot: PlanningSlot,
    otherMatch: PlanningMatch,
    otherSlot: PlanningSlot,
  ) => {
    const left = [match.teamAId, match.teamBId];
    const right = [otherMatch.teamAId, otherMatch.teamBId];
    const rightPlayers = new Set(
      right.flatMap((team) => [...(playerIdsByTeam.get(team) ?? [])]),
    );
    if (
      slot.date === otherSlot.date &&
      left.some((team) => right.includes(team))
    )
      return false;
    const shared = left.some(
      (team) =>
        right.includes(team) ||
        (playerIdsByTeam.get(team) ?? []).some((player) =>
          rightPlayers.has(player),
        ),
    );
    const gap = Math.max(
      start(slot) - end(otherSlot),
      start(otherSlot) - end(slot),
    );
    return (
      !(slot.resourceId === otherSlot.resourceId && gap < 0) &&
      !(shared && gap < minimumRestMinutes)
    );
  };
  const poolMatchById = new Map(
    poolSchedule?.matches.map((match) => [match.id, match]) ?? [],
  );
  const poolSlotById = new Map(
    poolSchedule?.slots.map((slot) => [slot.id, slot]) ?? [],
  );
  const againstPoolSchedule = (match: PlanningMatch, slot: PlanningSlot) =>
    (poolSchedule?.proposal.assignments ?? []).every((entry) => {
      const otherMatch = poolMatchById.get(entry.matchId);
      const otherSlot = poolSlotById.get(entry.slotId);
      if (!otherMatch || !otherSlot)
        throw new Error("Planning des poules simulées incohérent.");
      return pairIsValid(match, slot, otherMatch, otherSlot);
    });
  for (const entry of assignments) {
    if (
      !againstPoolSchedule(
        matchById.get(entry.matchId)!,
        slotById.get(entry.slotId)!,
      )
    ) {
      throw new Error(
        "Un créneau de phase finale est en conflit avec le planning des poules.",
      );
    }
  }
  for (const match of ordered) {
    if (assignmentByMatch.has(match.id)) continue;
    const slot = candidates
      .get(match.id)
      ?.find(
        (candidate) =>
          afterDependencies(match.id, candidate) &&
          againstPoolSchedule(match, candidate) &&
          assignments.every((other) =>
            pairIsValid(
              match,
              candidate,
              matchById.get(other.matchId)!,
              slotById.get(other.slotId)!,
            ),
          ),
      );
    if (!slot) continue;
    const entry = { matchId: match.id, slotId: slot.id };
    assignments.push(entry);
    assignmentByMatch.set(match.id, entry);
  }
  if (!validatePlanning({ ...constraints, assignments }).valid)
    throw new Error(
      "La programmation des phases finales simulées est incohérente.",
    );
  return {
    assignments,
    slots,
    unscheduledMatchIds: matches
      .filter((match) => !assignmentByMatch.has(match.id))
      .map((match) => match.id),
  };
}
