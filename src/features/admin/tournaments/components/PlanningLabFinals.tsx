import { useState } from "react";
import type { PlanningSlot } from "@/features/tournaments/domain/planningEngine";
import { TournamentScoreEditor } from "@/features/tournaments/components/TournamentScoreEditor";
import {
  calculateLabScore,
  generateLabScore,
  projectLabFinals,
  qualifyLabSeries,
  type LabFinalScore,
  type LabFinalSeed,
  type rankLabPools,
  type LabScoreRules,
} from "@/features/tournaments/domain/planningLab";

export type LabFinalConfig = { count: number; crossPools: boolean | null };
export type LabFinalSession = {
  seeds: LabFinalSeed[];
  crossPools: boolean;
  scores: Record<string, LabFinalScore>;
};

export function PlanningLabFinals({
  ranking,
  seriesId,
  rules,
  config,
  session,
  scheduledSlots,
  onChange,
}: {
  ranking: ReturnType<typeof rankLabPools>;
  seriesId: string;
  rules: LabScoreRules;
  config?: LabFinalConfig;
  session?: LabFinalSession;
  scheduledSlots: ReadonlyMap<string, PlanningSlot>;
  onChange: (session: LabFinalSession | undefined) => void;
}) {
  const [count, setCount] = useState(config?.count ?? 0);
  const [mode, setMode] = useState(
    config?.crossPools === true
      ? "cross"
      : config?.crossPools === false
        ? "general"
        : "",
  );
  const [editing, setEditing] = useState("");
  const [error, setError] = useState("");
  const series = ranking.generalSeries.find((item) => item.id === seriesId);
  if (!series) return null;
  const complete =
    series.totalMatches > 0 && series.totalMatches === series.validatedMatches;
  const projection = session
    ? projectLabFinals(session.seeds, session.crossPools, session.scores)
    : null;

  const generate = () => {
    setError("");
    try {
      if (!mode) throw new Error("Choisissez le mode de tableau simulé.");
      const seeds = qualifyLabSeries(
        ranking,
        seriesId,
        count,
        mode === "cross",
      );
      onChange({ seeds, crossPools: mode === "cross", scores: {} });
      setEditing("");
    } catch (reason) {
      setError(
        reason instanceof Error ? reason.message : "Qualification impossible.",
      );
    }
  };

  const fill = () => {
    if (!session) return;
    setError("");
    try {
      const scores = { ...session.scores };
      for (let index = 0; index < session.seeds.length - 1; index++) {
        const match = projectLabFinals(
          session.seeds,
          session.crossPools,
          scores,
        ).matches.find((item) => item.teamA && item.teamB && !item.score);
        if (!match?.teamA || !match.teamB) break;
        scores[match.id] = {
          teamAId: match.teamA.teamId,
          teamBId: match.teamB.teamId,
          calculated: calculateLabScore(rules, generateLabScore(rules)),
        };
      }
      onChange({ ...session, scores });
      setEditing("");
    } catch (reason) {
      setError(
        reason instanceof Error ? reason.message : "Simulation impossible.",
      );
    }
  };

  return (
    <section className="planning-lab__publication">
      <p>
        {series.validatedMatches} / {series.totalMatches} résultats de poule
        simulés.
      </p>
      {error && <p role="alert">{error}</p>}
      {!session && (
        <>
          <p>
            Les paramètres ci-dessous sont modifiables uniquement pour le
            laboratoire.{" "}
            {config?.count
              ? "Nombre de qualifiés récupéré du tournoi."
              : "Nombre de qualifiés officiel indisponible ou non configuré."}{" "}
            {config?.crossPools == null
              ? "Mode officiel non récupéré : choisissez explicitement le mode de test."
              : ""}
          </p>
          <div className="planning-lab__publication-filters">
            <label>
              Nombre de qualifiés
              <input
                type="number"
                min={2}
                max={series.totalTeams}
                value={count}
                onChange={(event) => setCount(Number(event.target.value))}
              />
            </label>
            <label>
              Tableau
              <select
                value={mode}
                onChange={(event) => setMode(event.target.value)}
              >
                <option value="">Choisir le mode</option>
                <option value="general">Classement général</option>
                <option value="cross">Croisement des deux poules</option>
              </select>
            </label>
          </div>
          <button
            type="button"
            disabled={
              !complete || !mode || count < 2 || count > series.totalTeams
            }
            onClick={generate}
          >
            Générer le tableau fictif
          </button>
        </>
      )}
      {session && projection && (
        <>
          <p>
            {session.seeds.length} qualifiés ·{" "}
            {projection.matches.filter((match) => match.score).length} /{" "}
            {projection.matches.length} parties jouées fictivement.
          </p>
          <div>
            <button
              type="button"
              disabled={Boolean(projection.champion)}
              onClick={fill}
            >
              Simuler tous les scores restants
            </button>{" "}
            <button
              type="button"
              onClick={() => {
                if (
                  window.confirm(
                    "Réinitialiser le tableau et les scores fictifs de cette série ?",
                  )
                ) {
                  onChange(undefined);
                  setEditing("");
                }
              }}
            >
              Réinitialiser ce tableau
            </button>
          </div>
          {projection.champion && (
            <p role="status">
              <strong>
                Vainqueur fictif : {projection.champion.teamLabel}
              </strong>
            </p>
          )}
          <div
            className="lab-finals-bracket"
            aria-label="Tableau des phases finales fictives"
          >
            {[...new Set(projection.matches.map((match) => match.round))].map(
              (round) => (
                <section key={round} className="lab-finals-round">
                  <h3>{round}</h3>
                  {projection.matches
                    .filter((match) => match.round === round)
                    .map((match) => {
                      const slot = scheduledSlots.get(
                        JSON.stringify([seriesId, match.id]),
                      );
                      return (
                        <article
                          key={match.id}
                          className="lab-final-match"
                          data-status={
                            match.score
                              ? "played"
                              : slot
                                ? "planned"
                                : match.teamA && match.teamB
                                  ? "ready"
                                  : "waiting"
                          }
                        >
                          <small>
                            {slot
                              ? `${slot.date} · ${slot.startsAt.slice(0, 5)} · ${slot.resourceName}`
                              : match.teamA && match.teamB
                                ? "À programmer"
                                : "Adversaires à déterminer"}
                          </small>
                          <div className="lab-final-match__teams">
                            <strong
                              data-winner={
                                match.score?.calculated.winner === "a"
                              }
                            >
                              {match.teamA?.teamLabel ??
                                "Vainqueur à déterminer"}
                            </strong>
                            <strong
                              data-winner={
                                match.score?.calculated.winner === "b"
                              }
                            >
                              {match.teamB?.teamLabel ??
                                "Vainqueur à déterminer"}
                            </strong>
                          </div>
                          {match.score && (
                            <span>
                              {match.score.calculated.score.sets
                                .map((set) => `${set.teamA}–${set.teamB}`)
                                .join(" · ")}
                            </span>
                          )}
                          {match.teamA &&
                            match.teamB &&
                            !match.score &&
                            (editing === match.id ? (
                              <TournamentScoreEditor
                                rules={rules}
                                leftLabel={match.teamA.teamLabel}
                                rightLabel={match.teamB.teamLabel}
                                submitLabel="Valider le score fictif"
                                onCancel={() => setEditing("")}
                                onSubmit={(value) => {
                                  if (!match.teamA || !match.teamB) return;
                                  onChange({
                                    ...session,
                                    scores: {
                                      ...session.scores,
                                      [match.id]: {
                                        teamAId: match.teamA.teamId,
                                        teamBId: match.teamB.teamId,
                                        calculated: calculateLabScore(
                                          rules,
                                          value,
                                        ),
                                      },
                                    },
                                  });
                                  setEditing("");
                                }}
                              />
                            ) : (
                              <button
                                type="button"
                                onClick={() => setEditing(match.id)}
                              >
                                Saisir un score fictif
                              </button>
                            ))}
                        </article>
                      );
                    })}
                </section>
              ),
            )}
          </div>
          <p>
            Pour corriger un résultat déjà validé, réinitialisez le tableau. La
            saisie des scores reste possible indépendamment du placement fictif
            des parties.
          </p>
        </>
      )}
    </section>
  );
}
