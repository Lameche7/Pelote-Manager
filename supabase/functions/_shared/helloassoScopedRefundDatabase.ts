// Experimental owner-only adapter. No grants, live connection or provider call.
import type { PrivateQuery } from "./helloassoPrivateDatabase.js";

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function createHelloAssoScopedRefundDatabase(query: PrivateQuery) {
  async function prepare(
    actorId: string,
    clubId: string,
    tournamentId: string,
    teamId: string,
    attemptId: string,
  ): Promise<unknown> {
    const ids = [actorId, clubId, tournamentId, teamId, attemptId];
    if (!ids.every((id) => typeof id === "string" && uuid.test(id))) {
      throw new Error("Invalid refund scope");
    }
    try {
      const rows = await query(
        "select pilotoki_payment_private.prepare_scoped_helloasso_tournament_refund($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::text) as value",
        [...ids, "sandbox"],
      );
      if (rows.length !== 1) throw new Error("Invalid row count");
      return rows[0].value;
    } catch {
      throw new Error("Private refund preparation unavailable");
    }
  }
  async function list(
    actorId: string,
    clubId: string,
    tournamentId: string,
    teamId: string,
  ): Promise<unknown> {
    const ids = [actorId, clubId, tournamentId, teamId];
    if (!ids.every((id) => typeof id === "string" && uuid.test(id))) {
      throw new Error("Invalid refund scope");
    }
    try {
      const rows = await query(
        "select pilotoki_payment_private.list_sandbox_helloasso_refund_sources($1::uuid,$2::uuid,$3::uuid,$4::uuid) as value",
        ids,
      );
      if (rows.length !== 1) throw new Error("Invalid row count");
      return rows[0].value;
    } catch {
      throw new Error("Private refund eligibility unavailable");
    }
  }
  async function history(
    actorId: string,
    clubId: string,
    tournamentId: string,
    teamId: string,
  ): Promise<unknown> {
    const ids = [actorId, clubId, tournamentId, teamId];
    if (!ids.every((id) => typeof id === "string" && uuid.test(id))) {
      throw new Error("Invalid refund scope");
    }
    try {
      const rows = await query(
        "select pilotoki_payment_private.list_sandbox_helloasso_refund_history($1::uuid,$2::uuid,$3::uuid,$4::uuid) as value",
        ids,
      );
      if (rows.length !== 1) throw new Error("Invalid row count");
      return rows[0].value;
    } catch {
      throw new Error("Private refund history unavailable");
    }
  }
  return { prepare, list, history };
}
