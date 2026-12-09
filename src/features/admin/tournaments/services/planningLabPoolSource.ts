import type { PoolWorkspaceSource } from "../pages/AdminTournamentPoolsPage";
import type { TournamentPoolWorkspace } from "./adminTournamentPoolService";
import type { TournamentSummary } from "./tournamentAdminService";
import type { LabPublicationWorkspace } from "@/features/tournaments/domain/planningLab";
import type { PoolDraft } from "@/features/tournaments/domain/poolEngine";

// This adapter owns only memory. Never import a live service here.
export function createPlanningLabPoolSource(
  summaries: readonly TournamentSummary[],
  workspaces: readonly TournamentPoolWorkspace[],
  onChanged: (workspace: LabPublicationWorkspace) => void,
): PoolWorkspaceSource {
  const local = new Map(
    workspaces.map((workspace) => [
      workspace.tournament.id,
      {
        ...structuredClone(workspace),
        tournament: {
          ...workspace.tournament,
          status: (workspace.pools.length > 0
            ? "pools_generated"
            : "registrations_closed") as TournamentSummary["status"],
          pendingCount: 0,
        },
      },
    ]),
  );

  const requireWorkspace = (id: string) => {
    const workspace = local.get(id);
    if (!workspace) throw new Error("Tournoi absent de la simulation.");
    return workspace;
  };

  const notifyChanged = (workspace: TournamentPoolWorkspace) =>
    onChanged({
      tournamentId: workspace.tournament.id,
      name: workspace.tournament.name,
      status: workspace.tournament.status,
      pools: structuredClone(workspace.pools),
    });

  const assertComposition = (
    workspace: TournamentPoolWorkspace,
    pools: PoolDraft[],
  ) => {
    const teams = new Map(workspace.teams.map((team) => [team.id, team]));
    const series = new Set(workspace.series.map((item) => item.id));
    const assigned = new Set<string>();
    const keys = new Set<string>();
    for (const pool of pools) {
      if (
        keys.has(pool.key) ||
        !series.has(pool.seriesId) ||
        pool.teams.length < 3 ||
        pool.teams.length > 6
      ) {
        throw new Error("Composition des poules simulées invalide.");
      }
      keys.add(pool.key);
      for (const assignment of pool.teams) {
        if (
          assigned.has(assignment.teamId) ||
          teams.get(assignment.teamId)?.seriesId !== pool.seriesId
        ) {
          throw new Error("Affectation simulée incohérente.");
        }
        assigned.add(assignment.teamId);
      }
    }
    if (assigned.size !== teams.size || pools.length === 0) {
      throw new Error("Toutes les équipes acceptées doivent être affectées.");
    }
  };

  return {
    async list() {
      return summaries
        .filter((summary) => local.has(summary.id))
        .map((summary) => ({
          ...summary,
          status: requireWorkspace(summary.id).tournament.status,
        }));
    },
    async get(id) {
      return structuredClone(requireWorkspace(id));
    },
    async save(id, pools) {
      const workspace = requireWorkspace(id);
      if (
        workspace.tournament.status !== "registrations_closed" &&
        workspace.tournament.status !== "pools_generated"
      ) {
        throw new Error("Rouvrez les poules simulées avant de les modifier.");
      }
      assertComposition(workspace, pools);
      workspace.pools = structuredClone(pools);
      workspace.tournament.status = "pools_generated";
      notifyChanged(workspace);
    },
    async validate(id) {
      const workspace = requireWorkspace(id);
      if (workspace.tournament.status !== "pools_generated") {
        throw new Error("Enregistrez les poules simulées avant validation.");
      }
      assertComposition(workspace, workspace.pools);
      workspace.tournament.status = "pools_validated";
      notifyChanged(workspace);
    },
    async reopen(id) {
      const workspace = requireWorkspace(id);
      if (workspace.tournament.status !== "pools_validated") {
        throw new Error(
          "Seules les poules simulées validées sont réouvrables.",
        );
      }
      workspace.tournament.status = "pools_generated";
      notifyChanged(workspace);
    },
  };
}
