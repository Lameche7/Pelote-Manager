import { useEffect, useState } from "react";
import { createPlatformTournamentAdminService } from "../services/tournamentAdminService";
import type { TournamentSummary } from "../services/tournamentAdminService";
import { loadPlanningLabTournament } from "../services/planningLabService";
import { simulatePlanningLab } from "@/features/tournaments/domain/planningLab";
import {
  buildClubAffiliationMap,
  displayPoolClubName,
  getPoolClubMetric,
} from "@/features/tournaments/domain/poolEngine";

type Snapshot = Awaited<ReturnType<typeof loadPlanningLabTournament>>;
type Simulation = ReturnType<typeof simulatePlanningLab>;

const eligibleStatuses = new Set([
  "registrations_open",
  "registrations_closed",
  "pools_generated",
  "pools_validated",
  "planning_generated",
]);

export function SuperAdminPlanningLabPage({
  clubId,
  ensureAuthorization,
  leaseRevision,
}: {
  clubId: string;
  ensureAuthorization: () => Promise<void>;
  leaseRevision: number;
}) {
  const [tournaments, setTournaments] = useState<TournamentSummary[]>([]);
  const [selected, setSelected] = useState<string[]>([]);
  const [snapshots, setSnapshots] = useState<Snapshot[]>([]);
  const [result, setResult] = useState<Simulation | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  useEffect(() => {
    let active = true;
    createPlatformTournamentAdminService(clubId)
      .list()
      .then((items) => {
        if (active) {
          setError("");
          setTournaments(
            items.filter((item) => eligibleStatuses.has(item.status)),
          );
        }
      })
      .catch((reason: unknown) => {
        if (active)
          setError(
            reason instanceof Error
              ? `Impossible de charger les tournois : ${reason.message}`
              : "Impossible de charger les tournois.",
          );
      });
    return () => {
      active = false;
    };
  }, [clubId, leaseRevision]);

  const reset = () => {
    setSnapshots([]);
    setResult(null);
    setError("");
  };

  const run = async () => {
    if (busy || selected.length === 0) return;
    reset();
    setBusy(true);
    try {
      await ensureAuthorization();
      const loaded = await Promise.all(
        selected.map((id) => loadPlanningLabTournament(clubId, id)),
      );
      const simulation = simulatePlanningLab(loaded.map((item) => item.input));
      setSnapshots(loaded);
      setResult(simulation);
    } catch (reason) {
      setError(
        reason instanceof Error ? reason.message : "Simulation impossible.",
      );
    } finally {
      setBusy(false);
    }
  };

  const teamLabels = new Map(
    snapshots.flatMap((item) =>
      item.planning.teams.map((team) => [team.id, team.label] as const),
    ),
  );
  const poolTeams = snapshots.flatMap((item) => item.pools.teams);
  const poolTeamById = new Map(poolTeams.map((team) => [team.id, team]));
  const affiliations = buildClubAffiliationMap(poolTeams);
  const slotById = new Map(result?.slots.map((slot) => [slot.id, slot]));
  const assignmentByMatch = new Map(
    result?.proposal.assignments.map((entry) => [entry.matchId, entry.slotId]),
  );
  const unidentified = snapshots.reduce(
    (sum, item) => sum + item.unidentifiedTeamCount,
    0,
  );
  const pending = snapshots.reduce(
    (sum, item) => sum + item.pools.tournament.pendingCount,
    0,
  );

  return (
    <section className="admin-page">
      <header className="admin-page__header">
        <div>
          <p className="admin-page__eyebrow">Super Admin · Simulation</p>
          <h1>Laboratoire de planification</h1>
          <p>
            Les simulations sont temporaires. Aucun tournoi officiel, paiement
            ou calendrier public ne sera modifié.
          </p>
        </div>
      </header>
      {error && <p role="alert">{error}</p>}
      <div className="admin-card">
        <fieldset disabled={busy}>
          <legend>Tournois à simuler ensemble</legend>
          {tournaments.map((tournament) => (
            <p key={tournament.id}>
              <label>
                <input
                  type="checkbox"
                  checked={selected.includes(tournament.id)}
                  onChange={(event) => {
                    reset();
                    setSelected((current) =>
                      event.target.checked
                        ? [...current, tournament.id]
                        : current.filter((id) => id !== tournament.id),
                    );
                  }}
                />{" "}
                {tournament.name}
              </label>
            </p>
          ))}
        </fieldset>
        <button
          type="button"
          disabled={busy || selected.length === 0}
          onClick={() => void run()}
        >
          {busy ? "Simulation en cours…" : "Lancer la simulation"}
        </button>{" "}
        <button type="button" disabled={busy} onClick={reset}>
          Réinitialiser la simulation
        </button>
      </div>
      {result && (
        <div className="admin-card">
          <h2>Résultat expérimental</h2>
          <p>
            {result.proposal.quality.scheduledMatches} /{" "}
            {result.proposal.quality.totalMatches} parties placées ·{" "}
            {result.proposal.quality.completionRate} %
          </p>
          {unidentified > 0 && (
            <p role="alert">
              {unidentified} équipe(s) avec des identités incomplètes :
              l’absence de conflit entre joueurs ne peut pas être garantie.
            </p>
          )}
          {pending > 0 && (
            <p role="status">
              {pending} équipe(s) en attente exclues de la simulation.
            </p>
          )}
          {snapshots.map((snapshot) => (
            <section key={snapshot.input.id}>
              <h3>{snapshot.planning.tournament.name}</h3>
              {(result.poolsByTournament.get(snapshot.input.id) ?? []).map(
                (pool) => (
                  <div key={pool.key}>
                    <h4>
                      {
                        snapshot.pools.series.find(
                          (series) => series.id === pool.seriesId,
                        )?.name
                      }{" "}
                      — Poule {pool.displayOrder + 1}
                    </h4>
                    <p>
                      {
                        getPoolClubMetric(pool, affiliations)
                          .representedClubCount
                      }{" "}
                      club(s) représenté(s) ·{" "}
                      {getPoolClubMetric(pool, affiliations).duplicatePairCount}{" "}
                      paire(s) d’équipes partageant un club (cumul par club)
                    </p>
                    <ul>
                      {pool.teams.map((team) => (
                        <li key={team.teamId}>
                          {poolTeamById
                            .get(team.teamId)
                            ?.players.map((player, index) => (
                              <span key={index}>
                                {index > 0 ? " / " : ""}
                                {player.firstName} {player.lastName} (
                                {displayPoolClubName(player.clubName) ||
                                  "Sans club renseigné"}
                                )
                              </span>
                            )) ?? teamLabels.get(team.teamId)}
                        </li>
                      ))}
                    </ul>
                    <ul>
                      {result.matches
                        .filter(
                          (match) =>
                            match.poolId ===
                            JSON.stringify([snapshot.input.id, pool.key]),
                        )
                        .map((match) => {
                          const slot = slotById.get(
                            assignmentByMatch.get(match.id) ?? "",
                          );
                          return (
                            <li key={match.id}>
                              {teamLabels.get(match.teamAId)} /{" "}
                              {teamLabels.get(match.teamBId)} —{" "}
                              {slot
                                ? [
                                    slot.date,
                                    slot.startsAt.slice(0, 5),
                                    slot.resourceName,
                                  ].join(" · ")
                                : "À programmer"}
                            </li>
                          );
                        })}
                    </ul>
                  </div>
                ),
              )}
            </section>
          ))}
        </div>
      )}
    </section>
  );
}
