import { supabase } from "@/infrastructure/supabase/client";

const available: boolean = false;
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export type HelloAssoRefundScope = {
  clubId: string;
  tournamentId: string;
  teamId: string;
  attemptId: string;
};

export type HelloAssoRefundSource = {
  attemptId: string;
  amountCents: number;
  environment: "sandbox";
};

export type HelloAssoRefundHistory = HelloAssoRefundSource & {
  refundId: string;
  status:
    | "requested"
    | "submitting"
    | "pending"
    | "uncertain"
    | "succeeded"
    | "failed";
};

// Separate submission gate remains off until partner MFA is validated.
const submissionAvailable: boolean = false;
export const helloassoTournamentRefundService = {
  available,
  submissionAvailable,
  async submit(
    clubId: string,
    refundId: string,
  ): Promise<"pending" | "reconcile"> {
    if (
      !available ||
      !submissionAvailable ||
      !uuid.test(clubId) ||
      !uuid.test(refundId)
    ) {
      throw new Error("Transmission indisponible.");
    }
    const { data, error } = await supabase.functions.invoke(
      "helloasso-tournament-refund-submit",
      { body: { clubId, refundId } },
    );
    if (error || (data?.status !== "pending" && data?.status !== "reconcile")) {
      throw new Error("Transmission non confirmée.");
    }
    return data.status;
  },
  async history(
    scope: Omit<HelloAssoRefundScope, "attemptId">,
  ): Promise<HelloAssoRefundHistory[]> {
    if (
      !available ||
      ![scope.clubId, scope.tournamentId, scope.teamId].every((id) =>
        uuid.test(id),
      )
    ) {
      throw new Error("Historique indisponible.");
    }
    const { data, error } = await supabase.functions.invoke(
      "helloasso-tournament-refund-history",
      { body: { ...scope } },
    );
    if (error || !Array.isArray(data?.history) || data.history.length > 100) {
      throw new Error("Historique indisponible.");
    }
    return data.history.map((row: HelloAssoRefundHistory) => {
      if (
        !row ||
        typeof row.refundId !== "string" ||
        !uuid.test(row.refundId) ||
        typeof row.attemptId !== "string" ||
        !uuid.test(row.attemptId) ||
        row.environment !== "sandbox" ||
        !Number.isSafeInteger(row.amountCents) ||
        row.amountCents <= 0 ||
        row.amountCents > 2147483647 ||
        ![
          "requested",
          "submitting",
          "pending",
          "uncertain",
          "succeeded",
          "failed",
        ].includes(row.status)
      ) {
        throw new Error("Historique invalide.");
      }
      return {
        refundId: row.refundId,
        attemptId: row.attemptId,
        amountCents: row.amountCents,
        status: row.status,
        environment: "sandbox",
      };
    });
  },
  async list(
    scope: Omit<HelloAssoRefundScope, "attemptId">,
  ): Promise<HelloAssoRefundSource[]> {
    if (
      !available ||
      ![scope.clubId, scope.tournamentId, scope.teamId].every((id) =>
        uuid.test(id),
      )
    ) {
      throw new Error("Remboursement HelloAsso indisponible.");
    }
    const { data, error } = await supabase.functions.invoke(
      "helloasso-tournament-refund-eligibility",
      {
        body: {
          clubId: scope.clubId,
          tournamentId: scope.tournamentId,
          teamId: scope.teamId,
        },
      },
    );
    if (error || !Array.isArray(data?.sources) || data.sources.length > 1) {
      throw new Error("Paiements remboursables indisponibles.");
    }
    return data.sources.map((row: HelloAssoRefundSource) => {
      if (
        !row ||
        typeof row.attemptId !== "string" ||
        !uuid.test(row.attemptId) ||
        row.environment !== "sandbox" ||
        !Number.isSafeInteger(row.amountCents) ||
        row.amountCents <= 0 ||
        row.amountCents > 2147483647
      ) {
        throw new Error("Paiement remboursable invalide.");
      }
      return {
        attemptId: row.attemptId,
        amountCents: row.amountCents,
        environment: "sandbox",
      };
    });
  },
  async prepare(
    scope: HelloAssoRefundScope,
  ): Promise<{ status: "prepared" | "reconcile"; refundId: string }> {
    if (
      !available ||
      ![scope.clubId, scope.tournamentId, scope.teamId, scope.attemptId].every(
        (id) => typeof id === "string" && uuid.test(id),
      )
    ) {
      throw new Error("Remboursement HelloAsso indisponible.");
    }
    const { data, error } = await supabase.functions.invoke(
      "helloasso-tournament-refund-prepare",
      {
        body: {
          clubId: scope.clubId,
          tournamentId: scope.tournamentId,
          teamId: scope.teamId,
          attemptId: scope.attemptId,
        },
      },
    );
    if (
      error ||
      (data?.status !== "prepared" && data?.status !== "reconcile") ||
      typeof data.refundId !== "string" ||
      !uuid.test(data.refundId)
    ) {
      throw new Error("Demande de remboursement non confirmée.");
    }
    return { status: data.status, refundId: data.refundId };
  },
};
