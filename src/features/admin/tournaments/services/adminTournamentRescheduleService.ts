import { supabase } from "@/infrastructure/supabase/client";
import { getSupabaseErrorMessage } from "@/infrastructure/supabase/errorMessages";

type Row = Record<string, unknown>;
const rows = (value: unknown): Row[] =>
  Array.isArray(value) ? (value as Row[]) : [];
const time = (value: unknown) => String(value ?? "").slice(0, 5);

export const ADMIN_RESCHEDULE_APPLY_LABEL = "Appliquer le report";

export type AdminTournamentRescheduleApproval = {
  teamId: string;
  teamLabel: string;
  decision: "pending" | "approved" | "rejected";
  decisionSource: "app" | "offline_admin" | null;
  decisionNote: string | null;
  isRequester: boolean;
  appActorCount: number;
  pushActiveCount: number | null;
  decidedAt: string | null;
};

export type AdminTournamentRescheduleRequest = {
  id: string;
  tournamentId: string;
  tournamentName: string;
  matchId: string;
  requesterTeamId: string;
  requesterLabel: string;
  proposalKind: "free_slot" | "swap";
  status:
    "pending" | "approved" | "rejected" | "cancelled" | "stale" | "applied";
  original: {
    resourceId: string;
    playDate: string;
    startsAt: string;
    endsAt: string;
    resourceName: string;
    opponentLabel: string;
  };
  target: {
    resourceId: string;
    playDate: string;
    startsAt: string;
    endsAt: string;
    resourceName: string;
  };
  swap: null | {
    teamALabel: string;
    teamBLabel: string;
    returnPlayDate: string;
    returnStartsAt: string;
    returnEndsAt: string;
    returnResourceName: string;
  };
  approvals: AdminTournamentRescheduleApproval[];
  staleReason: string | null;
  appliedAt: string | null;
  expiresAt: string;
  createdAt: string;
};

export type AdminTournamentRescheduleApplyResult = {
  status: "applied" | "stale";
  requestId: string;
  reason: string | null;
  appliedAt: string | null;
};

const status = (value: unknown): AdminTournamentRescheduleRequest["status"] => {
  if (
    value === "approved" ||
    value === "rejected" ||
    value === "cancelled" ||
    value === "stale" ||
    value === "applied"
  ) {
    return value;
  }
  return "pending";
};

const approvalDecision = (
  value: unknown,
): AdminTournamentRescheduleApproval["decision"] =>
  value === "approved" || value === "rejected" ? value : "pending";

const approvalSource = (
  value: unknown,
): AdminTournamentRescheduleApproval["decisionSource"] => {
  if (value === "offline_admin") return "offline_admin";
  if (value === "app") return "app";
  return null;
};

const mapRequest = (row: Row): AdminTournamentRescheduleRequest => {
  const snapshot = (row.proposal_snapshot ?? {}) as Row;
  const match = (snapshot.match ?? {}) as Row;
  const proposal = (snapshot.proposal ?? {}) as Row;
  const proposalKind = row.proposal_kind === "swap" ? "swap" : "free_slot";
  return {
    id: String(row.id ?? ""),
    tournamentId: String(row.tournament_id ?? ""),
    tournamentName: String(row.tournament_name ?? ""),
    matchId: String(row.match_id ?? ""),
    requesterTeamId: String(row.requester_team_id ?? ""),
    requesterLabel: String(row.requester_label ?? "Équipe"),
    proposalKind,
    status: status(row.status),
    original: {
      resourceId: String(match.resource_id ?? ""),
      playDate: String(match.play_date ?? ""),
      startsAt: time(match.starts_at),
      endsAt: time(match.ends_at),
      resourceName: String(match.resource_name ?? ""),
      opponentLabel: String(match.opponent_label ?? "Équipe"),
    },
    target: {
      resourceId: String(proposal.resource_id ?? ""),
      playDate: String(proposal.play_date ?? ""),
      startsAt: time(proposal.starts_at),
      endsAt: time(proposal.ends_at),
      resourceName: String(proposal.resource_name ?? ""),
    },
    swap:
      proposalKind === "swap"
        ? {
            teamALabel: String(proposal.swap_team_a_label ?? "Équipe"),
            teamBLabel: String(proposal.swap_team_b_label ?? "Équipe"),
            returnPlayDate: String(proposal.swap_moves_to_play_date ?? ""),
            returnStartsAt: time(proposal.swap_moves_to_starts_at),
            returnEndsAt: time(proposal.swap_moves_to_ends_at),
            returnResourceName: String(
              proposal.swap_moves_to_resource_name ?? "",
            ),
          }
        : null,
    approvals: rows(row.approvals).map((approval) => ({
      teamId: String(approval.team_id ?? ""),
      teamLabel: String(approval.team_label ?? "Équipe"),
      decision: approvalDecision(approval.decision),
      decisionSource: approvalSource(approval.decision_source),
      decisionNote: approval.decision_note
        ? String(approval.decision_note)
        : null,
      isRequester: Boolean(approval.is_requester),
      appActorCount: Number(approval.app_actor_count ?? 0),
      pushActiveCount: null,
      decidedAt: approval.decided_at ? String(approval.decided_at) : null,
    })),
    staleReason: row.stale_reason ? String(row.stale_reason) : null,
    appliedAt: row.applied_at ? String(row.applied_at) : null,
    expiresAt: String(row.expires_at ?? ""),
    createdAt: String(row.created_at ?? ""),
  };
};

const knownErrors: Record<string, string> = {
  "Tournament reschedule offline contact note is required":
    "Indiquez comment l’accord ou le refus a été recueilli hors application.",
  "Tournament reschedule approval is not pending":
    "Cette équipe a déjà répondu à la demande.",
  "Tournament reschedule request is no longer pending":
    "Cette demande n’est plus en attente de réponse.",
  "Tournament reschedule request is not ready to apply":
    "Ce report n’est pas encore prêt à être appliqué.",
  "Tournament reschedule request still misses an approval":
    "Tous les accords doivent être réunis avant d’appliquer le report.",
  "Tournament reschedule request not found":
    "Cette demande de report n’existe plus.",
};

const fail = (error: unknown, fallback: string): never => {
  if (error && typeof error === "object" && "message" in error) {
    const message = String((error as { message?: unknown }).message ?? "");
    if (knownErrors[message]) throw new Error(knownErrors[message]);
  }
  throw new Error(getSupabaseErrorMessage(error, fallback));
};

export const adminTournamentRescheduleService = {
  async list(
    tournamentId: string | null = null,
    clubId?: string,
  ): Promise<AdminTournamentRescheduleRequest[]> {
    const { data, error } = await supabase.rpc(
      clubId
        ? "admin_list_tournament_reschedule_requests_for_club"
        : "admin_list_tournament_reschedule_requests",
      {
        target_tournament_id: tournamentId,
        ...(clubId ? { target_club_id: clubId } : {}),
      },
    );
    if (error) {
      fail(error, "Impossible de charger les demandes de report.");
    }
    const result = rows(data).map(mapRequest);
    // A notification subscription is not the same as a linked application account.
    // Keep the report usable if the optional read-only status RPC is unavailable.
    const { data: coverage, error: coverageError } = await supabase.rpc(
      clubId
        ? "admin_tournament_reschedule_push_status_for_club"
        : "admin_tournament_reschedule_push_status",
      clubId ? { target_club_id: clubId } : undefined,
    );
    if (!coverageError) {
      const byTeam = new Map(
        rows(coverage).map((item) => [
          String(item.team_id),
          Number(item.push_count ?? 0),
        ]),
      );
      for (const request of result) {
        for (const approval of request.approvals) {
          if (approval.decision === "pending" && byTeam.has(approval.teamId)) {
            approval.pushActiveCount = byTeam.get(approval.teamId) ?? 0;
          }
        }
      }
    }
    return result;
  },

  async recordOfflineDecision(
    requestId: string,
    teamId: string,
    decision: "approved" | "rejected",
    note: string,
    clubId?: string,
  ): Promise<AdminTournamentRescheduleRequest["status"]> {
    const { data, error } = await supabase.rpc(
      clubId
        ? "admin_record_tournament_reschedule_offline_decision_for_club"
        : "admin_record_tournament_reschedule_offline_decision",
      {
        ...(clubId ? { target_club_id: clubId } : {}),
        target_request_id: requestId,
        target_team_id: teamId,
        target_decision: decision,
        contact_note: note,
      },
    );
    if (error) {
      fail(
        error,
        "Impossible d’enregistrer la réponse recueillie hors application.",
      );
    }
    return status(data);
  },

  async apply(
    requestId: string,
    clubId?: string,
  ): Promise<AdminTournamentRescheduleApplyResult> {
    const { data, error } = await supabase.rpc(
      clubId
        ? "admin_apply_tournament_reschedule_request_for_club"
        : "admin_apply_tournament_reschedule_request",
      {
        target_request_id: requestId,
        ...(clubId ? { target_club_id: clubId } : {}),
      },
    );
    if (error) {
      fail(error, "Impossible d’appliquer ce report.");
    }

    const row = (data ?? {}) as Row;
    return {
      status: row.status === "applied" ? "applied" : "stale",
      requestId: String(row.request_id ?? requestId),
      reason: row.reason ? String(row.reason) : null,
      appliedAt: row.applied_at ? String(row.applied_at) : null,
    };
  },
};
