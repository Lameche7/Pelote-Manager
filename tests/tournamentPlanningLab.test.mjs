import assert from "node:assert/strict";
import test from "node:test";

import {
  generatePlanningProposal,
  validatePlanning,
} from "../.test-dist/src/features/tournaments/domain/planningEngine.js";
import {
  assertLabPublicationReady,
  labCommonSlots,
  changeLabAssignment,
  listLabMoveOptions,
  applyLabMoveOption,
  inspectLabHours,
  inspectLabEarlyOptions,
  inspectLabPublication,
  selectLabTestPools,
  calculateLabScore,
  generateLabScore,
  rankLabPools,
  qualifyLabSeries,
  projectLabFinals,
  scheduleLabFinals,
  simulatePlanningLab,
} from "../.test-dist/src/features/tournaments/domain/planningLab.js";

const slot = (id, resourceId, startsAt, endsAt) => ({
  id,
  resourceId,
  resourceName: resourceId,
  date: "2027-01-05",
  startsAt,
  endsAt,
});

const matches = [
  {
    id: "m1",
    poolId: "p1",
    seriesId: "s1",
    teamAId: "a",
    teamBId: "b",
    displayOrder: 0,
  },
  {
    id: "m2",
    poolId: "p2",
    seriesId: "s2",
    teamAId: "c",
    teamBId: "d",
    displayOrder: 0,
  },
];

const fixture = (slots) => ({
  matches,
  slots,
  availability: ["a", "b", "c", "d"].map((teamId) => ({
    teamId,
    slots,
  })),
  allowedSlotIdsByMatch: new Map([
    ["m1", new Set([slots[0].id])],
    ["m2", new Set([slots[1].id])],
  ]),
  iterations: 3,
});

test("un joueur commun ne joue pas simultanement sur deux installations", () => {
  const options = {
    ...fixture([
      slot("x", "trinquet", "17:00", "18:00"),
      slot("y", "mur", "17:30", "18:30"),
    ]),
    playerIdsByTeam: new Map([
      ["a", ["player-1"]],
      ["c", ["player-1"]],
    ]),
  };
  assert.equal(generatePlanningProposal(options).assignments.length, 1);
  assert.equal(
    validatePlanning({
      ...options,
      assignments: [
        { matchId: "m1", slotId: "x" },
        { matchId: "m2", slotId: "y" },
      ],
    }).valid,
    false,
  );
});

test("deux joueurs distincts peuvent jouer simultanement sur deux terrains", () => {
  const options = fixture([
    slot("x", "trinquet", "17:00", "18:00"),
    slot("y", "mur", "17:30", "18:30"),
  ]);
  assert.equal(generatePlanningProposal(options).assignments.length, 2);
});

test("deux identifiants de creneau ne permettent pas de doubler un terrain", () => {
  const options = fixture([
    slot("x", "trinquet", "17:00", "18:00"),
    slot("y", "trinquet", "17:30", "18:30"),
  ]);
  assert.equal(generatePlanningProposal(options).assignments.length, 1);
  assert.equal(
    validatePlanning({
      ...options,
      assignments: [
        { matchId: "m1", slotId: "x" },
        { matchId: "m2", slotId: "y" },
      ],
    }).valid,
    false,
  );
});

test("une partie ne peut pas emprunter un creneau de l autre tournoi", () => {
  const options = fixture([
    slot("x", "trinquet", "17:00", "18:00"),
    slot("y", "mur", "18:00", "19:00"),
  ]);
  assert.equal(
    validatePlanning({
      ...options,
      assignments: [{ matchId: "m1", slotId: "y" }],
    }).valid,
    false,
  );
});

const tournament = (id, resourceId, slots) => {
  const teams = ["a", "b", "c"].map((suffix) => ({
    id: id + suffix,
    seriesId: id + "-series",
    clubNames: [],
  }));
  return {
    id,
    pools: {
      series: [{ id: id + "-series", name: id, teams }],
      pairings: [],
      iterationsPerSeries: 2,
    },
    slots: slots.map((entry) => ({ ...entry, resourceId })),
    availability: teams.map((team) => ({ teamId: team.id, slots })),
    playerIdsByTeam: new Map([[teams[0].id, ["shared-player"]]]),
  };
};

test("le laboratoire conserve toutes les equipes et ne modifie pas les entrees", () => {
  const slots = [
    slot("1", "court", "17:00", "18:00"),
    slot("2", "court", "18:00", "19:00"),
    slot("3", "court", "19:00", "20:00"),
    slot("4", "court", "20:00", "21:00"),
  ];
  const inputs = [
    tournament("a", "trinquet", slots),
    tournament("b", "mur", slots),
  ];
  const original = JSON.stringify(inputs);
  const result = simulatePlanningLab(inputs, {
    rounds: 2,
    iterations: 10,
  });
  assert.equal(result.matches.length, 6);
  assert.equal(result.poolsByTournament.size, 2);
  assert.equal(result.validation.valid, true);
  assert.equal(JSON.stringify(inputs), original);
  assert.equal(new Set(result.slots.map((entry) => entry.id)).size, 8);
  assert.equal(
    result.proposal.assignments.length +
      result.proposal.unscheduledMatchIds.length,
    6,
  );
});

test("le laboratoire refuse une selection dupliquee", () => {
  const input = tournament("a", "trinquet", []);
  assert.throws(() => simulatePlanningLab([input, input]), /invalide/);
});

test("la programmation des poules validées conserve leur composition exacte", () => {
  const slots = [
    slot("1", "court", "17:00", "18:00"),
    slot("2", "court", "18:00", "19:00"),
    slot("3", "court", "19:00", "20:00"),
  ];
  const input = tournament("a", "trinquet", slots);
  const fixed = [
    {
      key: "manual-pool",
      seriesId: "a-series",
      displayOrder: 0,
      targetSize: 3,
      teams: ["ac", "aa", "ab"].map((teamId) => ({ teamId })),
    },
  ];
  const original = JSON.stringify(fixed);
  const result = simulatePlanningLab([input], {
    fixedPoolsByTournament: new Map([["a", fixed]]),
    rounds: 2,
    iterations: 3,
  });
  assert.deepEqual(result.poolsByTournament.get("a"), fixed);
  assert.notEqual(result.poolsByTournament.get("a"), fixed);
  assert.equal(JSON.stringify(fixed), original);
  assert.equal(result.matches.length, 3);
  assert.equal(result.validation.valid, true);
});

test("la programmation fixe refuse une composition incomplète ou étrangère", () => {
  const input = tournament("a", "trinquet", []);
  assert.throws(
    () => simulatePlanningLab([input], { fixedPoolsByTournament: new Map() }),
    /manquante/,
  );
  const invalid = [
    {
      key: "bad",
      seriesId: "a-series",
      displayOrder: 0,
      targetSize: 3,
      teams: ["aa", "ab", "outside"].map((teamId) => ({ teamId })),
    },
  ];
  assert.throws(
    () =>
      simulatePlanningLab([input], {
        fixedPoolsByTournament: new Map([["a", invalid]]),
      }),
    /incohérente/,
  );
});

test("la publication fictive exige le planning complet des poules validées", () => {
  const slots = [
    {
      ...slot("1", "court", "17:00", "18:00"),
      date: "2027-01-04",
    },
    {
      ...slot("2", "court", "18:00", "19:00"),
      date: "2027-01-05",
    },
    {
      ...slot("3", "court", "19:00", "20:00"),
      date: "2027-01-06",
    },
  ];
  const result = simulatePlanningLab([tournament("a", "trinquet", slots)], {
    rounds: 2,
    iterations: 3,
  });
  assert.equal(result.proposal.assignments.length, 3);
  assert.doesNotThrow(() =>
    assertLabPublicationReady(
      result,
      structuredClone(result.poolsByTournament),
    ),
  );
  const stale = structuredClone(result.poolsByTournament);
  stale.get("a")[0].teams.reverse();
  assert.throws(() => assertLabPublicationReady(result, stale), /changé/);
  const incomplete = structuredClone(result);
  incomplete.proposal.assignments.pop();
  assert.throws(
    () => assertLabPublicationReady(incomplete, result.poolsByTournament),
    /complet/,
  );
  const duplicate = structuredClone(result);
  duplicate.proposal.assignments[1] = duplicate.proposal.assignments[0];
  assert.throws(
    () => assertLabPublicationReady(duplicate, result.poolsByTournament),
    /complet/,
  );
});

const scoreRules = {
  matchFormat: "single_game",
  singleGamePoints: 35,
  mainSetPoints: 20,
  decidingSetPoints: 10,
  baseWinPoints: 3,
  baseLossPoints: 1,
  offensiveBonusPoints: 1,
  defensiveBonusPoints: 1,
  offensiveBonusMargin: 10,
  defensiveBonusMargin: 5,
};

test("les scores fictifs suivent la cible et les bonus du règlement", () => {
  const close = calculateLabScore(scoreRules, {
    sets: [{ teamA: 35, teamB: 34 }],
  });
  assert.equal(close.winner, "a");
  assert.equal(close.teamARankingPoints, 3);
  assert.equal(close.teamBRankingPoints, 2);
  const wide = calculateLabScore(scoreRules, {
    sets: [{ teamA: 12, teamB: 35 }],
  });
  assert.equal(wide.teamARankingPoints, 1);
  assert.equal(wide.teamBRankingPoints, 4);
  assert.throws(() =>
    calculateLabScore(scoreRules, { sets: [{ teamA: 34, teamB: 32 }] }),
  );
  assert.throws(() =>
    calculateLabScore(scoreRules, { sets: [{ teamA: 35, teamB: 35 }] }),
  );
});

test("les manches fictives respectent la victoire en deux manches", () => {
  const rules = { ...scoreRules, matchFormat: "best_of_three_sets" };
  const straight = calculateLabScore(rules, {
    sets: [
      { teamA: 20, teamB: 19 },
      { teamA: 20, teamB: 7 },
    ],
  });
  assert.equal(straight.teamARankingPoints, 4);
  const deciding = calculateLabScore(rules, {
    sets: [
      { teamA: 20, teamB: 19 },
      { teamA: 6, teamB: 20 },
      { teamA: 9, teamB: 10 },
    ],
  });
  assert.equal(deciding.winner, "b");
  assert.equal(deciding.teamARankingPoints, 2);
  assert.throws(() =>
    calculateLabScore(rules, {
      sets: [
        { teamA: 20, teamB: 19 },
        { teamA: 20, teamB: 7 },
        { teamA: 9, teamB: 10 },
      ],
    }),
  );
  assert.throws(() =>
    calculateLabScore(rules, {
      sets: [
        { teamA: 20, teamB: 19 },
        { teamA: 6, teamB: 20 },
      ],
    }),
  );
});

test("le remplissage automatique produit des scores valides dans les deux formats", () => {
  for (const matchFormat of ["single_game", "best_of_three_sets"]) {
    const rules = { ...scoreRules, matchFormat };
    for (let index = 0; index < 100; index++) {
      assert.doesNotThrow(() =>
        calculateLabScore(rules, generateLabScore(rules)),
      );
    }
  }
});

test("les classements simulés distinguent les totaux de poule des moyennes générales", () => {
  const pools = [
    {
      key: "p1",
      seriesId: "s",
      displayOrder: 0,
      targetSize: 3,
      teams: ["a", "b", "c"].map((teamId) => ({ teamId })),
    },
    {
      key: "p2",
      seriesId: "s",
      displayOrder: 1,
      targetSize: 4,
      teams: ["d", "e", "f", "g"].map((teamId) => ({ teamId })),
    },
  ];
  const matches = pools.flatMap((pool) =>
    pool.teams.flatMap((a, i) =>
      pool.teams.slice(i + 1).map((b, j) => ({
        id: pool.key + i + j,
        poolId: JSON.stringify(["t", pool.key]),
        seriesId: "s",
        teamAId: a.teamId,
        teamBId: b.teamId,
        displayOrder: 0,
      })),
    ),
  );
  const scores = Object.fromEntries(
    matches.map((match) => [
      match.id,
      calculateLabScore(scoreRules, {
        sets: [{ teamA: 35, teamB: match.teamAId === "a" ? 5 : 20 }],
      }),
    ]),
  );
  const rules = {
    rankingMode: "points_per_match",
    goalAverageMode: "point_difference_per_match",
  };
  const ranking = rankLabPools(pools, matches, scores, "t", new Map(), rules);
  assert.equal(ranking.rankedPools[0].teams[0].teamId, "a");
  assert.equal(ranking.rankedPools[0].teams[0].rankingValue, 8);
  assert.equal(ranking.generalSeries[0].teams[0].teamId, "a");
  assert.equal(ranking.generalSeries[0].teams[0].rankingValue, 4);
  assert.equal(ranking.generalSeries[0].teams[1].teamId, "d");
  const empty = rankLabPools(pools, matches, {}, "t", new Map(), rules);
  assert.ok(
    empty.rankedPools.every((pool) =>
      pool.teams.every((team) => team.position === 1 && team.isTied),
    ),
  );
});

test("les barrages simulés croisés alimentent les bonnes demi-finales", () => {
  const pools = ["p1", "p2"].map((key, index) => ({
    key,
    seriesId: "s",
    displayOrder: index,
    targetSize: 3,
    teams: [1, 2, 3].map((number) => ({ teamId: key + "-" + number })),
  }));
  const matches = pools.flatMap((pool) =>
    pool.teams.flatMap((a, i) =>
      pool.teams.slice(i + 1).map((b, j) => ({
        id: pool.key + i + j,
        poolId: JSON.stringify(["t", pool.key]),
        seriesId: "s",
        teamAId: a.teamId,
        teamBId: b.teamId,
        displayOrder: 0,
      })),
    ),
  );
  const scores = Object.fromEntries(
    matches.map((match) => [
      match.id,
      calculateLabScore(scoreRules, {
        sets: [{ teamA: 35, teamB: 20 }],
      }),
    ]),
  );
  const rules = {
    rankingMode: "points_per_match",
    goalAverageMode: "point_difference_per_match",
  };
  const ranking = rankLabPools(pools, matches, scores, "t", new Map(), rules);
  const seeds = qualifyLabSeries(ranking, "s", 6, true);
  assert.deepEqual(
    seeds.map((seed) => seed.teamId),
    ["p1-1", "p2-1", "p2-2", "p1-2", "p2-3", "p1-3"],
  );
  let projection = projectLabFinals(seeds, true, {});
  assert.equal(projection.matches.length, 5);
  assert.equal(projection.matches[0].teamA.teamId, "p2-2");
  assert.equal(projection.matches[0].teamB.teamId, "p1-3");
  assert.equal(projection.matches[2].teamB, null);
  const finalScores = {};
  for (let index = 0; index < 5; index++) {
    projection = projectLabFinals(seeds, true, finalScores);
    const match = projection.matches.find(
      (match) => match.teamA && match.teamB && !match.score,
    );
    finalScores[match.id] = {
      teamAId: match.teamA.teamId,
      teamBId: match.teamB.teamId,
      calculated: calculateLabScore(scoreRules, {
        sets: [{ teamA: 35, teamB: 20 }],
      }),
    };
  }
  projection = projectLabFinals(seeds, true, finalScores);
  assert.equal(projection.matches[2].teamB.teamId, "p2-2");
  assert.equal(projection.champion.teamId, "p1-1");
  const incomplete = rankLabPools(pools, matches, {}, "t", new Map(), rules);
  assert.throws(() => qualifyLabSeries(incomplete, "s", 6, true), /scores/);
});

test("une égalité absolue au seuil bloque la qualification simulée", () => {
  const pool = {
    key: "p",
    seriesId: "s",
    displayOrder: 0,
    targetSize: 3,
    teams: ["a", "b", "c"].map((teamId) => ({ teamId })),
  };
  const matches = [
    ["a", "b"],
    ["b", "c"],
    ["c", "a"],
  ].map(([teamAId, teamBId], index) => ({
    id: String(index),
    poolId: JSON.stringify(["t", "p"]),
    seriesId: "s",
    teamAId,
    teamBId,
    displayOrder: index,
  }));
  const scores = Object.fromEntries(
    matches.map((match) => [
      match.id,
      calculateLabScore(scoreRules, { sets: [{ teamA: 35, teamB: 20 }] }),
    ]),
  );
  const ranking = rankLabPools([pool], matches, scores, "t", new Map(), {
    rankingMode: "points_per_match",
    goalAverageMode: "point_difference_per_match",
  });
  assert.throws(() => qualifyLabSeries(ranking, "s", 2, false), /Égalité/);
});

test("la programmation finale simulée respecte les dépendances et les terrains", () => {
  const seeds = [1, 2, 3, 4].map((seed) => ({
    seed,
    teamId: "team" + seed,
    teamLabel: "Équipe " + seed,
  }));
  const scores = {};
  const initial = projectLabFinals(seeds, false, scores);
  for (const match of initial.matches.filter(
    (match) => match.teamA && match.teamB,
  )) {
    scores[match.id] = {
      teamAId: match.teamA.teamId,
      teamBId: match.teamB.teamId,
      calculated: calculateLabScore(scoreRules, {
        sets: [{ teamA: 35, teamB: 20 }],
      }),
    };
  }
  const slots = [
    slot("1", "court", "17:00", "18:00"),
    slot("2", "court", "18:00", "19:00"),
    {
      ...slot("3", "court", "19:00", "20:00"),
      date: "2027-01-06",
    },
  ];
  const source = {
    tournamentId: "t",
    slots,
    availability: seeds.map((seed) => ({ teamId: seed.teamId, slots })),
    playerIdsByTeam: new Map(),
  };
  const bracket = {
    tournamentId: "t",
    seriesId: "s",
    seeds,
    crossPools: false,
    scores,
  };
  const planning = scheduleLabFinals([source], [bracket]);
  assert.equal(planning.assignments.length, 3);
  assert.equal(planning.unscheduledMatchIds.length, 0);
  assert.equal(
    planning.slots.find(
      (slot) =>
        slot.id ===
        planning.assignments.find(
          (entry) => entry.matchId === JSON.stringify(["s", "2:1"]),
        ).slotId,
    ).startsAt,
    "19:00",
  );
  const sameDaySlots = slots.map((entry) => ({
    ...entry,
    date: "2027-01-05",
  }));
  const sameDay = scheduleLabFinals(
    [
      {
        ...source,
        slots: sameDaySlots,
        availability: seeds.map((seed) => ({
          teamId: seed.teamId,
          slots: sameDaySlots,
        })),
      },
    ],
    [bracket],
  );
  assert.equal(sameDay.assignments.length, 2);
  assert.equal(sameDay.unscheduledMatchIds.length, 1);
  assert.deepEqual(
    scheduleLabFinals([source], [bracket], planning.assignments).assignments,
    planning.assignments,
  );
});

test("la programmation finale simultanée interdit deux parties au même joueur", () => {
  const slots1 = [slot("x", "trinquet", "17:00", "18:00")];
  const slots2 = [slot("y", "mur", "17:00", "18:00")];
  const sources = [
    ["t1", slots1],
    ["t2", slots2],
  ].map(([tournamentId, slots]) => ({
    tournamentId,
    slots,
    availability: [1, 2].map((n) => ({ teamId: tournamentId + n, slots })),
    playerIdsByTeam: new Map([[tournamentId + "1", ["joueur-commun"]]]),
  }));
  const brackets = sources.map(({ tournamentId }) => ({
    tournamentId,
    seriesId: tournamentId + "s",
    seeds: [1, 2].map((seed) => ({
      seed,
      teamId: tournamentId + seed,
      teamLabel: tournamentId + seed,
    })),
    crossPools: false,
    scores: {},
  }));
  const result = scheduleLabFinals(sources, brackets);
  assert.equal(result.assignments.length, 1);
  assert.equal(result.unscheduledMatchIds.length, 1);
});

test("le test utilise le brouillon échangé sans modifier les compositions enregistrées", () => {
  const slots = Array.from({ length: 8 }, (_, index) =>
    slot(
      String(index),
      "court",
      String(10 + index) + ":00",
      String(11 + index) + ":00",
    ),
  );
  const first = tournament("a", "trinquet", slots);
  const second = tournament("b", "mur", slots);
  const series = first.pools.series[0];
  const extra = ["d", "e", "f"].map((suffix) => ({
    id: "a" + suffix,
    seriesId: series.id,
    clubNames: [],
  }));
  series.teams.push(...extra);
  first.pools.poolSizesBySeries = { [series.id]: [3, 3] };
  first.availability.push(...extra.map((team) => ({ teamId: team.id, slots })));
  const initial = simulatePlanningLab([first, second], {
    rounds: 1,
    iterations: 3,
  });
  const saved = [...initial.poolsByTournament].map(([tournamentId, pools]) => ({
    tournamentId,
    pools,
  }));
  const original = structuredClone(saved);
  const draft = structuredClone(saved[0].pools);
  const left = draft[0].teams[0].teamId;
  const right = draft[1].teams[0].teamId;
  draft[0].teams[0].teamId = right;
  draft[1].teams[0].teamId = left;
  const selected = selectLabTestPools(saved, {
    tournamentId: "a",
    pools: draft,
    dirty: true,
  });
  const result = simulatePlanningLab([first, second], {
    fixedPoolsByTournament: selected,
    rounds: 1,
    iterations: 3,
  });
  assert.deepEqual(result.poolsByTournament.get("a"), draft);
  assert.deepEqual(result.poolsByTournament.get("b"), saved[1].pools);
  assert.deepEqual(saved, original);
  assert.notEqual(selected.get("a"), draft);
  assert.deepEqual(
    selectLabTestPools(saved, {
      tournamentId: "a",
      pools: draft,
      dirty: false,
    }).get("a"),
    saved[0].pools,
  );
  assert.throws(
    () => assertLabPublicationReady(result, initial.poolsByTournament),
    /complet|changé/,
  );
});

test("la publication indique chaque condition manquante sans effacer le calcul", () => {
  const slots = [
    {
      ...slot("1", "court", "17:00", "18:00"),
      date: "2027-01-04",
    },
    {
      ...slot("2", "court", "18:00", "19:00"),
      date: "2027-01-05",
    },
    {
      ...slot("3", "court", "19:00", "20:00"),
      date: "2027-01-06",
    },
  ];
  const result = simulatePlanningLab([tournament("a", "trinquet", slots)], {
    rounds: 1,
    iterations: 3,
  });
  const workspace = {
    tournamentId: "a",
    name: "Trinquet",
    status: "pools_generated",
    pools: structuredClone(result.poolsByTournament.get("a")),
  };
  const unvalidated = inspectLabPublication(result, [workspace], null);
  assert.equal(unvalidated.complete, true);
  assert.equal(unvalidated.coherent, true);
  assert.equal(unvalidated.compositionMatches, true);
  assert.equal(unvalidated.pools[0].validated, false);
  assert.equal(unvalidated.ready, false);

  const validated = { ...workspace, status: "pools_validated" };
  assert.equal(inspectLabPublication(result, [validated], null).ready, true);
  assert.equal(
    inspectLabPublication(result, [validated], {
      tournamentId: "a",
      dirty: true,
    }).ready,
    false,
  );
  assert.equal(
    inspectLabPublication(result, [validated], {
      tournamentId: "a",
      dirty: false,
      pending: true,
    }).ready,
    false,
  );
  const stale = structuredClone(validated);
  stale.pools[0].teams.reverse();
  assert.equal(
    inspectLabPublication(result, [stale], null).compositionMatches,
    false,
  );
  const missing = inspectLabPublication(null, [validated], null);
  assert.equal(missing.complete, false);
  assert.equal(missing.ready, false);
  assert.equal(missing.pools[0].validated, true);
  assert.equal(inspectLabPublication(result, [], null).ready, false);
  const incomplete = structuredClone(result);
  incomplete.proposal.assignments.pop();
  const partial = inspectLabPublication(incomplete, [validated], null);
  assert.equal(partial.scheduledCount, 2);
  assert.equal(partial.totalCount, 3);
  assert.equal(partial.ready, false);
});

test("les déplacements manuels du laboratoire préservent les contraintes et la composition", () => {
  const slots = [
    {
      ...slot("1", "court", "17:00", "18:00"),
      date: "2027-01-04",
    },
    {
      ...slot("2", "court", "18:00", "19:00"),
      date: "2027-01-05",
    },
    {
      ...slot("3", "court", "19:00", "20:00"),
      date: "2027-01-06",
    },
    {
      ...slot("4", "court", "20:00", "21:00"),
      date: "2027-01-07",
    },
    {
      ...slot("5", "court", "21:00", "22:00"),
      date: "2027-01-08",
    },
    {
      ...slot("6", "court", "22:00", "23:00"),
      date: "2027-01-09",
    },
  ];
  const inputs = [
    tournament("a", "trinquet", slots),
    tournament("b", "mur", slots),
  ];
  const result = simulatePlanningLab(inputs, { rounds: 2, iterations: 10 });
  assert.equal(result.proposal.assignments.length, 6);
  const match = result.matches.find(
    (item) => item.teamAId === "aa" || item.teamBId === "aa",
  );
  const other = result.matches.find(
    (item) => item.teamAId === "ba" || item.teamBId === "ba",
  );
  const original = result.proposal.assignments.find(
    (entry) => entry.matchId === match.id,
  );
  const otherAssignment = result.proposal.assignments.find(
    (entry) => entry.matchId === other.id,
  );
  const otherSlot = result.slots.find(
    (item) => item.id === otherAssignment.slotId,
  );
  assert.throws(
    () => changeLabAssignment(result, match.id, otherSlot.id),
    /hors tournoi/,
  );
  const overlapping = labCommonSlots(result, match.id).find(
    (item) =>
      item.date === otherSlot.date && item.startsAt === otherSlot.startsAt,
  );
  assert.throws(
    () => changeLabAssignment(result, match.id, overlapping.id),
    /conflit/,
  );
  const removed = changeLabAssignment(result, match.id, null);
  assert.equal(removed.proposal.assignments.length, 5);
  assert.equal(removed.proposal.unscheduledMatchIds.includes(match.id), true);
  assert.equal(removed.proposal.quality.scheduledMatches, 5);
  assert.throws(
    () => assertLabPublicationReady(removed, result.poolsByTournament),
    /complet/,
  );
  assert.equal(result.proposal.assignments.length, 6);
  const restored = changeLabAssignment(removed, match.id, original.slotId);
  assert.equal(restored.validation.valid, true);
  assert.equal(restored.proposal.quality.scheduledMatches, 6);
  assert.deepEqual(restored.poolsByTournament, result.poolsByTournament);
  assert.doesNotThrow(() =>
    assertLabPublicationReady(restored, result.poolsByTournament),
  );
});

test("les échanges proposés sont atomiques et préservent toutes les autres rencontres", () => {
  const slots = [
    {
      ...slot("1", "court", "17:00", "18:00"),
      date: "2027-01-04",
    },
    {
      ...slot("2", "court", "18:00", "19:00"),
      date: "2027-01-05",
    },
    {
      ...slot("3", "court", "19:00", "20:00"),
      date: "2027-01-06",
    },
    {
      ...slot("4", "court", "20:00", "21:00"),
      date: "2027-01-07",
    },
    {
      ...slot("5", "court", "21:00", "22:00"),
      date: "2027-01-08",
    },
    {
      ...slot("6", "court", "22:00", "23:00"),
      date: "2027-01-09",
    },
  ];
  const result = simulatePlanningLab([tournament("a", "trinquet", slots)], {
    iterations: 3,
  });
  assert.equal(result.proposal.assignments.length, 3);
  const current = result.proposal.assignments[0];
  const choices = listLabMoveOptions(result, current.matchId);
  const swap = choices.options.find((item) => item.swapMatchId);
  assert.ok(swap);
  const direct = choices.options.find((item) => !item.swapMatchId);
  assert.ok(direct);
  for (const option of choices.options) {
    const next = applyLabMoveOption(result, current.matchId, option);
    assert.equal(next.validation.valid, true);
    assert.equal(next.proposal.assignments.length, 3);
    assert.deepEqual(next.poolsByTournament, result.poolsByTournament);
    const changed = new Set([current.matchId, option.swapMatchId]);
    for (const assignment of result.proposal.assignments.filter(
      (entry) => !changed.has(entry.matchId),
    )) {
      assert.deepEqual(
        next.proposal.assignments.find(
          (entry) => entry.matchId === assignment.matchId,
        ),
        assignment,
      );
    }
    const before = inspectLabHours(result);
    for (const [id, after] of inspectLabHours(next)) {
      assert.ok(after.lateExcess <= before.get(id).lateExcess);
      assert.ok(after.dayPenalty <= before.get(id).dayPenalty);
      assert.ok(!after.allLate || before.get(id).allLate);
    }
  }
  assert.throws(
    () =>
      applyLabMoveOption(result, current.matchId, {
        ...swap,
        returnSlotId: "unknown",
      }),
    /compatible/,
  );
  const swapped = applyLabMoveOption(result, current.matchId, swap);
  assert.throws(
    () => applyLabMoveOption(swapped, current.matchId, swap),
    /compatible/,
  );
});

test("une proposition écarte les horaires qui feraient jouer toutes les parties d'une équipe tard", () => {
  const slots = [
    {
      ...slot("1", "court", "17:00", "18:00"),
      date: "2027-01-04",
    },
    {
      ...slot("2", "court", "18:00", "19:00"),
      date: "2027-01-05",
    },
    {
      ...slot("3", "court", "19:00", "20:00"),
      date: "2027-01-06",
    },
    {
      ...slot("4", "court", "21:00", "22:00"),
      date: "2027-01-07",
    },
    {
      ...slot("5", "court", "22:00", "23:00"),
      date: "2027-01-08",
    },
  ];
  const result = simulatePlanningLab([tournament("a", "trinquet", slots)], {
    iterations: 3,
  });
  const first = result.proposal.assignments[0];
  const late = result.slots.find((item) => item.startsAt === "21:00");
  const baseline = changeLabAssignment(result, first.matchId, late.id);
  const firstMatch = result.matches.find((item) => item.id === first.matchId);
  const second = baseline.matches.find(
    (item) =>
      item.id !== first.matchId &&
      [item.teamAId, item.teamBId].includes(firstMatch.teamAId),
  );
  const options = listLabMoveOptions(baseline, second.id);
  const last = baseline.slots.find((item) => item.startsAt === "22:00");
  assert.ok(options.fairnessCount > 0);
  assert.ok(!options.options.some((item) => item.slotId === last.id));
  const forced = changeLabAssignment(baseline, second.id, last.id);
  assert.equal(inspectLabHours(forced).get(firstMatch.teamAId).allLate, true);
});

test("le diagnostic avant 21 h distingue les disponibilités communes et les solutions réelles", () => {
  const slots = [
    { ...slot("1", "court", "21:00", "22:00"), date: "2027-01-04" },
    { ...slot("2", "court", "21:00", "22:00"), date: "2027-01-11" },
    { ...slot("3", "court", "18:00", "19:00"), date: "2027-01-25" },
    { ...slot("4", "court", "18:00", "19:00"), date: "2027-01-18" },
  ];
  const input = tournament("a", "trinquet", slots);
  const fixed = [
    {
      key: "manual-pool",
      seriesId: "a-series",
      displayOrder: 0,
      targetSize: 3,
      teams: ["aa", "ab", "ac"].map((teamId) => ({ teamId })),
    },
  ];
  input.availability = [
    { teamId: "aa", slots },
    { teamId: "ab", slots: [slots[0], slots[3]] },
    { teamId: "ac", slots: [slots[1], slots[2], slots[3]] },
  ];
  const result = simulatePlanningLab([input], {
    fixedPoolsByTournament: new Map([["a", fixed]]),
    iterations: 3,
  });
  const byPair = (x, y) =>
    result.matches.find(
      (m) =>
        [m.teamAId, m.teamBId].includes(x) &&
        [m.teamAId, m.teamBId].includes(y),
    );
  const bySlot = (id) => result.slots.find((s) => JSON.parse(s.id)[1] === id);
  const assignments = [
    { matchId: byPair("aa", "ab").id, slotId: bySlot("1").id },
    { matchId: byPair("aa", "ac").id, slotId: bySlot("2").id },
    { matchId: byPair("ab", "ac").id, slotId: bySlot("4").id },
  ];
  const baseline = {
    ...result,
    proposal: { ...result.proposal, assignments, unscheduledMatchIds: [] },
  };
  assert.equal(
    validatePlanning({ ...baseline.constraints, assignments }).valid,
    true,
  );
  assert.equal(inspectLabHours(baseline).get("aa").allLate, true);
  const original = JSON.stringify(baseline.proposal);
  const diagnostics = inspectLabEarlyOptions(baseline, "aa");
  const blocked = diagnostics.find((d) => d.opponentId === "ab");
  const available = diagnostics.find((d) => d.opponentId === "ac");
  assert.equal(blocked.commonCount, 1);
  assert.equal(blocked.bestOption, null);
  assert.ok(blocked.conflictCount > 0);
  assert.equal(available.commonCount, 2);
  assert.ok(available.directCount > 0);
  const next = applyLabMoveOption(
    baseline,
    available.matchId,
    available.bestOption,
  );
  assert.equal(next.validation.valid, true);
  assert.equal(next.proposal.assignments.length, 3);
  assert.equal(inspectLabHours(next).get("aa").allLate, false);
  assert.equal(JSON.stringify(baseline.proposal), original);
});

test("une partie non placée peut déplacer l’occupante vers un créneau libre", () => {
  const slots = [
    slot("x", "court", "17:00", "18:00"),
    slot("y", "court", "18:00", "19:00"),
  ];
  const constraints = {
    ...fixture(slots),
    allowedSlotIdsByMatch: new Map([
      ["m1", new Set(["x"])],
      ["m2", new Set(["x", "y"])],
    ]),
    playerIdsByTeam: new Map(),
  };
  const result = {
    matches,
    slots,
    constraints,
    proposal: { assignments: [{ matchId: "m2", slotId: "x" }] },
  };
  const option = listLabMoveOptions(result, "m1").options.find(
    (entry) => entry.swapMatchId === "m2",
  );
  assert.ok(option);
  assert.equal(option.returnSlotId, "y");
  const applied = applyLabMoveOption(result, "m1", option);
  assert.equal(applied.proposal.assignments.length, 2);
  assert.equal(applied.validation.valid, true);
});
