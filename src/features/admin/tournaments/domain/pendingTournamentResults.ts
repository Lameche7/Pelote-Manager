type Result = { status: string } | null;

type Workspace = {
  id: string;
  name: string;
  matches: { id: string; result: Result }[];
};

type Unprogrammed = {
  matchId: string;
  tournamentId: string;
  result: Result;
};

export function pendingTournamentResults(
  workspaces: Workspace[],
  unprogrammed: Unprogrammed[],
) {
  return workspaces
    .map((workspace) => {
      const pending = new Set(
        workspace.matches
          .filter((match) => match.result?.status === "pending_validation")
          .map((match) => match.id),
      );
      for (const match of unprogrammed) {
        if (
          match.tournamentId === workspace.id &&
          match.result?.status === "pending_validation"
        ) {
          pending.add(match.matchId);
        }
      }
      return {
        id: workspace.id,
        name: workspace.name,
        count: pending.size,
      };
    })
    .filter((item) => item.count > 0);
}

export function pendingTournamentResultsLink(
  base: string,
  tournamentId: string,
) {
  const params = new URLSearchParams({
    tournament: tournamentId,
    view: "pending",
  });
  return base + (base.includes("?") ? "&" : "?") + params.toString();
}
