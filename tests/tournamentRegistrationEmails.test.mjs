import assert from "node:assert/strict";
import { test } from "node:test";
import { extractRegistrationEmails } from "../.test-dist/src/features/admin/tournaments/domain/tournamentRegistrationEmails.js";

const teams = [
  {
    status: "accepted",
    contactEmail: "  Contact@Example.org ",
    players: [
      { email: "Player1@example.org" },
      { email: "contact@example.org" },
    ],
  },
  {
    status: "pending",
    contactEmail: "PLAYER1@example.org",
    players: [{ email: "Player2@example.org" }, { email: "invalid" }],
  },
  {
    status: "withdrawn",
    contactEmail: "withdrawn@example.org",
    players: [{ email: null }],
  },
  {
    status: "rejected",
    players: [{ email: "rejected@example.org" }, { email: "" }],
  },
];

test("extracts unique contacts and players from active registrations", () => {
  assert.deepEqual(extractRegistrationEmails(teams, "active"), [
    "contact@example.org",
    "player1@example.org",
    "player2@example.org",
  ]);
});

test("supports accepted, pending and all statuses", () => {
  assert.deepEqual(extractRegistrationEmails(teams, "accepted"), [
    "contact@example.org",
    "player1@example.org",
  ]);
  assert.deepEqual(extractRegistrationEmails(teams, "pending"), [
    "player1@example.org",
    "player2@example.org",
  ]);
  assert.deepEqual(extractRegistrationEmails(teams, "all"), [
    "contact@example.org",
    "player1@example.org",
    "player2@example.org",
    "rejected@example.org",
    "withdrawn@example.org",
  ]);
});

test("ignores missing and malformed addresses without mutating teams", () => {
  const input = [
    {
      status: "accepted",
      contactEmail: "a@example.org; b@example.org",
      players: [
        { email: undefined },
        { email: "not-an-email" },
        { email: "A@Example.org " },
      ],
    },
  ];
  const original = structuredClone(input);
  assert.deepEqual(extractRegistrationEmails(input, "all"), ["a@example.org"]);
  assert.deepEqual(input, original);
  assert.deepEqual(extractRegistrationEmails([], "all"), []);
});
