import {
  generateOptimizedPools,
  type GeneratePoolOptions,
  type PoolDraft,
} from "./poolEngine.js";
import {
  buildRoundRobinMatches,
  generatePlanningProposal,
  validatePlanning,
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
    const proposal = generatePlanningProposal({
      ...constraints,
      iterations: options.iterations ?? 20,
      repairUnscheduled: true,
      random: options.random,
    });
    const validation = validatePlanning({
      ...constraints,
      assignments: proposal.assignments,
    });
    if (!validation.valid) throw new Error("Simulation incohérente.");
    return { poolsByTournament, matches, slots, proposal, validation };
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
        candidate.proposal.quality.score > best.proposal.quality.score)
    ) {
      best = candidate;
    }
  }
  return best;
}

export function assertLabPublicationReady(
  result: ReturnType<typeof simulatePlanningLab>,
  validatedPools: ReadonlyMap<string, readonly PoolDraft[]>,
) {
  const matchIds = new Set(result.matches.map((match) => match.id));
  const scheduled = new Set(
    result.proposal.assignments.map((entry) => entry.matchId),
  );
  if (
    !result.validation.valid ||
    matchIds.size === 0 ||
    matchIds.size !== result.matches.length ||
    result.proposal.unscheduledMatchIds.length > 0 ||
    result.proposal.assignments.length !== matchIds.size ||
    scheduled.size !== matchIds.size ||
    [...matchIds].some((id) => !scheduled.has(id))
  ) {
    throw new Error("Le planning simulé doit être complet et cohérent.");
  }
  if (
    validatedPools.size !== result.poolsByTournament.size ||
    [...validatedPools].some(
      ([id, pools]) =>
        JSON.stringify(pools) !==
        JSON.stringify(result.poolsByTournament.get(id)),
    )
  ) {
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
  if (
    (single && count !== 1) ||
    (!single && (count < 2 || count > 3))
  ) {
    throw new Error("Nombre de manches incompatible avec le règlement.");
  }
  let teamASets = 0;
  let teamBSets = 0;
  let teamAPoints = 0;
  let teamBPoints = 0;
  for (const [index, set] of score.sets.entries()) {
    const target = single ? rules.singleGamePoints : index < 2 ? rules.mainSetPoints : rules.decidingSetPoints;
    if (
      !Number.isInteger(target) || target <= 0 ||
      !Number.isInteger(set.teamA) || !Number.isInteger(set.teamB) ||
      Math.min(set.teamA, set.teamB) < 0 ||
      Math.max(set.teamA, set.teamB) !== target ||
      set.teamA === set.teamB
    ) {
      throw new Error("Le vainqueur de chaque manche doit atteindre exactement la cible.");
    }
    if (set.teamA > set.teamB) teamASets++;
    else teamBSets++;
    teamAPoints += set.teamA;
    teamBPoints += set.teamB;
  }
  if (!single && (
    Math.max(teamASets, teamBSets) !== 2 ||
    (count === 3 && (score.sets[0].teamA > score.sets[0].teamB) === (score.sets[1].teamA > score.sets[1].teamB))
  )) {
    throw new Error("La troisième manche n’est autorisée qu’après une manche gagnée de chaque côté.");
  }
  const winner = teamASets > teamBSets ? "a" : "b";
  const margin = Math.abs(teamAPoints - teamBPoints);
  const winPoints = rules.baseWinPoints + (
    (single ? margin >= rules.offensiveBonusMargin : count === 2) ? rules.offensiveBonusPoints : 0
  );
  const lossPoints = rules.baseLossPoints + (
    (single ? margin <= rules.defensiveBonusMargin : count === 3) ? rules.defensiveBonusPoints : 0
  );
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

export function generateLabScore(rules: LabScoreRules, random = Math.random): LabScore {
  const setFor = (target: number, aWins: boolean) => {
    if (!Number.isInteger(target) || target <= 0) throw new Error("Cible de points invalide.");
    const losing = Math.min(target - 1, Math.max(0, Math.floor(random() * target)));
    return aWins ? { teamA: target, teamB: losing } : { teamA: losing, teamB: target };
  };
  const aWins = random() < 0.5;
  if (rules.matchFormat === "single_game") {
    return { sets: [setFor(rules.singleGamePoints, aWins)] };
  }
  const first = random() < 0.5;
  const deciding = random() < 0.5;
  return { sets: [
    setFor(rules.mainSetPoints, first),
    setFor(rules.mainSetPoints, deciding ? !first : first),
    ...(deciding ? [setFor(rules.decidingSetPoints, aWins)] : []),
  ] };
}
