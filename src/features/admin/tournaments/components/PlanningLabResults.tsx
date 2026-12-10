import {
  PlanningLabFinals,
  type LabFinalConfig,
  type LabFinalSession,
} from "./PlanningLabFinals";
import { useState, type CSSProperties } from "react";
import "../pages/AdminTournamentResultsPage.css";
import { TournamentRankings } from "@/features/tournaments/components/TournamentRankings";
import type { TournamentSportingRules } from "../services/tournamentAdminService";
import { TournamentScoreEditor } from "@/features/tournaments/components/TournamentScoreEditor";
import {
  calculateLabScore,
  generateLabScore,
  rankLabPools,
  scheduleLabFinals,
  type LabFinalAvailability,
  type simulatePlanningLab,
} from "@/features/tournaments/domain/planningLab";

type Simulation = ReturnType<typeof simulatePlanningLab>;
type Score = ReturnType<typeof calculateLabScore>;

export function PlanningLabResults({
  result,
  rulesByTournament,
  tournamentNames,
  teamLabels,
  seriesNames,
  finalConfigs,
  finalAvailability,
  finalAvailabilityError,
  view,
}: {
  result: Simulation;
  rulesByTournament: ReadonlyMap<string, TournamentSportingRules>;
  tournamentNames: ReadonlyMap<string, string>;
  teamLabels: ReadonlyMap<string, string>;
  seriesNames: ReadonlyMap<string, string>;
  finalConfigs: ReadonlyMap<string, LabFinalConfig>;
  finalAvailability: LabFinalAvailability[];
  finalAvailabilityError: string;
  view: "results" | "rankings" | "finals";
}) {
  const [scores, setScores] = useState<Record<string, Score>>({});
  const [finalSessions, setFinalSessions] = useState<
    Record<string, LabFinalSession>
  >({});
  const [finalSchedule, setFinalSchedule] = useState<ReturnType<
    typeof scheduleLabFinals
  > | null>(null);
  const [finalScheduleError, setFinalScheduleError] = useState("");
  const [editing, setEditing] = useState("");
  const [tournamentId, setTournamentId] = useState("");
  const [seriesFilter, setSeriesFilter] = useState("");
  const [resourceFilter, setResourceFilter] = useState("");
  const [search, setSearch] = useState("");
  const [scoreView, setScoreView] = useState<"remaining" | "validated" | "all">(
    "remaining",
  );
  const [error, setError] = useState("");

  const poolTournament = new Map(
    [...result.poolsByTournament].flatMap(([id, pools]) =>
      pools.map((pool) => [JSON.stringify([id, pool.key]), id] as const),
    ),
  );
  const matches = result.matches.map((match) => ({
    ...match,
    tournamentId: poolTournament.get(match.poolId) ?? "",
  }));
  const slotById = new Map(result.slots.map((slot) => [slot.id, slot]));
  const slotsByMatch = new Map(
    result.proposal.assignments.map((entry) => [
      entry.matchId,
      slotById.get(entry.slotId),
    ]),
  );
  const seriesOptions = [
    ...new Set(
      matches
        .filter((match) => !tournamentId || match.tournamentId === tournamentId)
        .map((match) => match.seriesId),
    ),
  ].sort((a, b) =>
    (seriesNames.get(a) ?? "").localeCompare(seriesNames.get(b) ?? "", "fr", {
      numeric: true,
    }),
  );
  const resourceOptions = [
    ...new Set(
      [...slotsByMatch.values()].flatMap((slot) =>
        slot ? [slot.resourceName] : [],
      ),
    ),
  ].sort();
  const palette = [
    "#2563eb",
    "#a16207",
    "#16834e",
    "#8b5cc7",
    "#d34f76",
    "#00839b",
    "#bb5c24",
    "#475569",
  ];
  const seriesColor = (id: string) =>
    palette[[...seriesNames.keys()].indexOf(id) % palette.length] ?? palette[0];
  const normalize = (value: string) =>
    value
      .normalize("NFD")
      .replace(/[\u0300-\u036f]/g, "")
      .toLocaleLowerCase("fr")
      .trim();
  const scopedMatches = matches.filter(
    (match) => !tournamentId || match.tournamentId === tournamentId,
  );
  const scopeScored = scopedMatches.filter((match) => scores[match.id]).length;
  const shown = scopedMatches
    .filter(
      (match) =>
        (!seriesFilter || match.seriesId === seriesFilter) &&
        (!resourceFilter ||
          slotsByMatch.get(match.id)?.resourceName === resourceFilter) &&
        normalize(
          `${teamLabels.get(match.teamAId) ?? ""} ${teamLabels.get(match.teamBId) ?? ""}`,
        ).includes(normalize(search)) &&
        (editing === match.id ||
          (scoreView === "validated"
            ? !!scores[match.id]
            : scoreView === "all" || !scores[match.id])),
    )
    .sort(
      (a, b) =>
        (slotsByMatch.get(a.id)?.date ?? "").localeCompare(
          slotsByMatch.get(b.id)?.date ?? "",
        ) ||
        (slotsByMatch.get(a.id)?.startsAt ?? "").localeCompare(
          slotsByMatch.get(b.id)?.startsAt ?? "",
        ),
    );
  const selectScoreView = (value: "remaining" | "validated" | "all") => {
    setScoreView(value);
    setEditing("");
  };
  const missingRules = matches.some(
    (match) => !rulesByTournament.has(match.tournamentId),
  );

  const fillMissing = () => {
    setError("");
    try {
      const next = { ...scores };
      for (const match of matches) {
        if (next[match.id]) continue;
        const rules = rulesByTournament.get(match.tournamentId);
        if (!rules) throw new Error("Règlement sportif indisponible.");
        next[match.id] = calculateLabScore(rules, generateLabScore(rules));
      }
      setScores(next);
      setFinalSessions({});
      setFinalSchedule(null);
      setFinalScheduleError("");
      setEditing("");
      selectScoreView("all");
    } catch (reason) {
      setError(
        reason instanceof Error
          ? reason.message
          : "Scores fictifs impossibles.",
      );
    }
  };

  const programFinals = () => {
    setFinalScheduleError("");
    try {
      if (
        finalAvailabilityError ||
        finalAvailability.length !== result.poolsByTournament.size
      ) {
        throw new Error("Les disponibilités de phase finale sont incomplètes.");
      }
      const brackets = [...result.poolsByTournament].flatMap(([id, pools]) =>
        [...new Set(pools.map((pool) => pool.seriesId))].flatMap((seriesId) => {
          const session = finalSessions[seriesId];
          return session ? [{ tournamentId: id, seriesId, ...session }] : [];
        }),
      );
      setFinalSchedule(
        scheduleLabFinals(
          finalAvailability,
          brackets,
          finalSchedule?.assignments ?? [],
          result,
        ),
      );
    } catch (reason) {
      setFinalScheduleError(
        reason instanceof Error
          ? reason.message
          : "Programmation fictive impossible.",
      );
    }
  };

  const finalSlotByMatch = new Map(
    finalSchedule?.assignments.flatMap((entry) => {
      const slot = finalSchedule.slots.find((item) => item.id === entry.slotId);
      return slot ? [[entry.matchId, slot] as const] : [];
    }) ?? [],
  );

  if (view === "finals") {
    return (
      <section className="admin-card planning-lab__publication">
        <h2>Phases finales simulées</h2>
        <p>
          Les tableaux et les résultats sont fictifs. Toute modification d’un
          score de poule réinitialise les tableaux finaux du laboratoire.
        </p>
        {finalAvailabilityError && <p role="alert">{finalAvailabilityError}</p>}
        {finalScheduleError && <p role="alert">{finalScheduleError}</p>}
        <button
          type="button"
          disabled={
            Boolean(finalAvailabilityError) ||
            !Object.keys(finalSessions).length
          }
          onClick={programFinals}
        >
          Programmer les parties de phase finale connues
        </button>
        {finalSchedule && (
          <p role="status">
            {finalSchedule.assignments.length} parties placées lors du dernier
            calcul · {finalSchedule.unscheduledMatchIds.length} non placées.
            Relancez le calcul lorsque les adversaires du tour suivant sont
            connus.
          </p>
        )}
        {[...result.poolsByTournament].map(([id, pools]) => {
          const rules = rulesByTournament.get(id);
          if (!rules)
            return (
              <p key={id}>Règlement indisponible : {tournamentNames.get(id)}</p>
            );
          const ranking = rankLabPools(
            pools,
            result.matches,
            scores,
            id,
            teamLabels,
            rules,
          );
          return (
            <section key={id}>
              <h3>{tournamentNames.get(id)}</h3>
              {ranking.generalSeries.map((series) => (
                <details key={series.id}>
                  <summary>
                    {seriesNames.get(series.id) ?? "Série"} ·{" "}
                    {series.validatedMatches}/{series.totalMatches} scores
                  </summary>
                  <PlanningLabFinals
                    ranking={ranking}
                    seriesId={series.id}
                    rules={rules}
                    config={finalConfigs.get(series.id)}
                    session={finalSessions[series.id]}
                    scheduledSlots={finalSlotByMatch}
                    onChange={(session) => {
                      if (!session) setFinalSchedule(null);
                      setFinalScheduleError("");
                      setFinalSessions((current) => {
                        const next = { ...current };
                        if (session) next[series.id] = session;
                        else delete next[series.id];
                        return next;
                      });
                    }}
                  />
                </details>
              ))}
            </section>
          );
        })}
      </section>
    );
  }

  if (view === "rankings") {
    return (
      <section className="admin-card planning-lab__publication">
        <h2>Classements fictifs</h2>
        <p>
          Les scores saisis dans le laboratoire sont considérés comme validés
          uniquement pour ce calcul. Les qualifications officielles ne sont pas
          modifiées.
        </p>
        <p>
          {Object.keys(scores).length} / {matches.length} scores fictifs
          enregistrés. Les classements restent provisoires tant que des scores
          manquent.
        </p>
        {[...result.poolsByTournament].map(([id, pools]) => {
          const rules = rulesByTournament.get(id);
          if (!rules)
            return (
              <p key={id}>Règlement indisponible : {tournamentNames.get(id)}</p>
            );
          const { rankedPools, generalSeries } = rankLabPools(
            pools,
            result.matches,
            scores,
            id,
            teamLabels,
            rules,
          );
          const base = {
            tournamentId: id,
            tournamentName: tournamentNames.get(id) ?? id,
            status: "simulation",
          };
          return (
            <section key={id}>
              <h3>{base.tournamentName}</h3>
              <TournamentRankings
                adminView
                qualifiedTeamIds={
                  new Set(
                    generalSeries.flatMap(
                      (series) =>
                        finalSessions[series.id]?.seeds.map(
                          (seed) => seed.teamId,
                        ) ?? [],
                    ),
                  )
                }
                rankings={{
                  ...base,
                  rankingMode: "total_points",
                  goalAverageMode: "point_difference",
                  series: generalSeries.map((series) => ({
                    id: series.id,
                    name: seriesNames.get(series.id) ?? "Série",
                    pools: rankedPools.filter(
                      (pool) => pool.seriesId === series.id,
                    ),
                  })),
                }}
                generalRankings={{
                  ...base,
                  rankingMode: rules.rankingMode,
                  goalAverageMode: rules.goalAverageMode,
                  series: generalSeries.map((series) => ({
                    ...series,
                    name: seriesNames.get(series.id) ?? "Série",
                  })),
                }}
              />
            </section>
          );
        })}
      </section>
    );
  }

  return (
    <section className="admin-card planning-lab__publication">
      <h2>Résultats simulés</h2>
      <p>
        Les scores sont fictifs, même lorsque les noms des équipes sont réels.
        Ils ne sont jamais transmis aux joueurs.
      </p>
      <div
        className="tournament-results-quick-filters"
        aria-label="Filtres rapides des résultats simulés"
      >
        {(
          [
            ["remaining", "À saisir", scopedMatches.length - scopeScored],
            ["validated", "Scores enregistrés", scopeScored],
            ["all", "Toutes les parties", scopedMatches.length],
          ] as const
        ).map(([id, label, value]) => (
          <button
            key={id}
            type="button"
            className={scoreView === id ? "is-active" : ""}
            aria-pressed={scoreView === id}
            onClick={() => selectScoreView(id)}
          >
            <strong>{value}</strong>
            <span>{label}</span>
          </button>
        ))}
      </div>
      <p role="status">
        {scopeScored} / {scopedMatches.length} scores fictifs enregistrés dans
        la sélection.
      </p>
      <progress
        aria-label="Avancement des scores fictifs"
        value={scopeScored}
        max={Math.max(scopedMatches.length, 1)}
      />
      {missingRules && (
        <p role="alert">
          Règlement indisponible pour au moins un tournoi. Les scores concernés
          sont désactivés. Rechargez la session pour réessayer.
        </p>
      )}
      {error && <p role="alert">{error}</p>}
      <div className="planning-lab__publication-filters">
        <label>
          Tournoi
          <select
            value={tournamentId}
            onChange={(event) => {
              setTournamentId(event.target.value);
              setSeriesFilter("");
              setResourceFilter("");
              setEditing("");
            }}
          >
            <option value="">Tous les tournois</option>
            {[...tournamentNames].map(([id, name]) => (
              <option key={id} value={id}>
                {name}
              </option>
            ))}
          </select>
        </label>
        <label>
          Série
          <select
            value={seriesFilter}
            onChange={(event) => {
              setSeriesFilter(event.target.value);
              setEditing("");
            }}
          >
            <option value="">Toutes les séries</option>
            {seriesOptions.map((id) => (
              <option key={id} value={id}>
                {seriesNames.get(id) ?? "Série"}
              </option>
            ))}
          </select>
        </label>
        <label>
          Installation
          <select
            value={resourceFilter}
            onChange={(event) => {
              setResourceFilter(event.target.value);
              setEditing("");
            }}
          >
            <option value="">Toutes</option>
            {resourceOptions.map((name) => (
              <option key={name}>{name}</option>
            ))}
          </select>
        </label>
        <label>
          Joueur ou équipe
          <input
            type="search"
            value={search}
            onChange={(event) => setSearch(event.target.value)}
            placeholder="Rechercher un nom…"
          />
        </label>
        <button
          type="button"
          onClick={() => {
            setSearch("");
            setSeriesFilter("");
            setResourceFilter("");
          }}
        >
          Effacer les filtres
        </button>
      </div>
      <div>
        <button
          type="button"
          disabled={
            missingRules || Object.keys(scores).length === matches.length
          }
          onClick={fillMissing}
        >
          Générer tous les scores manquants (fictifs)
        </button>{" "}
        <button
          type="button"
          disabled={Object.keys(scores).length === 0}
          onClick={() => {
            if (
              !window.confirm(
                "Effacer tous les scores fictifs de cette simulation ?",
              )
            )
              return;
            setScores({});
            setFinalSessions({});
            setFinalSchedule(null);
            setFinalScheduleError("");
            setEditing("");
            selectScoreView("remaining");
          }}
        >
          Effacer les scores fictifs
        </button>
      </div>
      <p role="status">{shown.length} rencontre(s) affichée(s).</p>
      {shown.length === 0 && (
        <p>Aucune rencontre ne correspond à la sélection.</p>
      )}
      <div className="tournament-results-list lab-result-list">
        {shown.map((match) => {
          const rules = rulesByTournament.get(match.tournamentId);
          const score = scores[match.id];
          const slot = slotsByMatch.get(match.id);
          return (
            <article
              key={match.id}
              className="admin-card lab-result-card"
              data-result-status={score ? "validated" : "missing"}
              style={
                {
                  "--result-series": seriesColor(match.seriesId),
                } as CSSProperties
              }
            >
              <small className="lab-result-card__stage">
                {tournamentNames.get(match.tournamentId)} ·{" "}
                {seriesNames.get(match.seriesId) ?? "Série"}
              </small>
              <small>
                {slot
                  ? `${slot.date} · ${slot.startsAt.slice(0, 5)} · ${slot.resourceName}`
                  : "Sans créneau"}
              </small>
              <strong>
                {teamLabels.get(match.teamAId)} /{" "}
                {teamLabels.get(match.teamBId)}
              </strong>
              <span>
                {score
                  ? score.score.sets
                      .map((set) => `${set.teamA}–${set.teamB}`)
                      .join(" · ")
                  : "À saisir"}
              </span>
              {score && (
                <small>
                  Points de classement : {score.teamARankingPoints} /{" "}
                  {score.teamBRankingPoints}
                </small>
              )}
              {editing === match.id && rules ? (
                <TournamentScoreEditor
                  rules={rules}
                  leftLabel={teamLabels.get(match.teamAId)}
                  rightLabel={teamLabels.get(match.teamBId)}
                  initialScore={score?.score}
                  submitLabel="Enregistrer le score fictif"
                  onCancel={() => setEditing("")}
                  onSubmit={(value) => {
                    const calculated = calculateLabScore(rules, value);
                    setFinalSessions({});
                    setFinalSchedule(null);
                    setFinalScheduleError("");
                    setScores((current) => ({
                      ...current,
                      [match.id]: calculated,
                    }));
                    setEditing("");
                  }}
                />
              ) : (
                <button
                  type="button"
                  disabled={!rules}
                  onClick={() => setEditing(match.id)}
                >
                  {score
                    ? "Modifier le score fictif"
                    : "Saisir un score fictif"}
                </button>
              )}
            </article>
          );
        })}
      </div>
    </section>
  );
}
