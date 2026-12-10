import assert from "node:assert/strict";
import test from "node:test";
import {
  pendingTournamentResults,
  pendingTournamentResultsLink,
} from "../.test-dist/src/features/admin/tournaments/domain/pendingTournamentResults.js";

const pending = { status: "pending_validation" };
const validated = { status: "validated" };

test("Dashboard counts only scores awaiting validation, by tournament", () => {
  const workspaces = [
    {
      id: "a",
      name: "Trinquet",
      matches: [
        { id: "one", result: pending },
        { id: "two", result: validated },
        { id: "three", result: null },
      ],
    },
    {
      id: "b",
      name: "Mur à gauche",
      matches: [{ id: "four", result: pending }],
    },
    {
      id: "c",
      name: "Autre",
      matches: [{ id: "five", result: validated }],
    },
  ];
  assert.deepEqual(
    pendingTournamentResults(workspaces, [
      { matchId: "one", tournamentId: "a", result: pending },
      { matchId: "six", tournamentId: "a", result: pending },
      { matchId: "seven", tournamentId: "foreign", result: pending },
      { matchId: "eight", tournamentId: "b", result: validated },
    ]),
    [
      { id: "a", name: "Trinquet", count: 2 },
      { id: "b", name: "Mur à gauche", count: 1 },
    ],
  );
});

test("Validated scores no longer create dashboard actions", () => {
  assert.deepEqual(
    pendingTournamentResults(
      [
        {
          id: "a",
          name: "Trinquet",
          matches: [{ id: "one", result: validated }],
        },
      ],
      [],
    ),
    [],
  );
});

test("Results shortcuts retain the club and open the pending tournament", () => {
  assert.equal(
    pendingTournamentResultsLink("/admin/tournois/resultats", "abc"),
    "/admin/tournois/resultats?tournament=abc&view=pending",
  );
  assert.equal(
    pendingTournamentResultsLink(
      "/admin/tournois/resultats?club=morlaas",
      "def",
    ),
    "/admin/tournois/resultats?club=morlaas&tournament=def&view=pending",
  );
});
