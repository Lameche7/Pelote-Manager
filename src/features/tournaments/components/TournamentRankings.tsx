import { useState } from "react";
import type {
  TournamentGeneralRankingTeam,
  TournamentGeneralRankings,
} from "@/features/tournaments/services/tournamentGeneralRankingService";
import type { TournamentRankings as TournamentRankingsPayload } from "@/features/tournaments/services/tournamentRankingService";
import "./TournamentRankings.css";

type Props = {
  rankings: TournamentRankingsPayload;
  generalRankings?: TournamentGeneralRankings | null;
  compact?: boolean;
  adminView?: boolean;
  qualifiedTeamIds?: ReadonlySet<string>;
};

const numberFormatter = new Intl.NumberFormat("fr-FR", {
  minimumFractionDigits: 0,
  maximumFractionDigits: 3,
});

const generalValueLabel = (
  team: TournamentGeneralRankingTeam,
  rankings: TournamentGeneralRankings,
) =>
  rankings.rankingMode === "points_per_match"
    ? numberFormatter.format(team.rankingValue)
    : String(team.rankingPoints);

const generalGoalAverageLabel = (
  team: TournamentGeneralRankingTeam,
  rankings: TournamentGeneralRankings,
) =>
  rankings.goalAverageMode === "point_difference_per_match"
    ? numberFormatter.format(team.goalAverageValue)
    : String(team.pointDifference);

export function TournamentRankings({
  rankings,
  generalRankings = null,
  compact = false,
  adminView = false,
  qualifiedTeamIds,
}: Props) {
  const [selectedSeries, setSelectedSeries] = useState("");
  const [rankingView, setRankingView] = useState<"all" | "general" | "pools">(
    "all",
  );
  const filteredSeries = rankings.series.filter(
    (series) => !adminView || !selectedSeries || series.id === selectedSeries,
  );
  const generalRankingTitle =
    generalRankings?.rankingMode === "points_per_match"
      ? "Pts / partie"
      : "Points classement";
  const generalGoalAverageTitle =
    generalRankings?.goalAverageMode === "point_difference_per_match"
      ? "Diff. / partie"
      : "Différence";

  return (
    <section
      className={`tournament-rankings${compact ? " tournament-rankings--compact" : ""}${adminView ? " tournament-rankings--admin" : ""}`}
    >
      <div className="tournament-rankings__heading">
        <div>
          <p>{adminView ? "Suivi sportif" : "Ranking Engine"}</p>
          <h2>Classements du tournoi</h2>
        </div>
        <span>Résultats validés uniquement</span>
      </div>

      {adminView && (
        <div className="ranking-admin-filters">
          <label>
            Série
            <select
              value={selectedSeries}
              onChange={(event) => setSelectedSeries(event.target.value)}
            >
              <option value="">Toutes les séries</option>
              {rankings.series.map((series) => (
                <option key={series.id} value={series.id}>
                  {series.name}
                </option>
              ))}
            </select>
          </label>
          <div className="ranking-admin-views" aria-label="Type de classement">
            {(
              [
                ["all", "Tous"],
                ["pools", "Par poule"],
                ["general", "Général"],
              ] as const
            ).map(([id, label]) => (
              <button
                key={id}
                type="button"
                disabled={id === "general" && !generalRankings}
                aria-pressed={rankingView === id}
                onClick={() => setRankingView(id)}
              >
                {label}
              </button>
            ))}
          </div>
          {!generalRankings && (
            <small>Classement général non disponible dans cette vue.</small>
          )}
        </div>
      )}
      {rankings.series.length === 0 ? (
        <p className="tournament-rankings__empty">Aucune poule publiée.</p>
      ) : (
        <div className="tournament-rankings__series">
          {filteredSeries.map((series) => {
            const generalSeries = generalRankings?.series.find(
              (item) => item.id === series.id,
            );

            return (
              <section className="tournament-ranking-series" key={series.id}>
                <h3>{series.name}</h3>
                {adminView &&
                  (() => {
                    const total = series.pools.reduce(
                      (sum, pool) => sum + pool.totalMatches,
                      0,
                    );
                    const validated = series.pools.reduce(
                      (sum, pool) => sum + pool.validatedMatches,
                      0,
                    );
                    return (
                      <div className="ranking-admin-progress">
                        <progress
                          value={validated}
                          max={Math.max(total, 1)}
                          aria-label={`Résultats validés — ${series.name}`}
                        />
                        <span>
                          {validated}/{total} résultats ·{" "}
                          {total > 0 && validated === total
                            ? "Poules terminées"
                            : "Classement provisoire"}
                        </span>
                        {generalSeries?.cutoffTie && (
                          <strong>Égalité au seuil de qualification</strong>
                        )}
                      </div>
                    );
                  })()}
                <div className="tournament-ranking-series__pools">
                  {generalSeries &&
                    generalRankings &&
                    (!adminView || rankingView !== "pools") && (
                      <article className="tournament-ranking-pool">
                        <header>
                          <strong>Classement général</strong>
                          <span>
                            {generalSeries.validatedMatches}/
                            {generalSeries.totalMatches} résultat
                            {generalSeries.totalMatches > 1 ? "s" : ""} validé
                            {generalSeries.validatedMatches > 1 ? "s" : ""}
                          </span>
                        </header>
                        <div className="tournament-ranking-pool__scroll">
                          <table>
                            <thead>
                              <tr>
                                <th scope="col">Cl.</th>
                                <th scope="col">Équipe</th>
                                <th scope="col">Poule</th>
                                <th scope="col">MJ</th>
                                <th scope="col">G</th>
                                <th scope="col">P</th>
                                <th scope="col">{generalRankingTitle}</th>
                                <th scope="col">{generalGoalAverageTitle}</th>
                                <th scope="col">Pour</th>
                                <th scope="col">Contre</th>
                              </tr>
                            </thead>
                            <tbody>
                              {generalSeries.teams.map((team) => (
                                <tr
                                  key={team.teamId}
                                  data-qualification={
                                    adminView
                                      ? qualifiedTeamIds?.has(team.teamId)
                                        ? "qualified"
                                        : team.qualificationStatus
                                      : undefined
                                  }
                                >
                                  <td>
                                    <strong>{team.position}</strong>
                                    {team.isTied && (
                                      <span
                                        className="tournament-ranking-tie"
                                        title="Égalité absolue après tous les critères sportifs"
                                      >
                                        =
                                      </span>
                                    )}
                                  </td>
                                  <th scope="row">
                                    {team.teamLabel}
                                    {adminView &&
                                      (qualifiedTeamIds?.has(team.teamId) ? (
                                        <small className="ranking-qualification">
                                          Qualifié dans le tableau simulé
                                        </small>
                                      ) : team.qualificationStatus ===
                                        "provisional_qualifier" ? (
                                        <small className="ranking-qualification">
                                          Place qualificative provisoire
                                        </small>
                                      ) : team.qualificationStatus ===
                                        "cutoff_tie" ? (
                                        <small className="ranking-qualification">
                                          Qualification indécise
                                        </small>
                                      ) : null)}
                                  </th>
                                  <td>{team.poolNumber}</td>
                                  <td>{team.matchesPlayed}</td>
                                  <td>{team.wins}</td>
                                  <td>{team.losses}</td>
                                  <td>
                                    {generalValueLabel(team, generalRankings)}
                                  </td>
                                  <td>
                                    {generalGoalAverageLabel(
                                      team,
                                      generalRankings,
                                    )}
                                  </td>
                                  <td>{team.pointsFor}</td>
                                  <td>{team.pointsAgainst}</td>
                                </tr>
                              ))}
                            </tbody>
                          </table>
                        </div>
                      </article>
                    )}

                  {(!adminView || rankingView !== "general") &&
                    series.pools.map((pool) => (
                      <article
                        className="tournament-ranking-pool"
                        key={pool.id}
                      >
                        <header>
                          <strong>Poule {pool.number}</strong>
                          <span>
                            {pool.validatedMatches}/{pool.totalMatches} résultat
                            {pool.totalMatches > 1 ? "s" : ""} validé
                            {pool.validatedMatches > 1 ? "s" : ""}
                          </span>
                        </header>
                        <div className="tournament-ranking-pool__scroll">
                          <table>
                            <thead>
                              <tr>
                                <th scope="col">Cl.</th>
                                <th scope="col">Équipe</th>
                                <th scope="col">MJ</th>
                                <th scope="col">G</th>
                                <th scope="col">P</th>
                                <th scope="col">Pts totaux</th>
                                <th scope="col">Diff. totale</th>
                                <th
                                  scope="col"
                                  title="Victoires entre équipes encore à égalité"
                                >
                                  CD
                                </th>
                                <th scope="col">Pour / partie</th>
                                <th scope="col">% G</th>
                                <th scope="col">Pour</th>
                                <th scope="col">Contre</th>
                              </tr>
                            </thead>
                            <tbody>
                              {pool.teams.map((team) => (
                                <tr key={team.teamId}>
                                  <td>
                                    <strong>{team.position}</strong>
                                    {team.isTied && (
                                      <span
                                        className="tournament-ranking-tie"
                                        title="Égalité absolue après tous les critères sportifs"
                                      >
                                        =
                                      </span>
                                    )}
                                  </td>
                                  <th scope="row">{team.teamLabel}</th>
                                  <td>{team.matchesPlayed}</td>
                                  <td>{team.wins}</td>
                                  <td>{team.losses}</td>
                                  <td>{team.rankingPoints}</td>
                                  <td>{team.pointDifference}</td>
                                  <td>{team.headToHeadWins}</td>
                                  <td>
                                    {numberFormatter.format(
                                      team.pointsForPerMatch,
                                    )}
                                  </td>
                                  <td>
                                    {numberFormatter.format(team.winPercentage)}{" "}
                                    %
                                  </td>
                                  <td>{team.pointsFor}</td>
                                  <td>{team.pointsAgainst}</td>
                                </tr>
                              ))}
                            </tbody>
                          </table>
                        </div>
                      </article>
                    ))}
                </div>
              </section>
            );
          })}
        </div>
      )}

      <p className="tournament-rankings__note">
        Avant le premier résultat, toutes les équipes démarrent à zéro. Ensuite,
        seuls les résultats validés dans Pelote Manager alimentent les
        classements. Départage : critère principal → goal-average →
        confrontation directe → points marqués par partie → pourcentage de
        victoires.
      </p>
    </section>
  );
}
