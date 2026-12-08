// Experimental server adapter: no live database connection or public RPC.
import type { PrivateQuery } from "./helloassoPrivateDatabase.js";

type Activity = "tournament" | "licence" | "reservation";
type Provider = "stripe" | "helloasso";
type Preferences = Partial<Record<Activity, Provider>>;
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function createHelloAssoActivityPreferencesDatabase(
  query: PrivateQuery,
) {
  async function single(statement: string, parameters: readonly string[]) {
    try {
      const rows = await query(statement, parameters);
      if (rows.length !== 1) throw new Error("Invalid row count");
      return rows[0].value;
    } catch {
      throw new Error("Private payment preferences unavailable");
    }
  }

  async function read(
    actorId: string,
    clubId: string,
    environment: "sandbox" | "production",
  ): Promise<Preferences | null> {
    if (
      !uuid.test(actorId) ||
      !uuid.test(clubId) ||
      (environment !== "sandbox" && environment !== "production")
    ) {
      throw new Error("Invalid preference scope");
    }
    const value = await single(
      "select pilotoki_payment_private.get_activity_payment_preferences($1::uuid,$2::uuid,$3::text) as value",
      [actorId, clubId, environment],
    );
    if (value === null) return null;
    if (!value || typeof value !== "object" || Array.isArray(value)) {
      throw new Error("Invalid payment preferences");
    }
    const result: Preferences = {};
    for (const [activity, provider] of Object.entries(value)) {
      if (
        (activity !== "tournament" &&
          activity !== "licence" &&
          activity !== "reservation") ||
        (provider !== "stripe" && provider !== "helloasso")
      ) {
        throw new Error("Invalid payment preferences");
      }
      result[activity] = provider;
    }
    return result;
  }

  async function setSandboxTournamentHelloAsso(
    actorId: string,
    clubId: string,
  ): Promise<boolean> {
    if (!uuid.test(actorId) || !uuid.test(clubId)) {
      throw new Error("Invalid preference scope");
    }
    const value = await single(
      "select pilotoki_payment_private.set_sandbox_activity_payment_preference($1::uuid,$2::uuid,$3::text,$4::text) as value",
      [actorId, clubId, "tournament", "helloasso"],
    );
    if (typeof value !== "boolean") {
      throw new Error("Invalid preference confirmation");
    }
    return value;
  }

  async function clearSandboxTournamentHelloAsso(
    actorId: string,
    clubId: string,
  ): Promise<boolean> {
    if (!uuid.test(actorId) || !uuid.test(clubId)) {
      throw new Error("Invalid preference scope");
    }
    const value = await single(
      "select pilotoki_payment_private.clear_sandbox_tournament_helloasso_preference($1::uuid,$2::uuid) as value",
      [actorId, clubId],
    );
    if (typeof value !== "boolean") {
      throw new Error("Invalid preference confirmation");
    }
    return value;
  }

  return {
    read,
    setSandboxTournamentHelloAsso,
    clearSandboxTournamentHelloAsso,
  };
}
