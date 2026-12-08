import { supabase } from "@/infrastructure/supabase/client";

type Activity = "tournament" | "licence" | "reservation";
type Provider = "stripe" | "helloasso";
type Snapshot = {
  environment: "sandbox" | "production";
  preferences: Partial<Record<Activity, Provider>>;
};

// Keep disabled until the reviewed partner endpoint is available.
const available: boolean = false;

async function invoke(
  clubId: string,
  action:
    | "read"
    | "setSandboxTournamentHelloAsso"
    | "clearSandboxTournamentHelloAsso",
): Promise<Record<string, unknown>> {
  if (
    !available ||
    !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(
      clubId,
    )
  ) {
    throw new Error("Configuration partenaire indisponible.");
  }
  const { data, error } = await supabase.functions.invoke(
    "helloasso-activity-preferences",
    { body: { action, clubId } },
  );
  if (error || !data || typeof data !== "object" || Array.isArray(data)) {
    throw new Error("Configuration partenaire indisponible.");
  }
  return data as Record<string, unknown>;
}

export const helloassoActivityPreferencesService = {
  available,
  async read(clubId: string): Promise<Snapshot> {
    const data = await invoke(clubId, "read");
    if (
      (data.environment !== "sandbox" && data.environment !== "production") ||
      !data.preferences ||
      typeof data.preferences !== "object" ||
      Array.isArray(data.preferences)
    ) {
      throw new Error("Configuration partenaire invalide.");
    }
    const preferences: Snapshot["preferences"] = {};
    for (const [activity, provider] of Object.entries(data.preferences)) {
      if (
        (activity !== "tournament" &&
          activity !== "licence" &&
          activity !== "reservation") ||
        (provider !== "stripe" && provider !== "helloasso")
      ) {
        throw new Error("Configuration partenaire invalide.");
      }
      preferences[activity] = provider;
    }
    return { environment: data.environment, preferences };
  },
  async clearSandboxTournamentHelloAsso(clubId: string): Promise<void> {
    const data = await invoke(clubId, "clearSandboxTournamentHelloAsso");
    if (data.saved !== true || data.environment !== "sandbox") {
      throw new Error("Désactivation non confirmée.");
    }
  },
  async setSandboxTournamentHelloAsso(clubId: string): Promise<void> {
    const data = await invoke(clubId, "setSandboxTournamentHelloAsso");
    if (data.saved !== true || data.environment !== "sandbox") {
      throw new Error("Enregistrement non confirmé.");
    }
  },
};
