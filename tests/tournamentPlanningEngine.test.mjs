import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

import {
  buildRoundRobinMatches,
  generatePlanningProposal,
  generateAdvancedPlanningProposal,
  hasDuplicateMatchPairs,
  createPlanningEditCheck,
  planningWeekKey,
  planningMatchCountForPoolSize,
  validatePlanning,
} from "../.test-dist/src/features/tournaments/domain/planningEngine.js";

const pool = {
  id: "pool-a",
  seriesId: "series-1",
  displayOrder: 0,
  teamIds: ["a", "b", "c", "d"],
};

const makeSlot = (id, date, startsAt, endsAt, resourceId = "court-1") => ({
  id,
  resourceId,
  resourceName: resourceId,
  date,
  startsAt,
  endsAt,
});

const availabilityFor = (teamIds, slots) =>
  teamIds.map((teamId) => ({
    teamId,
    slots: slots.map(({ date, startsAt, endsAt }) => ({
      date,
      startsAt,
      endsAt,
    })),
  }));

test("une poule genere exactement une rencontre par paire d equipes", () => {
  assert.equal(planningMatchCountForPoolSize(4), 6);
  assert.equal(planningMatchCountForPoolSize(5), 10);
  assert.equal(planningMatchCountForPoolSize(6), 15);

  const matches = buildRoundRobinMatches([pool]);
  assert.equal(matches.length, 6);
  assert.equal(hasDuplicateMatchPairs(matches), false);
  assert.deepEqual(
    new Set(matches.flatMap((match) => [match.teamAId, match.teamBId])),
    new Set(pool.teamIds),
  );
});

test("le moteur planifie tous les matchs quand les capacites suffisent", () => {
  const matches = buildRoundRobinMatches([pool]);
  const slots = [
    makeSlot("s1", "2026-09-01", "17:00:00", "18:00:00"),
    makeSlot("s2", "2026-09-01", "18:00:00", "19:00:00"),
    makeSlot("s3", "2026-09-02", "17:00:00", "18:00:00"),
    makeSlot("s4", "2026-09-02", "18:00:00", "19:00:00"),
    makeSlot("s5", "2026-09-03", "17:00:00", "18:00:00"),
    makeSlot("s6", "2026-09-03", "18:00:00", "19:00:00"),
  ];

  const proposal = generatePlanningProposal({
    matches,
    slots,
    availability: availabilityFor(pool.teamIds, slots),
    iterations: 25,
    random: () => 0.42,
  });

  assert.equal(proposal.unscheduledMatchIds.length, 0);
  assert.equal(proposal.assignments.length, 6);
  assert.equal(proposal.quality.completionRate, 100);
  assert.equal(proposal.quality.availabilityRate, 100);
  assert.equal(
    new Set(proposal.assignments.map((item) => item.slotId)).size,
    6,
  );
});

test("le repos minimal peut rendre une rencontre impossible a placer", () => {
  const matches = buildRoundRobinMatches([
    {
      id: "pool-b",
      seriesId: "series-1",
      displayOrder: 0,
      teamIds: ["a", "b", "c"],
    },
  ]);
  const slots = [
    makeSlot("s1", "2026-09-01", "17:00:00", "18:00:00"),
    makeSlot("s2", "2026-09-01", "18:00:00", "19:00:00"),
    makeSlot("s3", "2026-09-02", "17:00:00", "18:00:00"),
  ];

  const proposal = generatePlanningProposal({
    matches,
    slots,
    availability: availabilityFor(["a", "b", "c"], slots),
    minimumRestMinutes: 60,
    iterations: 20,
    random: () => 0.2,
  });

  assert.equal(proposal.assignments.length, 2);
  assert.equal(proposal.unscheduledMatchIds.length, 1);
  assert.equal(proposal.quality.completionRate, 67);
});

test("une absence de disponibilite commune produit un diagnostic explicite", () => {
  const matches = buildRoundRobinMatches([
    {
      id: "pool-c",
      seriesId: "series-1",
      displayOrder: 0,
      teamIds: ["a", "b"],
    },
  ]);
  const slotA = makeSlot("s1", "2026-09-01", "17:00:00", "18:00:00");
  const slotB = makeSlot("s2", "2026-09-02", "17:00:00", "18:00:00");

  const proposal = generatePlanningProposal({
    matches,
    slots: [slotA, slotB],
    availability: [
      { teamId: "a", slots: [slotA] },
      { teamId: "b", slots: [slotB] },
    ],
    iterations: 1,
  });

  assert.equal(proposal.assignments.length, 0);
  assert.equal(proposal.diagnostics[0]?.code, "no_common_availability");
});

test("la validation refuse un meme terrain et creneau utilise deux fois", () => {
  const matches = buildRoundRobinMatches([pool]).slice(0, 2);
  const slot = makeSlot("s1", "2026-09-01", "17:00:00", "18:00:00");
  const validation = validatePlanning({
    matches,
    slots: [slot],
    availability: availabilityFor(pool.teamIds, [slot]),
    assignments: [
      { matchId: matches[0].id, slotId: slot.id },
      { matchId: matches[1].id, slotId: slot.id },
    ],
  });

  assert.equal(validation.valid, false);
  assert.equal(validation.diagnostics.length, 1);
});

test("la migration persiste les matchs et le planning sans publier le calendrier", async () => {
  const migration = await readFile(
    new URL(
      "../supabase/migrations/20260811203500_add_tournament_planning_engine.sql",
      import.meta.url,
    ),
    "utf8",
  );

  assert.match(migration, /create table public\.tournament_matches/i);
  assert.match(migration, /create table public\.tournament_match_planning/i);
  assert.match(migration, /admin_prepare_tournament_matches/i);
  assert.match(migration, /admin_save_tournament_planning/i);
  assert.match(migration, /status = 'planning_generated'/i);
  assert.doesNotMatch(migration, /calendar_occupations/i);
});

test("l atelier admin genere, controle et enregistre le planning", async () => {
  const page = await readFile(
    new URL(
      "../src/features/admin/tournaments/pages/AdminTournamentPlanningPage.tsx",
      import.meta.url,
    ),
    "utf8",
  );
  const routes = await readFile(
    new URL("../src/shared/config/routes.ts", import.meta.url),
    "utf8",
  );

  assert.match(page, /operationalPlanning\.worker/);
  assert.match(page, /Enregistrer le brouillon/);
  assert.match(page, /validatePlanning/);
  assert.match(page, /Générer le planning/);
  assert.match(page, /Enregistrer le planning/);
  assert.match(
    routes,
    /adminTournamentPlanning:\s*"\/admin\/tournois\/planning"/,
  );
});

test("le rattrapage deplace une rencontre sans perdre les placements acquis", () => {
  const matches = ["a", "b", "c"].map((id, index) => ({
    id,
    poolId: "pool-" + id,
    seriesId: "series-1",
    teamAId: id + "1",
    teamBId: id + "2",
    displayOrder: index,
  }));
  const slots = [
    makeSlot("s1", "2026-09-01", "17:00:00", "18:00:00"),
    makeSlot("s2", "2026-09-02", "17:00:00", "18:00:00"),
    makeSlot("s3", "2026-09-03", "17:00:00", "18:00:00"),
  ];
  const options = {
    matches,
    slots,
    availability: [
      ...availabilityFor(["a1", "a2"], [slots[0], slots[2]]),
      ...availabilityFor(["b1", "b2"], [slots[0], slots[1]]),
      ...availabilityFor(["c1", "c2"], [slots[0], slots[1]]),
    ],
    iterations: 1,
    random: () => 0.5,
  };
  const initial = generatePlanningProposal(options);
  assert.equal(initial.assignments.length, 2);
  const repaired = generatePlanningProposal({
    ...options,
    repairUnscheduled: true,
  });
  assert.equal(repaired.assignments.length, 3);
  assert.equal(repaired.unscheduledMatchIds.length, 0);
  assert.equal(
    validatePlanning({ ...options, assignments: repaired.assignments }).valid,
    true,
  );
  assert.equal(
    repaired.assignments.find((entry) => entry.matchId === "a")?.slotId,
    "s3",
  );
});

test("les horaires tardifs sont redistribués par échange sans perdre de parties", () => {
  const matches = [
    { id: "ab", teamAId: "a", teamBId: "b" },
    { id: "de", teamAId: "d", teamBId: "e" },
    { id: "ac", teamAId: "a", teamBId: "c" },
  ].map((match, displayOrder) => ({
    ...match,
    displayOrder,
    poolId: "p",
    seriesId: "s",
  }));
  const slots = [
    makeSlot("late1", "2026-09-01", "21:00:00", "22:00:00"),
    makeSlot("early", "2026-09-02", "20:00:00", "21:00:00"),
    makeSlot("late2", "2026-09-02", "21:30:00", "22:30:00"),
  ];
  const options = {
    matches,
    slots,
    availability: [
      ...availabilityFor(["a"], slots),
      ...availabilityFor(["b"], [slots[0]]),
      ...availabilityFor(["c", "d", "e"], slots.slice(1)),
    ],
    iterations: 1,
    random: () => 0.5,
  };
  const proposal = generatePlanningProposal(options);
  assert.equal(proposal.assignments.length, 3);
  assert.equal(proposal.unscheduledMatchIds.length, 0);
  assert.equal(
    proposal.assignments.find((entry) => entry.matchId === "ac")?.slotId,
    "early",
  );
  assert.equal(
    proposal.assignments.find((entry) => entry.matchId === "de")?.slotId,
    "late2",
  );
  assert.equal(
    validatePlanning({ ...options, assignments: proposal.assignments }).valid,
    true,
  );

  // The exchange must not violate installation restrictions.
  const restricted = {
    ...options,
    allowedSlotIdsByMatch: new Map([
      ["ab", new Set(["late1"])],
      ["de", new Set(["early"])],
      ["ac", new Set(["early", "late2"])],
    ]),
  };
  const fallback = generatePlanningProposal(restricted);
  assert.equal(fallback.assignments.length, 3);
  assert.equal(
    fallback.assignments.find((entry) => entry.matchId === "ac")?.slotId,
    "late2",
  );
  assert.equal(
    validatePlanning({ ...restricted, assignments: fallback.assignments })
      .valid,
    true,
  );
});

test("des horaires tardifs imposés ne rendent pas un planning incomplet", () => {
  const matches = buildRoundRobinMatches([
    { ...pool, teamIds: ["a", "b", "c"] },
  ]);
  const slots = [
    makeSlot("s1", "2026-09-01", "21:00:00", "22:00:00"),
    makeSlot("s2", "2026-09-02", "21:30:00", "22:30:00"),
    makeSlot("s3", "2026-09-03", "22:00:00", "23:00:00"),
  ];
  const options = {
    matches,
    slots,
    availability: availabilityFor(["a", "b", "c"], slots),
    iterations: 1,
    random: () => 0.5,
  };
  const proposal = generatePlanningProposal(options);
  assert.equal(proposal.assignments.length, 3);
  assert.equal(proposal.unscheduledMatchIds.length, 0);
  assert.equal(
    validatePlanning({ ...options, assignments: proposal.assignments }).valid,
    true,
  );
});

test("comparaison des deux moteurs sur 216 équipes et deux installations", () => {
  const pools = [];
  const slots = [];
  const availability = [];
  const slotIdsByPool = new Map();
  const capacities = [
    { resource: "mur", series: [12, 12, 28, 28, 12] },
    { resource: "trinquet", series: [12, 32, 40, 40] },
  ];
  for (const { resource, series } of capacities) {
    let poolIndex = 0;
    for (const [seriesIndex, capacity] of series.entries()) {
      for (let index = 0; index < capacity / 4; index++, poolIndex++) {
        const id = resource + "-" + poolIndex;
        const seriesId = resource + "-s" + seriesIndex;
        const teamIds = Array.from({ length: 4 }, (_, n) => id + "-t" + n);
        const block = Math.floor(poolIndex / 2);
        const blockSlots = [];
        for (let day = 0; day < 3; day++) {
          const date = new Date(Date.UTC(2027, 1, 1 + block * 3 + day))
            .toISOString()
            .slice(0, 10);
          for (let hour = 19; hour <= 22; hour++) {
            const slotId = resource + "-" + date + "-" + hour;
            const slot = makeSlot(
              slotId,
              date,
              hour + ":00:00",
              hour + 1 + ":00:00",
              resource,
            );
            blockSlots.push(slot);
            if (poolIndex % 2 === 0) slots.push(slot);
          }
        }
        pools.push({ id, seriesId, displayOrder: poolIndex, teamIds });
        availability.push(...availabilityFor(teamIds, blockSlots));
        slotIdsByPool.set(id, new Set(blockSlots.map((slot) => slot.id)));
      }
    }
  }
  const matches = buildRoundRobinMatches(pools);
  const allowedSlotIdsByMatch = new Map(
    matches.map((match) => [match.id, slotIdsByPool.get(match.poolId)]),
  );
  const options = {
    matches,
    slots,
    availability,
    allowedSlotIdsByMatch,
    minimumRestMinutes: 60,
    iterations: 3,
    repairUnscheduled: true,
  };
  const seededRandom = () => {
    let seed = 42;
    return () => {
      seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
      return seed / 4294967296;
    };
  };
  const before = generatePlanningProposal({
    ...options,
    random: seededRandom(),
    optimizeLateHours: false,
  });
  const start = performance.now();
  const after = generatePlanningProposal({
    ...options,
    random: seededRandom(),
  });
  const elapsed = Math.round(performance.now() - start);
  const matchById = new Map(matches.map((match) => [match.id, match]));
  const slotById = new Map(slots.map((slot) => [slot.id, slot]));
  const lateCounts = (proposal) => {
    const counts = new Map(availability.map(({ teamId }) => [teamId, 0]));
    for (const { matchId, slotId } of proposal.assignments) {
      if (slotById.get(slotId).startsAt < "21:00:00") continue;
      const { teamAId, teamBId } = matchById.get(matchId);
      for (const id of [teamAId, teamBId]) counts.set(id, counts.get(id) + 1);
    }
    return counts;
  };
  const previous = lateCounts(before);
  const next = lateCounts(after);
  const allLate = (counts) =>
    [...counts.values()].filter((count) => count === 3).length;
  assert.equal(availability.length, 216);
  assert.equal(matches.length, 324);
  assert.deepEqual(after.unscheduledMatchIds, before.unscheduledMatchIds);
  assert.equal(after.assignments.length, before.assignments.length);
  for (const [id, count] of next) {
    assert.ok(count <= 2 || previous.get(id) === 3);
  }
  assert.ok(allLate(next) < allLate(previous));
  assert.deepEqual(after.lateHourComparison, {
    before: allLate(previous),
    after: allLate(next),
  });
  assert.equal(before.lateHourComparison, undefined);
  assert.equal(
    validatePlanning({ ...options, assignments: after.assignments }).valid,
    true,
  );
  console.log(
    "Synthetic Morlaas scale:",
    JSON.stringify({
      matches: matches.length,
      scheduled: after.assignments.length,
      allLateBefore: allLate(previous),
      allLateAfter: allLate(next),
      elapsedMs: elapsed,
    }),
  );
});

test("une équipe ne peut pas jouer deux parties le même jour, même avec du repos", () => {
  const matches = buildRoundRobinMatches([pool]).slice(0, 2);
  const slots = [
    makeSlot("s1", "2027-03-01", "17:00:00", "18:00:00"),
    makeSlot("s2", "2027-03-01", "20:00:00", "21:00:00"),
  ];
  const options = {
    matches,
    slots,
    availability: availabilityFor(pool.teamIds, slots),
    minimumRestMinutes: 60,
    iterations: 3,
    repairUnscheduled: true,
  };
  const proposal = generatePlanningProposal(options);
  assert.equal(proposal.assignments.length, 1);
  const invalid = [
    { matchId: matches[0].id, slotId: slots[0].id },
    { matchId: matches[1].id, slotId: slots[1].id },
  ];
  assert.equal(
    validatePlanning({ ...options, assignments: invalid }).valid,
    false,
  );
  const check = createPlanningEditCheck({
    ...options,
    assignments: invalid.slice(0, 1),
  });
  assert.equal(check(new Set(), invalid.slice(1)), false);
});

test("une partie par semaine est préférée mais pas imposée", () => {
  const matches = buildRoundRobinMatches([pool]).slice(0, 2);
  const slots = [
    makeSlot("s1", "2027-03-01", "18:00:00", "19:00:00"),
    makeSlot("s2", "2027-03-02", "18:00:00", "19:00:00"),
    makeSlot("s3", "2027-03-08", "18:00:00", "19:00:00"),
  ];
  const options = {
    matches,
    slots,
    availability: [
      ...availabilityFor(["a"], slots),
      ...availabilityFor(["b"], slots.slice(0, 1)),
      ...availabilityFor(["c"], slots.slice(1)),
    ],
    iterations: 1,
    random: () => 0.5,
  };
  const spread = generatePlanningProposal(options);
  assert.equal(spread.assignments.length, 2);
  assert.equal(spread.quality.weeklyExcess, 0);
  assert.equal(
    spread.assignments.find((entry) => entry.matchId === matches[1].id)?.slotId,
    "s3",
  );
  const fallback = generatePlanningProposal({
    ...options,
    slots: slots.slice(0, 2),
  });
  assert.equal(fallback.assignments.length, 2);
  assert.equal(fallback.quality.weeklyExcess, 1);
  assert.equal(planningWeekKey("2027-01-03"), planningWeekKey("2026-12-28"));
  assert.notEqual(planningWeekKey("2027-01-03"), planningWeekKey("2027-01-04"));
});

test("la recherche stricte distingue une exception inévitable d'un échec de recherche", () => {
  const matches = buildRoundRobinMatches([pool]).slice(0, 2);
  const slots = [
    makeSlot("s1", "2027-03-01", "18:00:00", "19:00:00"),
    makeSlot("s2", "2027-03-02", "18:00:00", "19:00:00"),
    makeSlot("s3", "2027-03-08", "18:00:00", "19:00:00"),
  ];
  const options = {
    matches,
    slots,
    availability: [
      ...availabilityFor(["a"], slots),
      ...availabilityFor(["b"], slots.slice(0, 1)),
      ...availabilityFor(["c"], slots.slice(1)),
    ],
    iterations: 3,
    repairUnscheduled: true,
    random: () => 0.5,
  };
  const full = generatePlanningProposal(options);
  assert.equal(full.weeklySearch.strictScheduled, 2);
  assert.deepEqual(full.weeklySearch.unavoidableTeamIds, []);
  const impossible = generatePlanningProposal({
    ...options,
    slots: slots.slice(0, 2),
  });
  assert.equal(impossible.assignments.length, 2);
  assert.equal(impossible.weeklySearch.strictScheduled, 1);
  assert.deepEqual(impossible.weeklySearch.unavoidableTeamIds, ["a"]);
  assert.equal(impossible.quality.weeklyExcess, 1);
});

test("une chaîne de déplacements trouve une semaine libre sans perdre de parties", () => {
  const matches = [
    { id: "ab", teamAId: "a", teamBId: "b" },
    { id: "ac", teamAId: "a", teamBId: "c" },
    { id: "de", teamAId: "d", teamBId: "e" },
    { id: "fg", teamAId: "f", teamBId: "g" },
  ].map((match, displayOrder) => ({
    ...match,
    displayOrder,
    poolId: "p",
    seriesId: "s",
  }));
  const slots = [
    makeSlot("s1", "2027-03-01", "18:00:00", "19:00:00"),
    makeSlot("s2", "2027-03-02", "18:00:00", "19:00:00"),
    makeSlot("s3", "2027-03-08", "18:00:00", "19:00:00"),
    makeSlot("s4", "2027-03-15", "18:00:00", "19:00:00"),
    makeSlot("s5", "2027-03-22", "18:00:00", "19:00:00"),
  ];
  const options = {
    matches,
    slots,
    availability: [
      ...availabilityFor(["a"], slots),
      ...availabilityFor(["b"], [slots[0]]),
      ...availabilityFor(["c"], [slots[1], slots[2]]),
      ...availabilityFor(["d", "e"], [slots[2], slots[3]]),
      ...availabilityFor(["f", "g"], [slots[3], slots[4]]),
    ],
    iterations: 1,
    repairUnscheduled: true,
    random: () => 0.5,
  };
  const result = generatePlanningProposal(options);
  assert.equal(result.assignments.length, 4);
  assert.equal(result.quality.weeklyExcess, 0);
  assert.equal(result.weeklySearch.strictScheduled, 4);
  assert.equal(
    validatePlanning({ ...options, assignments: result.assignments }).valid,
    true,
  );
});

test("la priorité hebdomadaire stricte corrige un planning complet mais déséquilibré", () => {
  const matches = buildRoundRobinMatches([pool]).slice(0, 2);
  const slots = [
    makeSlot("s1", "2027-03-01", "18:00:00", "19:00:00"),
    makeSlot("s2", "2027-03-02", "18:00:00", "19:00:00"),
    makeSlot("s3", "2027-03-03", "18:00:00", "19:00:00"),
    makeSlot("s4", "2027-03-04", "18:00:00", "19:00:00"),
    makeSlot("s5", "2027-03-08", "18:00:00", "19:00:00"),
  ];
  const options = {
    matches,
    slots,
    availability: [
      ...availabilityFor(["a"], slots),
      ...availabilityFor(["b"], slots.slice(0, 3)),
      ...availabilityFor(["c"], slots.slice(3)),
    ],
    iterations: 1,
    repairUnscheduled: true,
    random: () => 0.5,
    optimizeLateHours: false,
  };
  const previous = generatePlanningProposal({
    ...options,
    optimizeWeeklyRhythm: false,
  });
  const next = generatePlanningProposal(options);
  assert.equal(previous.assignments.length, 2);
  assert.equal(previous.quality.weeklyExcess, 1);
  assert.equal(next.assignments.length, 2);
  assert.equal(next.quality.weeklyExcess, 0);
  assert.equal(next.weeklySearch.strictScheduled, 2);
  assert.equal(
    validatePlanning({ ...options, assignments: next.assignments }).valid,
    true,
  );
});

test("le moteur avance conserve un planning complet respectant le rythme et les horaires", () => {
  const match = {
    id: "m",
    teamAId: "a",
    teamBId: "b",
    poolId: "p",
    seriesId: "s",
    displayOrder: 0,
  };
  const slots = [
    makeSlot("a", "2026-09-01", "18:00", "19:00"),
    makeSlot("b", "2026-09-02", "18:00", "19:00"),
  ];
  const incumbent = [{ matchId: "m", slotId: "b" }];
  const options = {
    matches: [match],
    slots,
    availability: availabilityFor(["a", "b"], slots),
    incumbent,
    iterations: 1,
  };
  assert.deepEqual(
    generateAdvancedPlanningProposal(options).assignments,
    incumbent,
  );
  assert.equal(
    generateAdvancedPlanningProposal({
      ...options,
      incumbent: [{ matchId: "m", slotId: "invalid" }],
    }).assignments.length,
    1,
  );
});

test("le planning enregistré se déverrouille après confirmation sans ouvrir les poules", async () => {
  const page = await readFile(
    new URL(
      "../src/features/admin/tournaments/pages/AdminTournamentPlanningPage.tsx",
      import.meta.url,
    ),
    "utf8",
  );
  const migration = await readFile(
    new URL(
      "../supabase/migrations/20261222132115_admin_unlock_tournament_planning.sql",
      import.meta.url,
    ),
    "utf8",
  );
  assert.match(page, /Déverrouiller le planning/);
  assert.match(page, /window\.confirm/);
  assert.match(page, /adminTournamentPlanningService\.unlock/);
  assert.match(migration, /status = 'pools_validated'/);
  assert.match(migration, /previous_planning/);
  assert.doesNotMatch(migration, /delete from public\.tournament_pools\b/i);
  assert.doesNotMatch(migration, /delete from public\.tournament_matches\b/i);
});
