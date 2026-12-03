import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

test("le nom RPC des disponibilités multiclub respecte la limite PostgreSQL", async () => {
  const service = await readFile(
    new URL(
      "../src/features/admin/tournaments/services/adminTournamentTeamService.ts",
      import.meta.url,
    ),
    "utf8",
  );
  assert.match(
    service,
    /"admin_get_tournament_dated_availability_with_finals_minimum_for"/,
  );
  assert.doesNotMatch(
    service,
    /"admin_get_tournament_dated_availability_with_finals_minimum_for_club"/,
  );
});
