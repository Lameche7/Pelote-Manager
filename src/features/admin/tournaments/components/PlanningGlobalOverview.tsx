import { useEffect, useMemo, useState } from "react";
import { Link } from "react-router-dom";
import {
  adminTournamentPlanningService,
  type TournamentPlanningWorkspace,
} from "../services/adminTournamentPlanningService";
import type { TournamentSummary } from "../services/tournamentAdminService";
import type { AdminTournamentResultsWorkspace } from "../services/tournamentResultsAdminService";
import type { PlanningAssignment } from "@/features/tournaments/domain/planningEngine";
import {
  PlanningOverviewCalendar,
  type OverviewMatch,
} from "./PlanningOverviewCalendar";

function provisionalRows(
  workspace: TournamentPlanningWorkspace,
  assignments: readonly PlanningAssignment[],
): OverviewMatch[] {
  const teams = new Map(workspace.teams.map((team) => [team.id, team.label]));
  const matches = new Map(workspace.matches.map((match) => [match.id, match]));
  const slots = new Map(workspace.slots.map((slot) => [slot.id, slot]));
  const series = new Map(workspace.series.map((item) => [item.id, item]));
  return assignments.flatMap((entry) => {
    const match = matches.get(entry.matchId);
    const slot = slots.get(entry.slotId);
    if (!match || !slot) return [];
    return [
      {
        id: match.id,
        tournamentId: workspace.tournament.id,
        tournamentName: workspace.tournament.name,
        date: slot.date,
        startsAt: slot.startsAt.slice(0, 5),
        endsAt: slot.endsAt.slice(0, 5),
        installation: slot.resourceName,
        series: series.get(match.seriesId)?.name ?? "Série",
        color: series.get(match.seriesId)?.color,
        teamA: teams.get(match.teamAId) ?? "Équipe A",
        teamB: teams.get(match.teamBId) ?? "Équipe B",
        state: "provisional" as const,
      },
    ];
  });
}

export function PlanningGlobalOverview({
  tournaments,
  publishedWorkspaces,
  currentWorkspace,
  currentAssignments,
  currentDirty,
  scopedClubId,
  selectedOnly,
  selectedId,
  resultsPath,
  reportsPath,
  onOpenTournament,
}: {
  tournaments: TournamentSummary[];
  publishedWorkspaces: AdminTournamentResultsWorkspace[];
  currentWorkspace: TournamentPlanningWorkspace | null;
  currentAssignments: PlanningAssignment[];
  currentDirty: boolean;
  scopedClubId?: string;
  selectedOnly: boolean;
  selectedId: string;
  resultsPath: (matchId: string) => string;
  reportsPath: (matchId: string) => string;
  onOpenTournament: (id: string) => void;
}) {
  const [other, setOther] = useState<TournamentPlanningWorkspace[]>([]);
  const [unavailable, setUnavailable] = useState<string[]>([]);
  const [loading, setLoading] = useState(true);
  const [showHistory, setShowHistory] = useState(false);
  const currentId = currentWorkspace?.tournament.id;

  useEffect(() => {
    let active = true;
    setLoading(true);
    setOther([]);
    setUnavailable([]);
    // Other tournaments are read only. Never prepare or save matches here.
    const toRead = selectedOnly
      ? []
      : tournaments.filter(
          (tournament) =>
            tournament.id !== currentId &&
            tournament.status === "planning_generated",
        );
    Promise.allSettled(
      toRead.map((tournament) =>
        adminTournamentPlanningService.get(tournament.id, scopedClubId),
      ),
    ).then((entries) => {
      if (!active) return;
      setOther(
        entries.flatMap((entry) =>
          entry.status === "fulfilled" ? [entry.value] : [],
        ),
      );
      setUnavailable(
        entries.flatMap((entry, index) =>
          entry.status === "rejected" ? [toRead[index].name] : [],
        ),
      );
      setLoading(false);
    });
    return () => {
      active = false;
    };
  }, [tournaments, currentId, scopedClubId, selectedOnly]);

  const official = useMemo(
    () =>
      publishedWorkspaces.filter((item) =>
        selectedOnly
          ? item.id === selectedId
          : showHistory || !["completed", "archived"].includes(item.status),
      ),
    [publishedWorkspaces, selectedOnly, selectedId, showHistory],
  );
  const rows = useMemo(() => {
    const saved = other.flatMap((item) => provisionalRows(item, item.planning));
    const local =
      currentWorkspace &&
      (!selectedOnly || currentWorkspace.tournament.id === selectedId)
        ? provisionalRows(currentWorkspace, currentAssignments)
        : [];
    const published = official.flatMap((item) =>
      item.matches
        .filter((match) => match.playDate && match.startsAt)
        .map((match): OverviewMatch => ({
          id: match.id,
          tournamentId: item.id,
          tournamentName: item.name,
          date: match.playDate,
          startsAt: match.startsAt,
          endsAt: match.endsAt,
          installation: match.resourceName,
          series: match.seriesName,
          teamA: match.teamALabel,
          teamB: match.teamBLabel,
          state: "published",
          phase:
            match.phase === "finals"
              ? (match.finalRound ?? "Phase finale")
              : "Poules",
        })),
    );
    return [...saved, ...local, ...published].sort(
      (a, b) =>
        a.date.localeCompare(b.date) ||
        a.startsAt.localeCompare(b.startsAt) ||
        a.installation.localeCompare(b.installation),
    );
  }, [
    other,
    currentWorkspace,
    currentAssignments,
    official,
    selectedOnly,
    selectedId,
  ]);
  const notGenerated = selectedOnly
    ? []
    : tournaments.filter(
        (item) => item.id !== currentId && item.status !== "planning_generated",
      );

  return (
    <section className="admin-card planning-global">
      <header>
        <h2>{selectedOnly ? "Planning publié" : "Vue globale des tournois"}</h2>
        <p>
          Consultation uniquement. Les plannings publiés et les propositions
          sont identifiés séparément. Les disponibilités des autres
          installations ne sont pas déduites des parties affichées.
        </p>
      </header>
      {loading && (
        <p role="status">Chargement des propositions enregistrées…</p>
      )}
      {unavailable.length > 0 && (
        <p role="alert">
          Lecture impossible pour : {unavailable.join(", ")}. La vue est
          partielle.
        </p>
      )}
      {notGenerated.length > 0 && (
        <p>
          {notGenerated.map((item) => item.name).join(", ")} : aucun planning
          enregistré à afficher.
        </p>
      )}
      {currentWorkspace && currentDirty && (
        <p role="status">
          Les modifications non enregistrées de{" "}
          {currentWorkspace.tournament.name} sont affichées comme proposition.
        </p>
      )}
      <PlanningOverviewCalendar
        key={showHistory ? "history" : "active"}
        rows={rows}
        showTournamentFilter={!selectedOnly}
        extraFilters={
          !selectedOnly && (
            <label>
              <input
                type="checkbox"
                checked={showHistory}
                onChange={(event) => setShowHistory(event.target.checked)}
              />{" "}
              Inclure les tournois terminés et archivés
            </label>
          )
        }
        renderAction={(row) =>
          row.state === "published" ? (
            <div className="planning-global__match-actions">
              <Link
                to={resultsPath(row.id)}
                onClick={(event) => {
                  if (
                    currentDirty &&
                    !window.confirm(
                      "Les modifications du planning ne sont pas enregistrées. Quitter cet écran ?",
                    )
                  )
                    event.preventDefault();
                }}
              >
                Résultat
              </Link>
              <Link
                to={reportsPath(row.id)}
                onClick={(event) => {
                  if (
                    currentDirty &&
                    !window.confirm(
                      "Les modifications du planning ne sont pas enregistrées. Quitter cet écran ?",
                    )
                  )
                    event.preventDefault();
                }}
              >
                Report
              </Link>
            </div>
          ) : (
            <button
              type="button"
              onClick={() => onOpenTournament(row.tournamentId)}
            >
              Ouvrir le tournoi
            </button>
          )
        }
      />
    </section>
  );
}
