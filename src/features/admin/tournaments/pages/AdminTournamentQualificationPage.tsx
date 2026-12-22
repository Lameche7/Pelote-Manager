import { useEffect, useMemo, useState } from "react";
import { useSearchParams } from "react-router-dom";
import {
  buildFinalStagePlan,
  validateFinalStageSplit,
} from "@/features/tournaments/domain/finalStageEngine";
import { AdminTournamentFinalStageControl } from "@/features/admin/tournaments/components/AdminTournamentFinalStageControl";
import {
  tournamentAdminService,
  createPlatformTournamentAdminService,
  type TournamentDetail,
  type TournamentSummary,
} from "@/features/admin/tournaments/services/tournamentAdminService";
import {
  tournamentQualificationAdminService,
  type TournamentQualificationSettings,
} from "@/features/admin/tournaments/services/tournamentQualificationAdminService";
import "./AdminTournamentQualificationPage.css";

const crossPoolSeedLabelsSix: Record<number, string> = {
  1: "1re poule 1",
  2: "1re poule 2",
  3: "2e poule 2",
  4: "2e poule 1",
  5: "3e poule 2",
  6: "3e poule 1",
};

const crossPoolSeedLabelsEight: Record<number, string> = {
  1: "1re poule 1",
  2: "1re poule 2",
  3: "2e poule 1",
  4: "2e poule 2",
  5: "3e poule 1",
  6: "3e poule 2",
  7: "4e poule 1",
  8: "4e poule 2",
};

const sideLabel = (
  side: ReturnType<
    typeof buildFinalStagePlan
  >["firstRoundMatches"][number]["sideA"],
  crossPools: boolean,
  qualifierCount: number,
) => {
  const crossPoolSeedLabels =
    qualifierCount === 8 ? crossPoolSeedLabelsEight : crossPoolSeedLabelsSix;
  return side.kind === "seed"
    ? crossPools
      ? (crossPoolSeedLabels[side.seed] ?? `N°${side.seed}`)
      : `N°${side.seed}`
    : crossPools
      ? `Vainqueur (${crossPoolSeedLabels[side.seedA]} / ${crossPoolSeedLabels[side.seedB]})`
      : `Vainqueur ${side.seedA}–${side.seedB}`;
};

export function AdminTournamentQualificationPage({
  scopedClubId,
}: { scopedClubId?: string } = {}) {
  const tournamentService = useMemo(
    () =>
      scopedClubId
        ? createPlatformTournamentAdminService(scopedClubId)
        : tournamentAdminService,
    [scopedClubId],
  );
  const [searchParams] = useSearchParams();
  const requestedTournamentId = searchParams.get("tournoi");
  const [tournaments, setTournaments] = useState<TournamentSummary[]>([]);
  const [selectedId, setSelectedId] = useState("");
  const [detail, setDetail] = useState<TournamentDetail | null>(null);
  const [counts, setCounts] = useState<Record<string, number>>({});
  const [secondaryCounts, setSecondaryCounts] = useState<
    Record<string, number>
  >({});
  const [splitEnabled, setSplitEnabled] = useState<Record<string, boolean>>({});
  const [settings, setSettings] = useState<
    Record<string, TournamentQualificationSettings>
  >({});
  const [stageRevision, setStageRevision] = useState(0);
  const [crossPoolsBySeries, setCrossPoolsBySeries] = useState<
    Record<string, boolean>
  >({});
  const [finalsStartsOn, setFinalsStartsOn] = useState("");
  const [finalsEndsOn, setFinalsEndsOn] = useState("");
  const [savingDates, setSavingDates] = useState(false);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");

  useEffect(() => {
    tournamentService
      .list()
      .then((items) => {
        setTournaments(items);
        const first =
          items.find((item) => item.id === requestedTournamentId) ??
          items.find(
            (item) =>
              !["completed", "archived", "cancelled"].includes(item.status),
          ) ??
          items[0];
        if (first) setSelectedId(first.id);
      })
      .catch((loadError: unknown) =>
        setError(
          loadError instanceof Error
            ? loadError.message
            : "Impossible de charger les tournois.",
        ),
      )
      .finally(() => setLoading(false));
  }, [requestedTournamentId, tournamentService]);

  useEffect(() => {
    if (!selectedId) {
      setDetail(null);
      setCounts({});
      setSecondaryCounts({});
      setSplitEnabled({});
      setSettings({});
      setCrossPoolsBySeries({});
      setFinalsStartsOn("");
      setFinalsEndsOn("");
      return;
    }

    let active = true;
    setLoading(true);
    setError("");
    Promise.all([
      tournamentService.get(selectedId),
      tournamentQualificationAdminService.getSettings(selectedId, scopedClubId),
    ])
      .then(([loadedDetail, qualifiers]) => {
        if (!active) return;
        setDetail(loadedDetail);
        setCrossPoolsBySeries(
          Object.fromEntries(
            [...qualifiers].map(([id, value]) => [id, value.crossPools]),
          ),
        );
        setFinalsStartsOn(loadedDetail.finalsStartsOn ?? "");
        setFinalsEndsOn(loadedDetail.finalsEndsOn ?? "");
        setSettings(Object.fromEntries(qualifiers));
        setSecondaryCounts(
          Object.fromEntries(
            [...qualifiers].map(([id, value]) => [id, value.secondaryCount]),
          ),
        );
        setSplitEnabled(
          Object.fromEntries(
            [...qualifiers].map(([id, value]) => [
              id,
              value.secondaryCount > 0,
            ]),
          ),
        );
        setCounts(
          Object.fromEntries(
            loadedDetail.series.map((series) => [
              series.id ?? "",
              qualifiers.get(series.id ?? "")?.principalCount ?? 0,
            ]),
          ),
        );
      })
      .catch((loadError: unknown) => {
        if (active) {
          setError(
            loadError instanceof Error
              ? loadError.message
              : "Impossible de charger les qualifications.",
          );
        }
      })
      .finally(() => {
        if (active) setLoading(false);
      });

    return () => {
      active = false;
    };
  }, [selectedId, tournamentService, scopedClubId]);

  const activeSeries = useMemo(
    () => detail?.series.filter((series) => series.enabled) ?? [],
    [detail],
  );

  const saveFinalsDates = async () => {
    if (!detail) return;
    setError("");
    setMessage("");

    if (!finalsStartsOn || !finalsEndsOn) {
      setError(
        "Renseignez la date de début et la date de fin de la phase finale.",
      );
      return;
    }
    if (finalsStartsOn <= detail.poolEndsOn || finalsEndsOn < finalsStartsOn) {
      setError(
        "La phase finale doit commencer après les poules et sa date de fin doit suivre son début.",
      );
      return;
    }

    setSavingDates(true);
    try {
      await tournamentService.setFinalsDates(
        detail.id,
        finalsStartsOn,
        finalsEndsOn,
      );
      const refreshed = await tournamentService.get(detail.id);
      setDetail(refreshed);
      setFinalsStartsOn(refreshed.finalsStartsOn ?? "");
      setFinalsEndsOn(refreshed.finalsEndsOn ?? "");
      setMessage("Dates de la phase finale enregistrées.");
    } catch (saveError) {
      setError(
        saveError instanceof Error
          ? saveError.message
          : "Impossible d'enregistrer les dates de la phase finale.",
      );
    } finally {
      setSavingDates(false);
    }
  };

  const save = async () => {
    if (!detail) return;
    setError("");
    setMessage("");

    const invalid = activeSeries.find((series) => {
      const count = counts[series.id ?? ""] ?? 0;
      return (
        !Number.isInteger(count) ||
        count < 0 ||
        count === 1 ||
        count > series.capacity
      );
    });

    if (invalid) {
      setError(
        `Pour ${invalid.name}, choisissez 0 (non configuré) ou entre 2 et ${invalid.capacity} qualifiés.`,
      );
      return;
    }

    const invalidSplit = activeSeries.find((series) => {
      const id = series.id ?? "";
      return (
        splitEnabled[id] &&
        !validateFinalStageSplit(
          counts[id] ?? 0,
          secondaryCounts[id] ?? 0,
          settings[id]?.poolTeamCount ?? 0,
          crossPoolsBySeries[id] ?? false,
        )
      );
    });
    if (invalidSplit) {
      setError(
        `Pour ${invalidSplit.name}, chaque tableau doit compter au moins deux équipes, sans dépasser les équipes des poules. Utilisez le classement général.`,
      );
      return;
    }

    setSaving(true);
    try {
      await tournamentQualificationAdminService.save(
        detail.id,
        activeSeries.flatMap((series) =>
          series.id
            ? [
                {
                  seriesId: series.id,
                  finalsQualifierCount: counts[series.id] ?? 0,
                  secondaryQualifierCount: splitEnabled[series.id]
                    ? (secondaryCounts[series.id] ?? 0)
                    : 0,
                },
              ]
            : [],
        ),
        scopedClubId,
      );
      const refreshed = await tournamentQualificationAdminService.getSettings(
        detail.id,
        scopedClubId,
      );
      setSettings(Object.fromEntries(refreshed));
      setStageRevision((current) => current + 1);
      setMessage(
        "Qualifications enregistrées. Les tableaux et les scénarios joueurs utilisent désormais cette règle.",
      );
    } catch (saveError) {
      setError(
        saveError instanceof Error
          ? saveError.message
          : "Enregistrement impossible.",
      );
    } finally {
      setSaving(false);
    }
  };

  return (
    <section className="admin-page tournament-qualification-page">
      <header className="admin-page__header">
        <div>
          <p className="admin-page__eyebrow">Tournois</p>
          <h1>Qualifications & phase finale</h1>
          <p className="admin-page__lead">
            Définissez le nombre de qualifiés par série. Pelote Manager déduit
            automatiquement les exemptions, les barrages et les tableaux à
            partir du classement général toutes poules confondues. Préparez-les
            sans attendre la fin des poules.
          </p>
        </div>
      </header>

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

      <section className="admin-card qualification-selector">
        <label>
          Tournoi
          <select
            value={selectedId}
            disabled={loading || saving}
            onChange={(event) => {
              setSelectedId(event.target.value);
              setMessage("");
            }}
          >
            <option value="">Choisir un tournoi</option>
            {tournaments.map((tournament) => (
              <option key={tournament.id} value={tournament.id}>
                {tournament.name} · {tournament.seasonName}
              </option>
            ))}
          </select>
        </label>
      </section>

      {loading && <p role="status">Chargement…</p>}

      {!loading && detail && detail.id === selectedId && (
        <div className="qualification-series-list">
          <details className="admin-card qualification-series" open>
            <summary>
              Paramètres et tableaux théoriques de qualification (ouvrir pour
              modifier)
            </summary>
            <section
              className="admin-card qualification-series"
              aria-label="Dates de la phase finale"
            >
              <header>
                <div>
                  <p>Calendrier du tournoi</p>
                  <h2>Dates de la phase finale</h2>
                </div>
              </header>
              <p>Modifiez les dates même après la génération des poules.</p>
              <p>Les disponibilités enregistrées restent conservées.</p>
              <p>
                Les parties déjà programmées doivent rester dans la période.
              </p>
              <p>Fin des poules : {detail.poolEndsOn}</p>
              <div className="qualification-preview__numbers">
                <label>
                  Début de la phase finale
                  <input
                    type="date"
                    min={detail.poolEndsOn}
                    value={finalsStartsOn}
                    disabled={savingDates || saving}
                    onChange={(event) => setFinalsStartsOn(event.target.value)}
                  />
                </label>
                <label>
                  Fin de la phase finale
                  <input
                    type="date"
                    min={finalsStartsOn || detail.poolEndsOn}
                    value={finalsEndsOn}
                    disabled={savingDates || saving}
                    onChange={(event) => setFinalsEndsOn(event.target.value)}
                  />
                </label>
              </div>
              <button
                type="button"
                className="qualification-save"
                disabled={
                  savingDates ||
                  saving ||
                  ["completed", "archived", "cancelled"].includes(detail.status)
                }
                onClick={() => void saveFinalsDates()}
              >
                {savingDates
                  ? "Enregistrement…"
                  : "Enregistrer les dates de phase finale"}
              </button>
            </section>
            {activeSeries.map((series) => {
              const seriesId = series.id ?? "";
              const qualifierCount = counts[seriesId] ?? 0;
              const secondaryCount = splitEnabled[seriesId]
                ? (secondaryCounts[seriesId] ?? 0)
                : 0;
              const pooledTeamCount = settings[seriesId]?.poolTeamCount ?? 0;
              const locked =
                Boolean(settings[seriesId]?.generated) ||
                ["completed", "archived", "cancelled"].includes(detail.status);
              const splitAllowed =
                pooledTeamCount >= 4 &&
                [
                  "pools_validated",
                  "planning_generated",
                  "planning_published",
                  "in_progress",
                ].includes(detail.status) &&
                !crossPoolsBySeries[seriesId];
              const splitValid = validateFinalStageSplit(
                qualifierCount,
                secondaryCount,
                pooledTeamCount,
                crossPoolsBySeries[seriesId] ?? false,
              );
              const secondaryPlan =
                splitEnabled[seriesId] && splitValid
                  ? buildFinalStagePlan(secondaryCount)
                  : null;
              const plan =
                Number.isInteger(qualifierCount) &&
                qualifierCount >= 2 &&
                qualifierCount <= series.capacity &&
                (!crossPoolsBySeries[seriesId] ||
                  [6, 8].includes(qualifierCount))
                  ? buildFinalStagePlan(
                      qualifierCount,
                      crossPoolsBySeries[seriesId] ?? false,
                    )
                  : null;

              return (
                <section
                  className="admin-card qualification-series"
                  key={seriesId}
                >
                  <header>
                    <div>
                      <p>Série</p>
                      <h2>{series.name}</h2>
                    </div>
                    <span>Capacité : {series.capacity} équipes</span>
                  </header>

                  <label className="qualification-series__count">
                    {splitEnabled[seriesId]
                      ? "Qualifiés – Tableau principal"
                      : "Nombre d’équipes qualifiées"}
                    <input
                      type="number"
                      min="0"
                      max={series.capacity}
                      step="1"
                      value={qualifierCount}
                      disabled={saving || locked}
                      onChange={(event) =>
                        setCounts((current) => ({
                          ...current,
                          [seriesId]: Number(event.target.value),
                        }))
                      }
                    />
                    <small>
                      0 = non configuré. Sinon, choisissez au moins 2 équipes.
                    </small>
                    {crossPoolsBySeries[seriesId] && (
                      <small>
                        {qualifierCount === 8
                          ? "Mode « Tableau croisé entre poules » actif : quatre quarts entre équipes de poules différentes."
                          : "Mode « Tableau croisé entre poules » actif : les premières de chaque poule entrent directement en demi-finale."}
                      </small>
                    )}
                  </label>

                  <label className="qualification-secondary-toggle">
                    <input
                      type="checkbox"
                      checked={Boolean(splitEnabled[seriesId])}
                      disabled={
                        saving ||
                        locked ||
                        (!splitEnabled[seriesId] && !splitAllowed)
                      }
                      onChange={(event) => {
                        const checked = event.target.checked;
                        setSplitEnabled((current) => ({
                          ...current,
                          [seriesId]: checked,
                        }));
                        if (checked && (!splitValid || secondaryCount === 0)) {
                          const principal =
                            qualifierCount >= 2 &&
                            qualifierCount <= pooledTeamCount - 2
                              ? qualifierCount
                              : Math.ceil(pooledTeamCount / 2);
                          setCounts((current) => ({
                            ...current,
                            [seriesId]: principal,
                          }));
                          setSecondaryCounts((current) => ({
                            ...current,
                            [seriesId]: pooledTeamCount - principal,
                          }));
                        }
                      }}
                    />
                    Activer un tableau secondaire
                  </label>
                  {crossPoolsBySeries[seriesId] && !splitEnabled[seriesId] && (
                    <small>
                      Revenez au classement général pour répartir les équipes
                      entre deux tableaux.
                    </small>
                  )}
                  {splitEnabled[seriesId] && (
                    <div className="qualification-split-settings">
                      <label className="qualification-series__count">
                        Qualifiés – Tableau secondaire
                        <input
                          type="number"
                          min={2}
                          max={Math.max(2, pooledTeamCount - qualifierCount)}
                          step={1}
                          value={secondaryCount}
                          disabled={saving || locked}
                          onChange={(event) =>
                            setSecondaryCounts((current) => ({
                              ...current,
                              [seriesId]: Number(event.target.value),
                            }))
                          }
                        />
                      </label>
                      <button
                        type="button"
                        className="qualification-save"
                        disabled={
                          saving ||
                          locked ||
                          pooledTeamCount - qualifierCount < 2
                        }
                        onClick={() =>
                          setSecondaryCounts((current) => ({
                            ...current,
                            [seriesId]: pooledTeamCount - qualifierCount,
                          }))
                        }
                      >
                        Qualifier toutes les équipes
                      </button>
                      <p>
                        {qualifierCount + secondaryCount} qualifiées sur{" "}
                        {pooledTeamCount} équipes des poules.{" "}
                        {!splitValid
                          ? "Répartition à corriger."
                          : `${pooledTeamCount - qualifierCount - secondaryCount} non qualifiée(s).`}
                      </p>
                      <small>
                        Les premières du classement général accèdent au
                        principal, les suivantes au secondaire. Les équipes et
                        les poules d'origine ne changent pas.
                      </small>
                      {locked && (
                        <small>
                          Les tableaux générés ne peuvent plus être
                          reconfigurés.
                        </small>
                      )}
                    </div>
                  )}

                  {plan ? (
                    <div className="qualification-preview">
                      {splitEnabled[seriesId] && <h3>Tableau principal</h3>}
                      <div className="qualification-preview__numbers">
                        <span>
                          <strong>{plan.qualifierCount}</strong>
                          qualifiés
                        </span>
                        <span>
                          <strong>{plan.mainBracketSize}</strong>
                          tableau principal
                        </span>
                        <span>
                          <strong>{plan.directEntryCount}</strong>
                          accès directs
                        </span>
                        <span>
                          <strong>{plan.preliminaryMatches.length}</strong>
                          barrages
                        </span>
                      </div>

                      {plan.preliminaryMatches.length > 0 && (
                        <div>
                          <h3>Barrages</h3>
                          <div className="qualification-pairings">
                            {plan.preliminaryMatches.map((match) => (
                              <span key={match.matchIndex}>
                                {crossPoolsBySeries[seriesId]
                                  ? (qualifierCount === 8
                                      ? crossPoolSeedLabelsEight
                                      : crossPoolSeedLabelsSix)[match.seedA]
                                  : match.seedA}{" "}
                                vs{" "}
                                {crossPoolsBySeries[seriesId]
                                  ? (qualifierCount === 8
                                      ? crossPoolSeedLabelsEight
                                      : crossPoolSeedLabelsSix)[match.seedB]
                                  : match.seedB}
                              </span>
                            ))}
                          </div>
                        </div>
                      )}

                      <div>
                        <h3>Premier tour du tableau principal</h3>
                        <div className="qualification-pairings">
                          {plan.firstRoundMatches.map((match) => (
                            <span key={match.matchIndex}>
                              {sideLabel(
                                match.sideA,
                                crossPoolsBySeries[seriesId] ?? false,
                                qualifierCount,
                              )}{" "}
                              vs{" "}
                              {sideLabel(
                                match.sideB,
                                crossPoolsBySeries[seriesId] ?? false,
                                qualifierCount,
                              )}
                            </span>
                          ))}
                        </div>
                      </div>
                    </div>
                  ) : (
                    <p className="qualification-series__empty">
                      Configurez le nombre de qualifiés pour afficher le tableau
                      prévisionnel.
                    </p>
                  )}
                  {secondaryPlan && (
                    <div className="qualification-preview">
                      <h3>Tableau secondaire</h3>
                      <div className="qualification-preview__numbers">
                        <span>
                          <strong>{secondaryPlan.qualifierCount}</strong>{" "}
                          qualifiés
                        </span>
                        <span>
                          <strong>{secondaryPlan.directEntryCount}</strong>{" "}
                          accès directs
                        </span>
                        <span>
                          <strong>
                            {secondaryPlan.preliminaryMatches.length}
                          </strong>{" "}
                          barrages
                        </span>
                      </div>
                      <p>
                        {secondaryPlan.qualifierCount - 1} parties au total, de
                        la position {qualifierCount + 1} à la position{" "}
                        {qualifierCount + secondaryCount} du classement général.
                      </p>
                      {secondaryPlan.preliminaryMatches.length > 0 && (
                        <div>
                          <h3>Barrages</h3>
                          <div className="qualification-pairings">
                            {secondaryPlan.preliminaryMatches.map((match) => (
                              <span key={match.matchIndex}>
                                N°{match.seedA} vs N°{match.seedB}
                              </span>
                            ))}
                          </div>
                        </div>
                      )}
                      <div>
                        <h3>Premier tour du tableau secondaire</h3>
                        <div className="qualification-pairings">
                          {secondaryPlan.firstRoundMatches.map((match) => (
                            <span key={match.matchIndex}>
                              {sideLabel(match.sideA, false, secondaryCount)} vs{" "}
                              {sideLabel(match.sideB, false, secondaryCount)}
                            </span>
                          ))}
                        </div>
                      </div>
                    </div>
                  )}
                </section>
              );
            })}

            {activeSeries.length === 0 && (
              <div className="admin-card">
                <p>Aucune série active n’est configurée sur ce tournoi.</p>
              </div>
            )}

            {activeSeries.length > 0 && (
              <button
                className="qualification-save"
                type="button"
                disabled={saving}
                onClick={() => void save()}
              >
                {saving ? "Enregistrement…" : "Enregistrer les qualifications"}
              </button>
            )}
          </details>

          {scopedClubId && (
            <p className="qualification-alert">
              La préparation des qualifications et des dates est accessible en
              Super Admin. La génération, la programmation et la publication des
              phases finales restent disponibles depuis le compte administrateur
              du club.
            </p>
          )}
          {selectedId && !scopedClubId && (
            <AdminTournamentFinalStageControl
              key={`${selectedId}:${stageRevision}`}
              tournamentId={selectedId}
              onGenerated={() => {
                void tournamentQualificationAdminService
                  .getSettings(selectedId)
                  .then((value) => {
                    setSettings(Object.fromEntries(value));
                  })
                  .catch(() => undefined);
              }}
              onCrossPoolsChanged={(seriesId, enabled) =>
                setCrossPoolsBySeries((current) => ({
                  ...current,
                  [seriesId]: enabled,
                }))
              }
            />
          )}
        </div>
      )}
    </section>
  );
}
