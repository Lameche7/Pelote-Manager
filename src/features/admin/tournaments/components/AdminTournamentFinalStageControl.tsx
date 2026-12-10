import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { AdminTournamentFinalFullPlanning } from "@/features/admin/tournaments/components/AdminTournamentFinalFullPlanning";
import {
  tournamentFinalStageAdminService,
  type TournamentFinalMatch,
  type TournamentFinalSeriesState,
  type TournamentFinalStageState,
} from "@/features/admin/tournaments/services/tournamentFinalStageAdminService";

const roundLabels: Record<string, string> = {
  preliminary: "Barrages",
  round_of_32: "1/16 de finale",
  round_of_16: "1/8 de finale",
  quarterfinal: "Quarts de finale",
  semifinal: "Demi-finales",
  final: "Finale",
};

const roundLabel = (value: string) =>
  roundLabels[value] ?? value.replaceAll("_", " ");

const shortDate = new Intl.DateTimeFormat("fr-FR", {
  weekday: "short",
  day: "2-digit",
  month: "2-digit",
});

const formatDate = (value: string | null) =>
  value ? shortDate.format(new Date(`${value}T12:00:00`)) : "";

const currentMatches = (series: TournamentFinalSeriesState) => {
  if (series.currentRoundNumber === null) return [];
  return series.matches.filter(
    (match) => match.roundNumber === series.currentRoundNumber,
  );
};

const seriesReadyForGeneration = (series: TournamentFinalSeriesState) =>
  series.qualifierCount >= 2 &&
  series.poolMatchCount > 0 &&
  series.validatedPoolMatchCount === series.poolMatchCount &&
  !series.cutoffTie;

function MatchRow({ match }: { match: TournamentFinalMatch }) {
  const status = match.winnerTeamId
    ? "Résultat validé"
    : match.published
      ? "Publié"
      : match.planned
        ? "Planifié"
        : "À programmer";

  return (
    <div
      className="final-stage-match"
      data-status={
        match.winnerTeamId
          ? "played"
          : match.published
            ? "published"
            : match.planned
              ? "planned"
              : "ready"
      }
    >
      <div className="final-stage-match__teams">
        <span data-winner={match.winnerTeamId === match.teamAId}>
          {match.seedA ? `N°${match.seedA} · ` : ""}
          {match.teamALabel}
        </span>
        <strong>vs</strong>
        <span data-winner={match.winnerTeamId === match.teamBId}>
          {match.seedB ? `N°${match.seedB} · ` : ""}
          {match.teamBLabel}
        </span>
      </div>
      <div className="final-stage-match__meta">
        <span>{status}</span>
        {match.playDate && (
          <span>
            {formatDate(match.playDate)} · {match.startsAt?.slice(0, 5)}
            {match.resourceName ? ` · ${match.resourceName}` : ""}
          </span>
        )}
      </div>
    </div>
  );
}

export function AdminTournamentFinalStageControl({
  tournamentId,
  onCrossPoolsChanged,
}: {
  tournamentId: string;
  onCrossPoolsChanged?: (seriesId: string, enabled: boolean) => void;
}) {
  const [stage, setStage] = useState<TournamentFinalStageState | null>(null);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");
  const [planningRefreshKey, setPlanningRefreshKey] = useState(0);
  const planningRef = useRef<HTMLDivElement>(null);
  const sportingRef = useRef<HTMLDivElement>(null);
  const [seriesFilter, setSeriesFilter] = useState("");

  const load = useCallback(async () => {
    if (!tournamentId) {
      setStage(null);
      return;
    }
    const loaded =
      await tournamentFinalStageAdminService.getState(tournamentId);
    setStage(loaded);
  }, [tournamentId]);

  const refreshAll = useCallback(async () => {
    await load();
    setPlanningRefreshKey((value) => value + 1);
  }, [load]);

  useEffect(() => {
    let active = true;
    setLoading(true);
    setError("");
    tournamentFinalStageAdminService
      .getState(tournamentId)
      .then((loaded) => {
        if (active) setStage(loaded);
      })
      .catch((loadError: unknown) => {
        if (active) {
          setError(
            loadError instanceof Error
              ? loadError.message
              : "Impossible de charger la phase finale.",
          );
        }
      })
      .finally(() => {
        if (active) setLoading(false);
      });
    return () => {
      active = false;
    };
  }, [tournamentId]);

  const allReady = useMemo(
    () =>
      Boolean(
        stage &&
        stage.finalsStartsOn &&
        stage.finalsEndsOn &&
        stage.series.length > 0 &&
        stage.series
          .filter((series) => !series.generated)
          .every(seriesReadyForGeneration),
      ),
    [stage],
  );

  const current = useMemo(
    () =>
      stage?.series.flatMap((series) =>
        currentMatches(series).map((match) => ({ series, match })),
      ) ?? [],
    [stage],
  );

  const unresolved = current.filter(
    ({ match }) => match.resultStatus !== "validated",
  );
  const hasPublished = unresolved.some(({ match }) => match.published);
  const planningReady =
    unresolved.length > 0 &&
    unresolved.every(({ match }) => match.planned) &&
    !hasPublished;
  const unplannedBySeries =
    stage?.series
      .map((series) => ({
        name: series.seriesName,
        count: currentMatches(series).filter(
          (match) => match.resultStatus !== "validated" && !match.planned,
        ).length,
      }))
      .filter(({ count }) => count > 0) ?? [];
  const blockingMessage = hasPublished
    ? "Des rencontres de ce tour sont déjà publiées. Utilise la publication par série pour les rencontres restantes."
    : unplannedBySeries.length > 0
      ? `Publication générale en attente : ${unplannedBySeries
          .map(({ name, count }) => `${name} (${count} à programmer)`)
          .join(", ")}.`
      : "La publication générale sera disponible dès que toutes les séries auront leurs rencontres jouables programmées.";
  const canPublish =
    planningReady && stage?.series.every((series) => series.generated);
  const hasUnplannedCurrentMatches =
    unresolved.length > 0 && unresolved.some(({ match }) => !match.planned);
  const canAdvance =
    (stage?.series.every((series) => series.generated) &&
      stage?.series.some((series) => {
        const matches = currentMatches(series);
        return (
          matches.length > 0 &&
          matches.every((match) => match.resultStatus === "validated") &&
          !(matches.length === 1 && matches[0]?.round === "final")
        );
      })) ??
    false;
  const finalsComplete =
    Boolean(stage?.generated) &&
    stage?.series.every((series) => {
      const matches = currentMatches(series);
      return (
        matches.length === 1 &&
        matches[0]?.round === "final" &&
        matches[0]?.resultStatus === "validated"
      );
    });

  const run = async (action: () => Promise<string>) => {
    setBusy(true);
    setError("");
    setMessage("");
    try {
      setMessage(await action());
      await refreshAll();
    } catch (actionError) {
      setError(
        actionError instanceof Error
          ? actionError.message
          : "L’action n’a pas pu être réalisée.",
      );
    } finally {
      setBusy(false);
    }
  };

  const setCrossPools = (
    series: TournamentFinalSeriesState,
    checked: boolean,
  ) => {
    if (
      series.generated &&
      !window.confirm(
        "Adapter le tableau déjà généré aux poules croisées ? Les deux barrages garderont leurs dates et horaires manuels, après vérification des disponibilités. Aucun résultat ni aucune rencontre publiée ne peut être modifié.",
      )
    ) {
      return;
    }
    void run(async () => {
      await tournamentFinalStageAdminService.setCrossPools(
        tournamentId,
        series.seriesId,
        checked,
      );
      onCrossPoolsChanged?.(series.seriesId, checked);
      return `${series.seriesName} : ${checked ? "tableau croisé entre poules activé" : "classement général conservé"}.${series.generated ? " Barrages adaptés en conservant leurs créneaux." : ""}`;
    });
  };

  const generate = () =>
    run(async () => {
      const pending = stage?.series.filter((series) => !series.generated) ?? [];
      let count = 0;
      for (const series of pending) {
        count += await tournamentFinalStageAdminService.generateSeries(
          tournamentId,
          series.seriesId,
        );
      }
      await tournamentFinalStageAdminService.prepareFullPlanning(tournamentId);
      return `Phase finale générée : ${count} première${count > 1 ? "s" : ""} partie${count > 1 ? "s" : ""} créée${count > 1 ? "s" : ""}. Le planning dynamique placera les tours lorsque les deux adversaires seront connus.`;
    });

  const generateSeries = (series: TournamentFinalSeriesState) =>
    run(async () => {
      const count = await tournamentFinalStageAdminService.generateSeries(
        tournamentId,
        series.seriesId,
      );
      await tournamentFinalStageAdminService.prepareFullPlanning(tournamentId);
      return `${series.seriesName} : ${count} rencontre(s) de phase finale créées. Seules les rencontres avec deux adversaires connus peuvent être programmées.`;
    });

  const advanceSeries = (series: TournamentFinalSeriesState) =>
    run(async () => {
      const count = await tournamentFinalStageAdminService.advanceSeries(
        tournamentId,
        series.seriesId,
      );
      return count > 0
        ? `${series.seriesName} : ${count} partie(s) du tour suivant créées.`
        : `${series.seriesName} : aucun nouveau tour à créer.`;
    });

  const publishSeries = (series: TournamentFinalSeriesState) =>
    run(async () => {
      const count = await tournamentFinalStageAdminService.publishSeries(
        tournamentId,
        series.seriesId,
      );
      return `${series.seriesName} : ${count} rencontre(s) publiées au calendrier.`;
    });

  const publish = () =>
    run(async () => {
      const count =
        await tournamentFinalStageAdminService.publish(tournamentId);
      return `Tour publié : ${count} partie${count > 1 ? "s" : ""} ajoutée${count > 1 ? "s" : ""} au calendrier. Les joueurs concernés sont notifiés.`;
    });

  const unpublish = () =>
    run(async () => {
      const count =
        await tournamentFinalStageAdminService.unpublish(tournamentId);
      return `${count} partie${count > 1 ? "s" : ""} retirée${count > 1 ? "s" : ""} du calendrier. Modifiez son étape dans le planning complet puis republiez.`;
    });

  const advance = () =>
    run(async () => {
      const count =
        await tournamentFinalStageAdminService.advance(tournamentId);
      if (count === 0) {
        return "Aucun nouveau tour à créer : vérifiez que tous les résultats du tour courant sont validés.";
      }
      return `Tour suivant préparé : ${count} nouvelle${count > 1 ? "s" : ""} partie${count > 1 ? "s" : ""}. Les rencontres connues sont proposées à la programmation.`;
    });

  if (loading) {
    return (
      <section className="admin-card final-stage-control">
        <p role="status">Vérification de la fin des poules…</p>
      </section>
    );
  }

  if (!stage) return null;

  return (
    <section className="admin-card final-stage-control">
      <header className="final-stage-control__header">
        <div>
          <p>Étape suivante</p>
          <h2>Passage en phase finale</h2>
        </div>
        {stage.generated && <span>Tableau figé</span>}
      </header>

      <div className="final-stage-workspace-metrics">
        <div>
          <strong>
            {stage.series.filter((series) => series.generated).length}/
            {stage.series.length}
          </strong>
          <span>Tableaux générés</span>
        </div>
        <div>
          <strong>
            {unresolved.filter(({ match }) => !match.planned).length}
          </strong>
          <span>Parties jouables à programmer</span>
        </div>
        <div>
          <strong>
            {unresolved.filter(({ match }) => match.published).length}
          </strong>
          <span>Parties publiées sans résultat validé</span>
        </div>
        <div>
          <strong>
            {
              stage.series
                .flatMap((series) => series.matches)
                .filter((match) => match.resultStatus === "validated").length
            }
          </strong>
          <span>Scores validés en phase finale</span>
        </div>
      </div>
      {stage.generated && (
        <nav
          className="final-stage-shortcuts"
          aria-label="Raccourcis des phases finales"
        >
          <button
            type="button"
            onClick={() =>
              planningRef.current?.scrollIntoView({ block: "start" })
            }
          >
            Planning complet
          </button>
          <button
            type="button"
            onClick={() =>
              sportingRef.current?.scrollIntoView({ block: "start" })
            }
          >
            Tableaux et tours en cours
          </button>
        </nav>
      )}

      {error && (
        <p
          className="qualification-alert qualification-alert--error"
          role="alert"
        >
          {error}
        </p>
      )}
      {message && (
        <p className="qualification-alert" role="status">
          {message}
        </p>
      )}

      {stage.series.some(
        (series) =>
          series.poolCount === 2 && [6, 8].includes(series.qualifierCount),
      ) && (
        <div className="final-stage-cross-pools">
          <h3>Mode du tableau à deux poules</h3>
          {stage.series
            .filter(
              (series) =>
                series.poolCount === 2 &&
                [6, 8].includes(series.qualifierCount),
            )
            .map((series) => (
              <div key={series.seriesId}>
                <label>
                  <input
                    type="checkbox"
                    checked={series.crossPools}
                    disabled={
                      busy ||
                      !series.crossPoolsEligible ||
                      (series.generated && !series.crossPoolsReconfigurable)
                    }
                    onChange={(event) =>
                      void setCrossPools(series, event.target.checked)
                    }
                  />
                  Croiser les poules — {series.seriesName}
                </label>
                <p className="final-stage-control__hint">
                  {series.qualifierCount === 8
                    ? "Quarts croisés : 1er P1 / 4e P2, 2e P2 / 3e P1, 1er P2 / 4e P1, 2e P1 / 3e P2. Aucun duel de la même poule au premier tour."
                    : "Barrage 1 : 2e poule 2 contre 3e poule 1 ; barrage 2 : 2e poule 1 contre 3e poule 2. Demi-finales : 1re poule 1 contre vainqueur barrage 1, puis 1re poule 2 contre vainqueur barrage 2."}
                </p>
                {series.generated && series.crossPoolsReconfigurable && (
                  <p className="final-stage-control__hint">
                    Tableau déjà généré, mais les barrages ne sont ni publiés ni
                    joués. Tu peux activer le croisement après confirmation. Les
                    créneaux fixés manuellement sont conservés uniquement si les
                    nouvelles équipes y sont toutes disponibles.
                  </p>
                )}
                {series.generated && !series.crossPoolsReconfigurable && (
                  <p className="final-stage-control__hint">
                    Tableau verrouillé : des rencontres ont été jouées, publiées
                    ou les tours suivants ont été créés.
                  </p>
                )}
              </div>
            ))}
        </div>
      )}

      {stage.series.some((series) => !series.generated) ? (
        <>
          <div className="final-stage-readiness">
            {stage.series.map((series) => (
              <div
                key={series.seriesId}
                data-state={
                  series.generated
                    ? "generated"
                    : series.cutoffTie
                      ? "blocked"
                      : seriesReadyForGeneration(series)
                        ? "ready"
                        : "waiting"
                }
              >
                <strong>{series.seriesName}</strong>
                <progress
                  value={series.validatedPoolMatchCount}
                  max={Math.max(series.poolMatchCount, 1)}
                  aria-label={`Résultats validés — ${series.seriesName}`}
                />
                <span>
                  Résultats : {series.validatedPoolMatchCount}/
                  {series.poolMatchCount}
                </span>
                <span>
                  Qualifiés : {series.qualifierCount || "non configuré"}
                </span>
                <span>
                  {series.generated
                    ? "Tableau généré"
                    : series.cutoffTie
                      ? "⚠ Égalité à départager à la limite"
                      : seriesReadyForGeneration(series)
                        ? "✓ Série prête"
                        : "En attente"}
                </span>
              </div>
            ))}
          </div>

          {!stage.finalsStartsOn || !stage.finalsEndsOn ? (
            <p className="final-stage-control__hint">
              Les dates de phase finale doivent être configurées avant de
              poursuivre.
            </p>
          ) : (
            <p className="final-stage-control__hint">
              Phase finale prévue du {formatDate(stage.finalsStartsOn)} au{" "}
              {formatDate(stage.finalsEndsOn)}.
            </p>
          )}

          <div className="final-stage-series-list">
            {stage.series
              .filter((series) => !series.generated)
              .map((series) => (
                <button
                  key={series.seriesId}
                  type="button"
                  disabled={
                    busy ||
                    !stage.finalsStartsOn ||
                    !stage.finalsEndsOn ||
                    !seriesReadyForGeneration(series)
                  }
                  onClick={() => void generateSeries(series)}
                >
                  Générer uniquement : {series.seriesName}
                </button>
              ))}
          </div>

          <button
            className="qualification-save"
            type="button"
            disabled={busy || !allReady}
            onClick={() => void generate()}
          >
            {busy ? "Génération…" : "Générer la phase finale"}
          </button>
        </>
      ) : null}

      {stage.generated && (
        <>
          <div ref={planningRef} className="final-stage-anchor">
            <AdminTournamentFinalFullPlanning
              tournamentId={tournamentId}
              refreshKey={planningRefreshKey}
              onPlanningChanged={load}
            />
          </div>

          <div
            className="final-stage-current-round-heading final-stage-anchor"
            ref={sportingRef}
          >
            <p>Déroulement sportif</p>
            <h3>Parties actuellement jouables</h3>
            <label>
              Série
              <select
                value={seriesFilter}
                onChange={(event) => setSeriesFilter(event.target.value)}
              >
                <option value="">Toutes les séries</option>
                {stage.series.map((series) => (
                  <option key={series.seriesId} value={series.seriesId}>
                    {series.seriesName}
                  </option>
                ))}
              </select>
            </label>
          </div>

          <div className="final-stage-series-list">
            {stage.series
              .filter(
                (series) => !seriesFilter || series.seriesId === seriesFilter,
              )
              .map((series) => {
                const matches = currentMatches(series);
                const currentRound = matches[0]?.round;
                return (
                  <section key={series.seriesId} className="final-stage-series">
                    <header>
                      <div>
                        <p>{series.seriesName}</p>
                        <h3>
                          {currentRound
                            ? roundLabel(currentRound)
                            : "Phase finale"}
                        </h3>
                      </div>
                      <span>{series.qualifierCount} qualifiés</span>
                    </header>

                    <details>
                      <summary>Classement de qualification</summary>
                      <div className="final-stage-seeds">
                        {series.seeds.map((seed) => (
                          <span key={seed.seed}>
                            <strong>N°{seed.seed}</strong> {seed.teamLabel}
                          </span>
                        ))}
                      </div>
                    </details>

                    {!series.generated && (
                      <div>
                        <span>
                          {series.validatedPoolMatchCount}/
                          {series.poolMatchCount} résultats validés
                        </span>
                        <button
                          type="button"
                          disabled={busy || !seriesReadyForGeneration(series)}
                          onClick={() => void generateSeries(series)}
                        >
                          Générer cette série
                        </button>
                      </div>
                    )}
                    {series.generated &&
                      matches.some(
                        (match) => match.resultStatus !== "validated",
                      ) && (
                        <>
                          <button
                            type="button"
                            disabled={
                              busy ||
                              matches.some(
                                (match) =>
                                  match.resultStatus !== "validated" &&
                                  (!match.planned || match.published),
                              )
                            }
                            onClick={() => void publishSeries(series)}
                          >
                            Publier uniquement {series.seriesName} et notifier
                          </button>
                          {matches.some(
                            (match) =>
                              match.resultStatus !== "validated" &&
                              !match.planned,
                          ) && (
                            <p className="final-stage-control__hint">
                              Publication en attente :{" "}
                              {
                                matches.filter(
                                  (match) =>
                                    match.resultStatus !== "validated" &&
                                    !match.planned,
                                ).length
                              }{" "}
                              partie(s) restent à programmer pour cette série.
                            </p>
                          )}
                        </>
                      )}
                    {series.generated &&
                      matches.length > 0 &&
                      matches.every(
                        (match) => match.resultStatus === "validated",
                      ) &&
                      !(
                        matches.length === 1 && matches[0]?.round === "final"
                      ) && (
                        <button
                          type="button"
                          disabled={busy}
                          onClick={() => void advanceSeries(series)}
                        >
                          Préparer le tour suivant : {series.seriesName}
                        </button>
                      )}
                    <div className="final-stage-matches">
                      {matches.map((match) => (
                        <MatchRow key={match.id} match={match} />
                      ))}
                    </div>
                    {series.matches.some(
                      (match) =>
                        match.roundNumber !== series.currentRoundNumber,
                    ) && (
                      <details>
                        <summary>Voir tous les tours créés</summary>
                        <div className="final-stage-round-grid">
                          {[
                            ...new Set(
                              series.matches.map((match) => match.roundNumber),
                            ),
                          ]
                            .sort((a, b) => a - b)
                            .map((round) => (
                              <section key={round}>
                                <h4>
                                  {roundLabel(
                                    series.matches.find(
                                      (match) => match.roundNumber === round,
                                    )?.round ?? "",
                                  )}
                                </h4>
                                {series.matches
                                  .filter(
                                    (match) => match.roundNumber === round,
                                  )
                                  .map((match) => (
                                    <MatchRow key={match.id} match={match} />
                                  ))}
                              </section>
                            ))}
                        </div>
                      </details>
                    )}
                  </section>
                );
              })}
          </div>

          {hasUnplannedCurrentMatches &&
            !hasPublished &&
            stage.series.every((series) => series.generated) && (
              <p className="qualification-alert qualification-alert--error">
                Certaines parties actuellement jouables sont « À programmer ».
                Modifiez manuellement l’étape correspondante dans le planning
                complet avant publication.
              </p>
            )}

          {canPublish && (
            <p className="qualification-alert" role="status">
              <strong>✓ Tour prêt à publier.</strong> Les parties jouables ont
              toutes un créneau. La publication ajoute uniquement ces parties
              réelles au calendrier et notifie leurs joueurs.
            </p>
          )}

          {finalsComplete ? (
            <p className="final-stage-control__complete">
              🏆 Toutes les finales ont un résultat validé. La phase finale est
              terminée.
            </p>
          ) : (
            <div className="final-stage-actions">
              {hasPublished &&
                stage.series.every((series) => series.generated) && (
                  <button
                    type="button"
                    disabled={busy}
                    onClick={() => void unpublish()}
                  >
                    Retirer du calendrier pour modifier
                  </button>
                )}
              {unresolved.length > 0 && (
                <>
                  <button
                    type="button"
                    disabled={busy || !canPublish}
                    onClick={() => void publish()}
                    title={!canPublish ? blockingMessage : undefined}
                  >
                    Publier le tour et notifier les joueurs
                  </button>
                  {!canPublish && (
                    <p className="final-stage-control__hint" role="status">
                      {blockingMessage}
                    </p>
                  )}
                </>
              )}
              {canAdvance && (
                <button
                  type="button"
                  disabled={busy}
                  onClick={() => void advance()}
                >
                  Préparer les parties du tour suivant
                </button>
              )}
            </div>
          )}
        </>
      )}
    </section>
  );
}
