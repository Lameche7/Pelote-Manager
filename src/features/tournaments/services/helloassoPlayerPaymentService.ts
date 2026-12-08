import { supabase } from "@/infrastructure/supabase/client";

const available: boolean = false;
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export type PlayerPaymentRoute =
  { route: "helloasso"; action: "start" | "review" } | { route: "blocked" };

export type PlayerPaymentDispatch = PlayerPaymentRoute | { route: "stripe" };

export type PlayerCheckout =
  { status: "reconcile" } | { status: "redirect"; redirectUrl: string };

export type PlayerPaymentReturn = {
  environment: "sandbox";
  teamId: string;
  tournamentId: string;
  status: "confirmed" | "refunded" | "not_completed" | "pending_verification";
};

export type PlayerRecovery = {
  status: "payment_review" | "abandonment_review" | "pending_verification";
  attemptId: string;
};

export const helloassoPlayerPaymentService = {
  available,
  async review(teamId: string): Promise<PlayerRecovery> {
    if (!available || !uuid.test(teamId))
      throw new Error("Vérification indisponible.");
    const { data, error } = await supabase.functions.invoke(
      "helloasso-tournament-player-recovery",
      { body: { teamId } },
    );
    if (
      error ||
      typeof data?.attemptId !== "string" ||
      !uuid.test(data.attemptId) ||
      ![
        "payment_review",
        "abandonment_review",
        "pending_verification",
      ].includes(data.status)
    ) {
      throw new Error("Vérification indisponible.");
    }
    return { status: data.status, attemptId: data.attemptId };
  },
  async getReturn(attemptId: string): Promise<PlayerPaymentReturn> {
    if (!available || !uuid.test(attemptId))
      throw new Error("Vérification indisponible.");
    const { data, error } = await supabase.functions.invoke(
      "helloasso-tournament-return",
      { body: { attemptId } },
    );
    if (
      error ||
      data?.environment !== "sandbox" ||
      typeof data.teamId !== "string" ||
      !uuid.test(data.teamId) ||
      typeof data.tournamentId !== "string" ||
      !uuid.test(data.tournamentId) ||
      ![
        "confirmed",
        "refunded",
        "not_completed",
        "pending_verification",
      ].includes(data.status)
    ) {
      throw new Error("Vérification indisponible.");
    }
    return {
      environment: "sandbox",
      teamId: data.teamId,
      tournamentId: data.tournamentId,
      status: data.status,
    };
  },
  async dispatch(teamId: string): Promise<PlayerPaymentDispatch> {
    if (!available || !uuid.test(teamId)) return { route: "blocked" };
    const { data, error } = await supabase.functions.invoke(
      "helloasso-tournament-player-dispatch",
      { body: { teamId } },
    );
    if (error) return { route: "blocked" };
    if (data?.route === "stripe" && data.action === undefined)
      return { route: "stripe" };
    if (
      data?.route === "helloasso" &&
      (data.action === "start" || data.action === "review")
    ) {
      return { route: "helloasso", action: data.action };
    }
    return { route: "blocked" };
  },
  async resolve(teamId: string): Promise<PlayerPaymentRoute> {
    if (!available || !uuid.test(teamId)) return { route: "blocked" };
    const { data, error } = await supabase.functions.invoke(
      "helloasso-tournament-player-route",
      { body: { teamId } },
    );
    if (
      error ||
      data?.route !== "helloasso" ||
      (data.action !== "start" && data.action !== "review")
    ) {
      return { route: "blocked" };
    }
    return { route: "helloasso", action: data.action };
  },
  async checkout(teamId: string): Promise<PlayerCheckout> {
    if (!available || !uuid.test(teamId))
      throw new Error("Paiement indisponible.");
    const { data, error } = await supabase.functions.invoke(
      "helloasso-tournament-checkout",
      { body: { teamId } },
    );
    if (
      error ||
      typeof data?.attemptId !== "string" ||
      !uuid.test(data.attemptId)
    ) {
      throw new Error("Paiement non confirmé.");
    }
    if (data.status === "reconcile") return { status: "reconcile" };
    if (data.status !== "redirect" || typeof data.redirectUrl !== "string")
      throw new Error("Paiement non confirmé.");
    const url = new URL(data.redirectUrl);
    if (
      url.protocol !== "https:" ||
      (url.hostname !== "helloasso-sandbox.com" &&
        url.hostname !== "www.helloasso-sandbox.com") ||
      url.username ||
      url.password ||
      url.port
    ) {
      throw new Error("Lien de paiement invalide.");
    }
    return { status: "redirect", redirectUrl: url.href };
  },
};
