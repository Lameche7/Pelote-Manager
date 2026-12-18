import assert from "node:assert/strict";
import test from "node:test";
import {
  completeTeams,
  missingNeeds,
  previewRotation,
} from "../.test-dist/src/features/volunteers/teamPlanner.js";

const needs = [
  { post: "Bar", count: 2 },
  { post: "Cuisine", count: 1 },
];
const candidates = Array.from({ length: 10 }, (_, i) => ({
  profileId: `p${i}`,
  posts: i < 3 ? ["Cuisine", "Bar"] : ["Bar"],
}));
const manual = Array.from({ length: 4 }, (_, i) => ({
  id: `m${i}`,
  name: `Équipe ${i + 1}`,
  manual: true,
  members: [{ profileId: `p${i}`, post: "Bar" }],
}));

test("4 équipes manuelles restent strictement intactes, 8 sont générées et toutes les places couvertes si possible", () => {
  const draft = { targetCount: 12, needs, teams: manual };
  const result = completeTeams(draft, candidates);
  assert.equal(result.length, 12);
  assert.deepEqual(result.slice(0, 4), manual);
  assert.equal(result.filter((t) => !t.manual).length, 8);
  for (const team of result.slice(4)) {
    assert.deepEqual(missingNeeds(team, needs), []);
    assert.equal(
      new Set(team.members.map((m) => m.profileId)).size,
      team.members.length,
    );
    for (const member of team.members)
      assert.ok(
        candidates
          .find((c) => c.profileId === member.profileId)
          .posts.includes(member.post),
      );
  }
  assert.deepEqual(
    completeTeams({ ...draft, teams: result }, candidates),
    result,
  );
});

test("les équipes manuelles incomplètes restent intactes et les besoins impossibles restent visibles", () => {
  const result = completeTeams({ targetCount: 5, needs, teams: manual }, [
    { profileId: "p0", posts: ["Bar"] },
  ]);
  assert.deepEqual(result.slice(0, 4), manual);
  assert.deepEqual(missingNeeds(result[4], needs), [
    { post: "Bar", count: 1 },
    { post: "Cuisine", count: 1 },
  ]);
  assert.throws(() =>
    completeTeams({ targetCount: 3, needs, teams: manual }, candidates),
  );
});

test("la rotation utilise exclusivement les permanences reçues, dans leur ordre", () => {
  const a = {
    starts_at: "2027-01-03T18:00:00Z",
    ends_at: "2027-01-03T20:00:00Z",
    match_count: 2,
  };
  const b = {
    starts_at: "2027-01-02T18:00:00Z",
    ends_at: "2027-01-02T20:00:00Z",
    match_count: 2,
  };
  assert.deepEqual(previewRotation([a, b], manual), [
    { ...b, team: manual[0] },
    { ...a, team: manual[1] },
  ]);
  assert.deepEqual(previewRotation([], manual), []);
});

test("une personne polyvalente peut être déplacée vers un autre poste sans sacrifier la couverture", () => {
  const roles = [
    { post: "A", count: 1 },
    { post: "B", count: 1 },
    { post: "C", count: 1 },
  ];
  const choices = [
    { profileId: "a", posts: ["A", "B"] },
    { profileId: "b", posts: ["A", "C"] },
    { profileId: "c", posts: ["A", "C"] },
  ];
  const [team] = completeTeams(
    { targetCount: 1, needs: roles, teams: [] },
    choices,
  );
  assert.deepEqual(missingNeeds(team, roles), []);
});

test("la génération mixte avec disponibilités conserve le manuel et ne retient que les personnes confirmées", async () => {
  const { completeAvailableTeams, previewAvailableRotation } =
    await import("../.test-dist/src/features/volunteers/teamPlanner.js");
  const s1 = {
    starts_at: "2027-01-03T18:00:00Z",
    ends_at: "2027-01-03T20:00:00Z",
    match_count: 2,
  };
  const s2 = {
    starts_at: "2027-01-04T18:00:00Z",
    ends_at: "2027-01-04T20:00:00Z",
    match_count: 2,
  };
  const locked = {
    id: "manual",
    name: "Manuelle",
    manual: true,
    members: [{ profileId: "a", post: "Bar" }],
  };
  const volunteers = [
    { profileId: "a", posts: ["Bar"] },
    { profileId: "b", posts: ["Bar"] },
    { profileId: "c", posts: ["Bar"] },
  ];
  const responses = [
    { ...s1, profile_id: "a", available: true },
    { ...s2, profile_id: "b", available: true },
    { ...s2, profile_id: "c", available: false },
  ];
  const needs = [{ post: "Bar", count: 1 }];
  const teams = completeAvailableTeams(
    { targetCount: 2, needs, teams: [locked] },
    volunteers,
    [s1, s2],
    responses,
  );
  assert.deepEqual(teams[0], locked);
  assert.deepEqual(teams[1].members, [{ profileId: "b", post: "Bar" }]);
  assert.deepEqual(
    previewAvailableRotation([s1, s2], teams, needs, volunteers, responses).map(
      (s) => s.team?.id,
    ),
    [locked.id, teams[1].id],
  );
  assert.equal(
    previewAvailableRotation([s1], teams, needs, volunteers, [])[0].team,
    null,
  );
  assert.equal(
    previewAvailableRotation(
      [{ ...s1, ends_at: "2027-01-03T20:30:00Z" }],
      teams,
      needs,
      volunteers,
      responses,
    )[0].team,
    null,
  );
});

test("une disponibilité positive en conflit sportif ne devient jamais une mission", async () => {
  const { completeAvailableTeams, previewAvailableRotation } =
    await import("../.test-dist/src/features/volunteers/teamPlanner.js");
  const session = {
    starts_at: "2027-01-03T18:00:00Z",
    ends_at: "2027-01-03T20:00:00Z",
    match_count: 1,
  };
  const needs = [{ post: "Bar", count: 1 }];
  const candidates = [
    { profileId: "a", posts: ["Bar"] },
    { profileId: "b", posts: ["Bar"] },
  ];
  const responses = [
    { ...session, profile_id: "a", available: true, conflicts: ["tournament"] },
    { ...session, profile_id: "b", available: true, conflicts: [] },
  ];
  const teams = completeAvailableTeams(
    { targetCount: 1, needs, teams: [] },
    candidates,
    [session],
    responses,
  );
  assert.deepEqual(teams[0].members, [{ profileId: "b", post: "Bar" }]);
  assert.equal(
    previewAvailableRotation([session], teams, needs, candidates, [
      { ...responses[1], conflicts: ["refereeing"] },
    ])[0].team,
    null,
  );
});
