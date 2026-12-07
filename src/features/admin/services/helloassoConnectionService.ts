import { supabase } from "@/infrastructure/supabase/client";

export type HelloAssoConnectionStatus = {
  connected: boolean;
  compliance: "eligible" | "not_eligible" | "unknown";
  chargesEnabled: boolean;
  refundsEnabled: boolean;
};

// Intentionally disabled until the partner endpoint has been reviewed and
// deployed. Existing payment methods never call this client.
const partnerAvailable: boolean = false;

async function invoke(
  clubId: string,
  action: "begin" | "finish" | "status",
  callback?: { state: string; code: string },
): Promise<Record<string, unknown>> {
  if (!partnerAvailable) {
    throw new Error("Connexion partenaire HelloAsso indisponible.");
  }
  if (
    !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(
      clubId,
    )
  ) {
    throw new Error("Club non valide.");
  }
  const { data, error } = await supabase.functions.invoke(
    "helloasso-partner-connection",
    { body: { action, clubId, ...callback } },
  );
  if (error || !data || typeof data !== "object" || Array.isArray(data)) {
    throw new Error("Opération HelloAsso indisponible.");
  }
  return data as Record<string, unknown>;
}

function compliance(value: unknown): HelloAssoConnectionStatus["compliance"] {
  if (value !== "eligible" && value !== "not_eligible" && value !== "unknown") {
    throw new Error("Statut HelloAsso invalide.");
  }
  return value;
}

export const helloassoConnectionService = {
  available: partnerAvailable,
  async status(clubId: string): Promise<HelloAssoConnectionStatus> {
    const data = await invoke(clubId, "status");
    if (
      typeof data.connected !== "boolean" ||
      typeof data.chargesEnabled !== "boolean" ||
      typeof data.refundsEnabled !== "boolean"
    ) {
      throw new Error("Statut HelloAsso invalide.");
    }
    return {
      connected: data.connected,
      compliance: compliance(data.compliance),
      chargesEnabled: data.chargesEnabled,
      refundsEnabled: data.refundsEnabled,
    };
  },
  async begin(clubId: string): Promise<string> {
    const data = await invoke(clubId, "begin");
    if (typeof data.authorizationUrl !== "string") {
      throw new Error("Autorisation HelloAsso invalide.");
    }
    const url = new URL(data.authorizationUrl);
    if (
      url.origin !== "https://auth.helloasso.com" ||
      url.pathname !== "/authorize" ||
      url.username ||
      url.password ||
      url.hash ||
      !/^[A-Za-z0-9_-]{43}$/.test(url.searchParams.get("state") ?? "")
    ) {
      throw new Error("Destination HelloAsso non autorisée.");
    }
    return url.toString();
  },
  async finish(clubId: string, state: string, code: string) {
    if (
      !/^[A-Za-z0-9_-]{43}$/.test(state) ||
      !code.trim() ||
      code.length > 4096
    ) {
      throw new Error("Autorisation HelloAsso invalide.");
    }
    const data = await invoke(clubId, "finish", { state, code });
    return { compliance: compliance(data.compliance) };
  },
};
