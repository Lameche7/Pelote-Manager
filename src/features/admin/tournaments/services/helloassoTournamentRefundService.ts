import { supabase } from "@/infrastructure/supabase/client";

const available: boolean = false;
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export type HelloAssoRefundScope = {
  clubId: string;
  tournamentId: string;
  teamId: string;
  attemptId: string;
};

// Preparation only. No provider submission endpoint is enabled.
export const helloassoTournamentRefundService = {
  available,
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
