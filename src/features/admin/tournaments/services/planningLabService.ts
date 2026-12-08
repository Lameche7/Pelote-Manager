import { supabase } from "@/infrastructure/supabase/client";
import { mapPlanningWorkspace } from "./adminTournamentPlanningService";
import { mapPoolWorkspace } from "./adminTournamentPoolService";
import type { PlanningLabTournament } from "@/features/tournaments/domain/planningLab";

export async function loadPlanningLabTournament(
  clubId: string,
  tournamentId: string,
) {
  const { data, error } = await supabase.rpc(
    "super_admin_get_planning_lab_workspace",
    {
      target_club_id: clubId,
      target_tournament_id: tournamentId,
    },
  );
  if (error) throw new Error(error.message);
  if (!data || typeof data !== "object") {
    throw new Error("Données de simulation indisponibles.");
  }
  const root = data as Record<string, unknown>;
  const planning = mapPlanningWorkspace(root);
  const pools = mapPoolWorkspace(root.pool_workspace);
  if (
    planning.tournament.id !== tournamentId ||
    pools.tournament.id !== tournamentId ||
    planning.tournament.status !== pools.tournament.status
  ) {
    throw new Error("Les données du tournoi sont incohérentes.");
  }
  const poolTeamIds = new Set(pools.teams.map((team) => team.id));
  const planningTeamIds = new Set(planning.teams.map((team) => team.id));
  if (
    poolTeamIds.size !== pools.teams.length ||
    planningTeamIds.size !== planning.teams.length ||
    poolTeamIds.size !== planningTeamIds.size ||
    [...poolTeamIds].some((id) => !planningTeamIds.has(id))
  ) {
    throw new Error("Les listes des équipes ne correspondent pas.");
  }
  if (!Array.isArray(root.player_identities)) {
    throw new Error("Les identités des joueurs sont indisponibles.");
  }
  const identities = new Map<string, Set<string>>();
  const unidentifiedTeams = new Set<string>();
  for (const raw of root.player_identities) {
    if (!raw || typeof raw !== "object") {
      throw new Error("Identité de joueur invalide.");
    }
    const row = raw as Record<string, unknown>;
    if (
      typeof row.team_id !== "string" ||
      !poolTeamIds.has(row.team_id) ||
      !Array.isArray(row.keys) ||
      row.keys.some((key) => typeof key !== "string" || !key)
    ) {
      throw new Error("Identité de joueur incohérente.");
    }
    const keys = identities.get(row.team_id) ?? new Set<string>();
    for (const key of row.keys) keys.add(key);
    identities.set(row.team_id, keys);
    if (row.keys.length === 0) unidentifiedTeams.add(row.team_id);
  }
  for (const teamId of poolTeamIds) {
    if (!identities.get(teamId)?.size) unidentifiedTeams.add(teamId);
  }
  const playerIdsByTeam = new Map(
    [...identities].map(([teamId, keys]) => [teamId, [...keys]]),
  );
  const input: PlanningLabTournament = {
    id: tournamentId,
    pools: {
      series: pools.series.map((series) => ({
        id: series.id,
        name: series.name,
        teams: pools.teams.filter((team) => team.seriesId === series.id),
      })),
      pairings: pools.pairings,
    },
    slots: planning.slots,
    availability: planning.availability,
    playerIdsByTeam,
    minimumRestMinutes: planning.tournament.minimumRestMinutes,
  };
  return {
    input,
    planning,
    pools,
    unidentifiedTeamCount: unidentifiedTeams.size,
  };
}
