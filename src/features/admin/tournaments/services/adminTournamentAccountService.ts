import { supabase } from "@/infrastructure/supabase/client";
import { getSupabaseErrorMessage } from "@/infrastructure/supabase/errorMessages";

type Row = Record<string, unknown>;

const rows = (value: unknown): Row[] =>
  Array.isArray(value) ? (value as Row[]) : [];

export type TournamentAccountCandidate = {
  id: string;
  email: string;
  firstName: string;
  lastName: string;
  displayName: string;
  exactName: boolean;
  emailConfirmed: boolean;
  matchReason?: "email" | "name";
};

export type TournamentAccountAuditRow = {
  externalIdentityId: string;
  playerId: string | null;
  sharedEmail: boolean;
  needsLink: boolean;
  firstName: string;
  lastName: string;
  status: "recognized" | "pending_confirmation" | "probable" | "unmatched";
  linkedProfile: TournamentAccountCandidate | null;
  participations: Array<{
    teamId: string;
    seriesName: string;
    role: string;
    partnerName: string;
  }>;
  candidates: TournamentAccountCandidate[];
};

// prettier-ignore
const mapCandidate = (row: Row): TournamentAccountCandidate => ({
  id: String(row.id ?? ""),
  email: String(row.email ?? ""),
  firstName: String(row.firstName ?? row.first_name ?? ""),
  lastName: String(row.lastName ?? row.last_name ?? ""),
  displayName: String(row.displayName ?? row.display_name ?? ""),
  exactName: Boolean(row.exactName ?? row.exact_name),
  emailConfirmed: Boolean(row.emailConfirmed ?? row.email_confirmed),
  matchReason: (row.matchReason ?? row.match_reason) as
    | "email"
    | "name"
    | undefined,
});

const mapAuditRow = (row: Row): TournamentAccountAuditRow => ({
  externalIdentityId: String(row.externalIdentityId ?? ""),
  playerId: row.playerId ? String(row.playerId) : null,
  sharedEmail: Boolean(row.sharedEmail),
  needsLink: Boolean(row.needsLink),
  firstName: String(row.firstName ?? ""),
  lastName: String(row.lastName ?? ""),
  status: row.status as TournamentAccountAuditRow["status"],
  linkedProfile:
    row.linkedProfile && typeof row.linkedProfile === "object"
      ? mapCandidate(row.linkedProfile as Row)
      : null,
  participations: rows(row.participations).map((item) => ({
    teamId: String(item.teamId ?? ""),
    seriesName: String(item.seriesName ?? ""),
    role: String(item.role ?? ""),
    partnerName: String(item.partnerName ?? ""),
  })),
  candidates: rows(row.candidates).map(mapCandidate),
});

export type TournamentAccountCoverage = {
  totalTeams: number;
  coveredTeams: number;
  totalParticipations: number;
  coveredParticipations: number;
  needsLink: number;
};

export const adminTournamentAccountService = {
  async list(
    tournamentId: string,
    clubId?: string,
  ): Promise<{
    items: TournamentAccountAuditRow[];
    coverage: TournamentAccountCoverage;
  }> {
    const { data, error } = await supabase.rpc(
      "admin_list_tournament_account_audit_v3",
      {
        target_tournament_id: tournamentId,
        ...(clubId ? { target_club_id: clubId } : {}),
      },
    );
    if (error) {
      throw new Error(
        getSupabaseErrorMessage(
          error,
          "Impossible de contrôler les comptes du tournoi.",
        ),
      );
    }
    const payload = data as {
      items: unknown;
      coverage: TournamentAccountCoverage;
    } | null;
    if (!payload?.coverage || !Array.isArray(payload.items)) {
      throw new Error("Indicateurs de couverture indisponibles.");
    }
    return {
      items: rows(payload.items).map(mapAuditRow),
      coverage: payload.coverage,
    };
  },

  async searchCandidates(
    externalIdentityId: string,
    searchTerm = "",
    scope?: { clubId: string; tournamentId: string },
  ): Promise<TournamentAccountCandidate[]> {
    const { data, error } = await supabase.rpc(
      scope
        ? "admin_search_tournament_account_candidates_for_club"
        : "admin_search_tournament_account_candidates",
      {
        target_external_identity_id: externalIdentityId,
        search_term: searchTerm,
        ...(scope
          ? {
              target_club_id: scope.clubId,
              target_tournament_id: scope.tournamentId,
            }
          : {}),
      },
    );
    if (error) {
      throw new Error(
        getSupabaseErrorMessage(error, "Impossible de rechercher les comptes."),
      );
    }
    return rows(data).map(mapCandidate);
  },

  async searchNativeCandidates(
    playerId: string,
    tournamentId: string,
    searchTerm = "",
    clubId?: string,
  ): Promise<TournamentAccountCandidate[]> {
    const { data, error } = await supabase.rpc(
      "admin_search_native_tournament_account_candidates",
      {
        target_tournament_id: tournamentId,
        target_player_id: playerId,
        target_club_id: clubId ?? null,
        search_term: searchTerm,
      },
    );
    if (error) {
      throw new Error(
        getSupabaseErrorMessage(error, "Impossible de rechercher les comptes."),
      );
    }
    return rows(data).map(mapCandidate);
  },

  async linkNative(
    playerId: string,
    tournamentId: string,
    profileId: string,
    clubId?: string,
  ): Promise<void> {
    const { error } = await supabase.rpc(
      "admin_link_native_tournament_account",
      {
        target_tournament_id: tournamentId,
        target_player_id: playerId,
        target_profile_id: profileId,
        target_club_id: clubId ?? null,
      },
    );
    if (error) {
      throw new Error(
        getSupabaseErrorMessage(error, "Impossible de rattacher ce compte."),
      );
    }
  },

  async link(
    externalIdentityId: string,
    profileId: string,
    scope?: { clubId: string; tournamentId: string },
  ): Promise<void> {
    const { error } = await supabase.rpc(
      scope
        ? "admin_link_tournament_account_for_club"
        : "admin_link_tournament_account",
      {
        target_external_identity_id: externalIdentityId,
        target_profile_id: profileId,
        ...(scope
          ? {
              target_club_id: scope.clubId,
              target_tournament_id: scope.tournamentId,
            }
          : {}),
      },
    );
    if (error) {
      throw new Error(
        getSupabaseErrorMessage(error, "Impossible de rattacher ce compte."),
      );
    }
  },
};
