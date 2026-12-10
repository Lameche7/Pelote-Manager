import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  TournamentPoolsWorkspace,
  type PoolWorkspaceSource,
  type LabPoolDraft,
} from "./AdminTournamentPoolsPage";
import { createPlanningLabPoolSource } from "../services/planningLabPoolSource";
import "./SuperAdminPlanningLabPage.css";
import "./AdminTournamentPlanningPage.css";
import {
  PlanningOverviewCalendar,
  type OverviewMatch,
} from "../components/PlanningOverviewCalendar";
import { createPlatformTournamentAdminService } from "../services/tournamentAdminService";
import type {
  TournamentSummary,
  TournamentSportingRules,
} from "../services/tournamentAdminService";
import { PlanningLabResults } from "../components/PlanningLabResults";
import type { LabFinalConfig } from "../components/PlanningLabFinals";
import { tournamentQualificationAdminService } from "../services/tournamentQualificationAdminService";
import { tournamentFinalStageAdminService } from "../services/tournamentFinalStageAdminService";
import {
  loadPlanningLabTournament,
  loadPlanningLabFinals,
} from "../services/planningLabService";
import {
  assertLabPublicationReady,
  listLabMoveOptions,
  applyLabMoveOption,
  changeLabAssignment,
  inspectLabPublication,
  inspectLabHours,
  inspectLabEarlyOptions,
  type LabPublicationWorkspace,
  selectLabTestPools,
  type simulatePlanningLab,
  type PlanningLabTournament,
  type LabFinalAvailability,
} from "@/features/tournaments/domain/planningLab";
import type { PoolDraft } from "@/features/tournaments/domain/poolEngine";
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
  const [publishedResult, setPublishedResult] = useState<Simulation | null>(
    null,
  );
  const [publicationDate, setPublicationDate] = useState("");
  const [publicationResource, setPublicationResource] = useState("");
  const published = result !== null && publishedResult === result;
  const [busy, setBusy] = useState(false);
  const [sportingRules, setSportingRules] = useState<
    ReadonlyMap<string, TournamentSportingRules>
  >(new Map());
  const [finalAvailability, setFinalAvailability] = useState<
    LabFinalAvailability[]
  >([]);
  const [finalAvailabilityError, setFinalAvailabilityError] = useState("");
  const [finalConfigs, setFinalConfigs] = useState<
    ReadonlyMap<string, LabFinalConfig>
  >(new Map());
  const [view, setView] = useState<
    | "dashboard"
    | "teams"
    | "pools"
    | "planning"
    | "publication"
    | "results"
    | "rankings"
    | "finals"
  >("dashboard");
  const [poolSource, setPoolSource] = useState<PoolWorkspaceSource | null>(
    null,
  );
  const [stage, setStage] = useState("");
  const [calculating, setCalculating] = useState(false);
  const cancelCalculation = useRef<(() => void) | null>(null);
  const [error, setError] = useState("");
  const [planningError, setPlanningError] = useState("");
  const [editingMatchId, setEditingMatchId] = useState<string | null>(null);
  const [targetSlotId, setTargetSlotId] = useState("");
  const [editError, setEditError] = useState("");
  const [lateDiagnosticTeam, setLateDiagnosticTeam] = useState<string | null>(
    null,
  );
  const [editMessage, setEditMessage] = useState("");
  const [planningPanel, setPlanningPanel] = useState<
    "calendar" | "missing" | "diagnostics" | "pools"
  >("calendar");
  const [publicationError, setPublicationError] = useState("");
  const [publicationWorkspaces, setPublicationWorkspaces] = useState<
    LabPublicationWorkspace[]
  >([]);
  const [activeDraft, setActiveDraft] = useState<LabPoolDraft | null>(null);
  const draftRef = useRef<LabPoolDraft | null>(null);
  const onDraftChange = useCallback((draft: LabPoolDraft | null) => {
    const previous = draftRef.current;
    draftRef.current = draft;
    setActiveDraft(draft);
    if (
      (draft?.dirty || previous?.dirty) &&
      (draft?.tournamentId !== previous?.tournamentId ||
        JSON.stringify(draft?.pools) !== JSON.stringify(previous?.pools))
    ) {
      setEditingMatchId(null);
      setEditMessage("");
      setResult(null);
      setPublishedResult(null);
      setPlanningError("");
      setPublicationError("");
    }
  }, []);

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

  useEffect(() => () => cancelCalculation.current?.(), []);

  const calculateInWorker = (
    inputs: PlanningLabTournament[],
    fixedPoolsByTournament?: Map<string, PoolDraft[]>,
  ) =>
    new Promise<Simulation>((resolve, reject) => {
      const worker = new Worker(
        new URL("../services/planningLab.worker.ts", import.meta.url),
        {
          type: "module",
        },
      );
      const finish = () => {
        worker.terminate();
        cancelCalculation.current = null;
        setCalculating(false);
      };
      cancelCalculation.current = () => {
        finish();
        reject(new Error("Simulation annulée."));
      };
      setCalculating(true);
      worker.onmessage = (
        event: MessageEvent<{ result?: Simulation; error?: string }>,
      ) => {
        finish();
        if (event.data.result) resolve(event.data.result);
        else reject(new Error(event.data.error || "Calcul impossible."));
      };
      worker.onerror = () => {
        finish();
        reject(new Error("Le moteur de simulation a rencontré une erreur."));
      };
      worker.onmessageerror = () => {
        finish();
        reject(new Error("Résultat de simulation illisible."));
      };
      try {
        worker.postMessage({ tournaments: inputs, fixedPoolsByTournament });
      } catch (reason) {
        finish();
        reject(reason);
      }
    });

  const reset = () => {
    setSnapshots([]);
    setSportingRules(new Map());
    setFinalConfigs(new Map());
    setFinalAvailability([]);
    setFinalAvailabilityError("");
    setEditingMatchId(null);
    setEditMessage("");
    setResult(null);
    setPublishedResult(null);
    setPublicationDate("");
    setPublicationResource("");
    setPoolSource(null);
    draftRef.current = null;
    setActiveDraft(null);
    setPlanningError("");
    setPlanningPanel("calendar");
    setPublicationError("");
    setPublicationWorkspaces([]);
    setView("dashboard");
    setError("");
  };

  const run = async (calculate: boolean) => {
    if (busy || selected.length === 0) return;
    reset();
    setBusy(true);
    try {
      setStage("Vérification de votre autorisation…");
      await ensureAuthorization();
      setStage("Chargement des équipes et disponibilités…");
      const loaded = await Promise.all(
        selected.map((id) => loadPlanningLabTournament(clubId, id)),
      );
      const readService = createPlatformTournamentAdminService(clubId);
      const rulesEntries = await Promise.allSettled(
        loaded.map(
          async (item) =>
            [
              item.input.id,
              await readService.getSportingRules(item.input.id),
            ] as const,
        ),
      );
      setSportingRules(
        new Map(
          rulesEntries.flatMap((entry) =>
            entry.status === "fulfilled" ? [entry.value] : [],
          ),
        ),
      );
      const configs = await Promise.all(
        loaded.map(async (item) => {
          const [shape, state] = await Promise.allSettled([
            tournamentQualificationAdminService.getShape(item.input.id),
            tournamentFinalStageAdminService.getState(item.input.id),
          ]);
          return item.pools.series.map(
            (series) =>
              [
                series.id,
                {
                  count:
                    shape.status === "fulfilled"
                      ? (shape.value.find((row) => row.seriesId === series.id)
                          ?.qualifierCount ?? 0)
                      : 0,
                  crossPools:
                    state.status === "fulfilled"
                      ? (state.value.series.find(
                          (row) => row.seriesId === series.id,
                        )?.crossPools ?? null)
                      : null,
                },
              ] as const,
          );
        }),
      );
      setFinalConfigs(new Map(configs.flat()));
      setStage("Chargement des disponibilités de phase finale…");
      const finalsEntries = await Promise.allSettled(
        loaded.map((item) => loadPlanningLabFinals(clubId, item)),
      );
      setFinalAvailability(
        finalsEntries.flatMap((entry) =>
          entry.status === "fulfilled" ? [entry.value] : [],
        ),
      );
      if (finalsEntries.some((entry) => entry.status === "rejected")) {
        setFinalAvailabilityError(
          "Les disponibilités de phase finale ne sont pas toutes accessibles. Le calcul des créneaux est désactivé pour cette session.",
        );
      }
      let simulation: Simulation | null = null;
      if (calculate) {
        setStage("Calcul expérimental des poules et du planning…");
        simulation = await calculateInWorker(loaded.map((item) => item.input));
      }
      const simulatedWorkspaces = loaded.map((item) => ({
        ...item.pools,
        pools: simulation?.poolsByTournament.get(item.input.id) ?? [],
      }));
      setPublicationWorkspaces(
        simulatedWorkspaces.map((workspace) => ({
          tournamentId: workspace.tournament.id,
          name: workspace.tournament.name,
          status: workspace.pools.length
            ? "pools_generated"
            : "registrations_closed",
          pools: workspace.pools,
        })),
      );
      setPoolSource(
        createPlanningLabPoolSource(
          tournaments,
          simulatedWorkspaces,
          (changed) => {
            setPublicationWorkspaces((current) =>
              current.map((item) =>
                item.tournamentId === changed.tournamentId ? changed : item,
              ),
            );
            setResult((current) =>
              current &&
              JSON.stringify(
                current.poolsByTournament.get(changed.tournamentId),
              ) === JSON.stringify(changed.pools)
                ? current
                : null,
            );
            setPublishedResult(null);
            setPublicationError("");
          },
        ),
      );
      setSnapshots(loaded);
      setResult(simulation);
      setView(calculate ? "planning" : "pools");
    } catch (reason) {
      setError(
        reason instanceof Error ? reason.message : "Simulation impossible.",
      );
    } finally {
      setBusy(false);
      setStage("");
    }
  };

  const runSavedPools = async () => {
    if (!poolSource || busy || snapshots.length === 0) return;
    if (draftRef.current?.pending) {
      setPlanningError(
        "Terminez le chargement ou l’enregistrement des poules avant le calcul.",
      );
      return;
    }
    const draft = draftRef.current;
    setView("planning");
    setBusy(true);
    setPlanningError("");
    setPublicationError("");
    setError("");
    setEditingMatchId(null);
    setEditMessage("");
    setResult(null);
    setPublishedResult(null);
    try {
      setStage("Vérification des compositions simulées…");
      const workspaces = await Promise.all(
        snapshots.map((snapshot) => poolSource.get(snapshot.input.id)),
      );
      const fixedPools = selectLabTestPools(
        workspaces.map((workspace) => ({
          tournamentId: workspace.tournament.id,
          pools: workspace.pools,
        })),
        draft,
      );
      const missing = workspaces.filter(
        (workspace) => !fixedPools.get(workspace.tournament.id)?.length,
      );
      if (missing.length) {
        throw new Error(
          "Générez d’abord les poules de : " +
            missing.map((workspace) => workspace.tournament.name).join(", ") +
            ".",
        );
      }
      setStage("Calcul du planning global sans modifier les compositions…");
      const simulation = await calculateInWorker(
        snapshots.map((snapshot) => snapshot.input),
        fixedPools,
      );
      setResult(simulation);
      setPublicationDate("");
      setPublicationResource("");
    } catch (reason) {
      setPlanningError(
        reason instanceof Error ? reason.message : "Simulation impossible.",
      );
    } finally {
      setBusy(false);
      setStage("");
    }
  };

  const publicationCheck = inspectLabPublication(
    result,
    publicationWorkspaces,
    activeDraft,
  );

  const publishSimulation = async () => {
    if (!result || !poolSource || busy || published || !publicationCheck.ready)
      return;
    setBusy(true);
    setPublicationError("");
    try {
      const workspaces = await Promise.all(
        snapshots.map((snapshot) => poolSource.get(snapshot.input.id)),
      );
      const check = inspectLabPublication(
        result,
        workspaces.map((workspace) => ({
          tournamentId: workspace.tournament.id,
          name: workspace.tournament.name,
          status: workspace.tournament.status,
          pools: workspace.pools,
        })),
        draftRef.current,
      );
      if (!check.ready) {
        throw new Error(
          "Les conditions de publication ne sont plus remplies. Vérifiez les poules et le planning.",
        );
      }
      assertLabPublicationReady(
        result,
        new Map(
          workspaces.map((workspace) => [
            workspace.tournament.id,
            workspace.pools,
          ]),
        ),
      );
      setPublishedResult(result);
      setView("publication");
    } catch (reason) {
      setPublicationError(
        reason instanceof Error
          ? reason.message
          : "Publication fictive impossible.",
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
  const chronological = (published ? result.proposal.assignments : [])
    .flatMap((assignment) => {
      const match = result?.matches.find(
        (item) => item.id === assignment.matchId,
      );
      const slot = slotById.get(assignment.slotId);
      if (!match || !slot) return [];
      return [{ match, slot }];
    })
    .sort(
      (left, right) =>
        left.slot.date.localeCompare(right.slot.date) ||
        left.slot.startsAt.localeCompare(right.slot.startsAt) ||
        left.slot.resourceName.localeCompare(right.slot.resourceName),
    );
  const publicationDates = [
    ...new Set(chronological.map(({ slot }) => slot.date)),
  ];
  const publicationResources = [
    ...new Set(chronological.map(({ slot }) => slot.resourceName)),
  ];
  const poolOwner = new Map(
    snapshots.flatMap((snapshot) =>
      (result?.poolsByTournament.get(snapshot.input.id) ?? []).map(
        (pool) =>
          [JSON.stringify([snapshot.input.id, pool.key]), snapshot] as const,
      ),
    ),
  );
  const lateHourStats = result ? inspectLabHours(result) : new Map();
  const exclusivelyLateTeams = [...lateHourStats.entries()].filter(
    ([, stats]) => stats.allLate,
  );
  const simulationRows: OverviewMatch[] = (result?.matches ?? [])
    .flatMap((match) => {
      const snapshot = poolOwner.get(match.poolId);
      const slot = slotById.get(assignmentByMatch.get(match.id) ?? "");
      if (!snapshot || !slot) return [];
      const series = snapshot.planning.series.find(
        (item) => item.id === match.seriesId,
      );
      return [
        {
          id: match.id,
          tournamentId: snapshot.input.id,
          tournamentName: snapshot.planning.tournament.name,
          date: slot.date,
          startsAt: slot.startsAt.slice(0, 5),
          endsAt: slot.endsAt.slice(0, 5),
          installation: slot.resourceName,
          series: series?.name ?? "Série",
          color: series?.color,
          teamA: teamLabels.get(match.teamAId) ?? "Équipe A",
          teamB: teamLabels.get(match.teamBId) ?? "Équipe B",
          state: published ? ("published" as const) : ("provisional" as const),
        },
      ];
    })
    .sort(
      (a, b) =>
        a.date.localeCompare(b.date) ||
        a.startsAt.localeCompare(b.startsAt) ||
        a.installation.localeCompare(b.installation),
    );
  const missingSimulationMatches = (result?.matches ?? []).filter(
    (match) => !assignmentByMatch.has(match.id),
  );
  const editingMatch = result?.matches.find(
    (match) => match.id === editingMatchId,
  );
  const currentSlotId = editingMatch
    ? (assignmentByMatch.get(editingMatch.id) ?? "")
    : "";
  const moveChoices = useMemo(
    () =>
      result && editingMatchId
        ? listLabMoveOptions(result, editingMatchId)
        : null,
    [result, editingMatchId],
  );
  const earlyOptions = useMemo(
    () =>
      result && lateDiagnosticTeam
        ? inspectLabEarlyOptions(result, lateDiagnosticTeam)
        : [],
    [result, lateDiagnosticTeam],
  );
  const chosenMove = moveChoices?.options.find(
    (option) => option.slotId === targetSlotId,
  );
  const describeSlot = (id: string) => {
    const slot = slotById.get(id);
    return slot
      ? `${slot.date} · ${slot.startsAt.slice(0, 5)} – ${slot.endsAt.slice(0, 5)} · ${slot.resourceName}`
      : "Créneau inconnu";
  };
  const describeExchange = (matchId: string | null) => {
    const row = simulationRows.find((match) => match.id === matchId);
    if (!row) return "Rencontre à échanger non identifiée";
    return `${row.series} · ${row.teamA} — ${row.teamB}`;
  };
  const openMatch = (matchId: string) => {
    if (busy) return;
    setEditingMatchId(matchId);
    setTargetSlotId(assignmentByMatch.get(matchId) ?? "");
    setEditError("");
    setEditMessage("");
  };
  const applyManualAssignment = () => {
    if (!result || !editingMatch || busy || targetSlotId === currentSlotId)
      return;
    setEditError("");
    try {
      if (targetSlotId && !chosenMove)
        throw new Error("Choisissez une solution compatible.");
      if (
        chosenMove?.fairnessWarnings.length &&
        !window.confirm(
          "Cette solution place une partie supplémentaire mais dégrade la répartition des horaires de certaines équipes. Continuer ?",
        )
      )
        return;
      const updated = chosenMove
        ? applyLabMoveOption(result, editingMatch.id, chosenMove)
        : changeLabAssignment(result, editingMatch.id, null);
      if (
        published &&
        !window.confirm(
          "Ce déplacement annule la publication fictive ainsi que les résultats et phases finales simulés. Continuer ?",
        )
      )
        return;
      setPublishedResult(null);
      setResult(updated);
      setPublicationError("");
      setEditMessage(
        chosenMove?.swapMatchId
          ? "Échange fictif effectué. Les deux parties et le planning global ont été contrôlés."
          : "Modification fictive enregistrée. Le planning global a été contrôlé.",
      );
      setEditingMatchId(null);
    } catch (reason) {
      setEditError(
        reason instanceof Error ? reason.message : "Déplacement impossible.",
      );
    }
  };
  const unidentified = snapshots.reduce(
    (sum, item) => sum + item.unidentifiedTeamCount,
    0,
  );
  const pending = snapshots.reduce(
    (sum, item) => sum + item.pools.tournament.pendingCount,
    0,
  );

  return (
    <section className="admin-page planning-lab">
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
      <div className="planning-lab__banner" role="status">
        <strong>MODE SIMULATION — Super Admin</strong>
        <span>
          Les modifications restent dans cette page. Aucun enregistrement
          officiel, aucun paiement ni notification.
        </span>
      </div>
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
          onClick={() => void run(true)}
        >
          {busy ? "Traitement en cours…" : "Lancer la simulation automatique"}
        </button>{" "}
        <button
          type="button"
          disabled={busy || selected.length === 0}
          onClick={() => void run(false)}
        >
          Préparer l’espace de test (sans calcul)
        </button>{" "}
        <button type="button" disabled={busy} onClick={reset}>
          Réinitialiser la simulation
        </button>
      </div>
      {busy && <p role="status">{stage}</p>}
      {calculating && (
        <button type="button" onClick={() => cancelCalculation.current?.()}>
          Annuler le calcul
        </button>
      )}
      {poolSource && (
        <>
          <nav
            className="planning-lab__tabs"
            aria-label="Onglets de simulation"
          >
            {(
              [
                ["dashboard", "Tableau de bord"],
                ["teams", "Équipes"],
                ["pools", "Poules"],
                ["planning", "Programmation"],
                ["publication", "Publication"],
                ["results", "Résultats"],
                ["rankings", "Classements"],
                ["finals", "Phases finales"],
              ] as const
            ).map(([id, label]) => (
              <button
                key={id}
                type="button"
                aria-pressed={view === id}
                disabled={busy}
                onClick={() => setView(id)}
              >
                {label}
              </button>
            ))}
          </nav>
          {view === "dashboard" && (
            <div className="admin-card">
              <h2>Session de test</h2>
              <p>
                {snapshots.length} tournoi(s) · {poolTeams.length} équipes
                acceptées
              </p>
              <p>
                {pending} équipe(s) en attente exclues de la copie de travail.
              </p>
              <p>
                Les inscriptions sont considérées fermées uniquement dans cette
                simulation.
              </p>
            </div>
          )}
          {view === "teams" && (
            <div className="admin-card">
              <h2>Équipes acceptées — consultation</h2>
              {snapshots.map((snapshot) => (
                <section key={snapshot.input.id}>
                  <h3>{snapshot.pools.tournament.name}</h3>
                  {snapshot.pools.series.map((series) => (
                    <details key={series.id}>
                      <summary>
                        {series.name} · {series.acceptedCount} équipes
                      </summary>
                      <ul>
                        {snapshot.pools.teams
                          .filter((team) => team.seriesId === series.id)
                          .map((team) => (
                            <li key={team.id}>
                              {team.players
                                .map(
                                  (player) =>
                                    `${player.nickname?.trim() || `${player.firstName} ${player.lastName}`} (${displayPoolClubName(player.clubName) || "Club non renseigné"})`,
                                )
                                .join(" / ")}
                            </li>
                          ))}
                      </ul>
                    </details>
                  ))}
                </section>
              ))}
            </div>
          )}
          <div hidden={view !== "pools"}>
            <TournamentPoolsWorkspace
              source={poolSource}
              simulation
              onDraftChange={onDraftChange}
              onTestPlanning={() => void runSavedPools()}
            />
          </div>
          {view === "publication" && (
            <div className="admin-card planning-lab__publication">
              <h2>Publication fictive du planning</h2>
              <p>
                Cette action change uniquement l’état de la simulation. Aucune
                partie officielle, réservation ou notification n’est créée.
              </p>
              <p role="status">
                {published
                  ? "Planning publié dans le laboratoire"
                  : "Planning non publié dans le laboratoire"}
              </p>
              {!published && (
                <>
                  <div className="planning-lab__publication-checks">
                    <h3>Contrôles avant publication</h3>
                    {publicationCheck.pools.map((pool) => (
                      <div
                        key={pool.tournamentId}
                        className="planning-lab__check"
                        data-ready={pool.validated && !pool.dirty}
                      >
                        <span
                          className="planning-lab__check-icon"
                          aria-hidden="true"
                        >
                          {pool.validated && !pool.dirty ? "✓" : "!"}
                        </span>
                        <div>
                          <strong>{pool.name}</strong>
                          <small>
                            {pool.dirty
                              ? "Modifications non enregistrées : enregistrez puis validez les poules."
                              : pool.validated
                                ? "Poules enregistrées et validées."
                                : pool.pools.length
                                  ? "Poules non validées : enregistrez si nécessaire puis validez."
                                  : "Aucune poule : générez une composition."}
                          </small>
                        </div>
                        {(!pool.validated || pool.dirty) && (
                          <button
                            type="button"
                            disabled={busy}
                            onClick={() => setView("pools")}
                          >
                            Aller aux poules
                          </button>
                        )}
                      </div>
                    ))}
                    {[
                      {
                        id: "complete",
                        ok: publicationCheck.complete,
                        label: result
                          ? `${publicationCheck.scheduledCount}/${publicationCheck.totalCount} parties programmées`
                          : "Aucun planning calculé",
                        detail: publicationCheck.complete
                          ? "Toutes les rencontres sont placées."
                          : "Calculez un planning complet pour la composition actuelle.",
                      },
                      {
                        id: "coherent",
                        ok: publicationCheck.coherent,
                        label: "Cohérence du planning",
                        detail: publicationCheck.coherent
                          ? "Aucun conflit détecté par le contrôle du moteur."
                          : "Un planning vérifié est nécessaire.",
                      },
                      {
                        id: "composition",
                        ok: publicationCheck.compositionMatches,
                        label: "Composition des poules conforme",
                        detail: publicationCheck.compositionMatches
                          ? "Le planning correspond aux poules enregistrées."
                          : "Enregistrez la composition retenue puis recalculez si nécessaire.",
                      },
                    ].map((check) => (
                      <div
                        key={check.id}
                        className="planning-lab__check"
                        data-ready={check.ok}
                      >
                        <span
                          className="planning-lab__check-icon"
                          aria-hidden="true"
                        >
                          {check.ok ? "✓" : "!"}
                        </span>
                        <div>
                          <strong>{check.label}</strong>
                          <small>{check.detail}</small>
                        </div>
                        {!check.ok && (
                          <button
                            type="button"
                            disabled={busy}
                            onClick={() => setView("planning")}
                          >
                            Voir la programmation
                          </button>
                        )}
                      </div>
                    ))}
                  </div>
                  {unidentified > 0 && (
                    <p
                      className="planning-lab__publication-warning"
                      role="status"
                    >
                      {unidentified} équipe(s) avec des identités incomplètes :
                      le contrôle des conflits de joueurs ne peut pas être
                      exhaustif.
                    </p>
                  )}
                  {activeDraft?.pending && (
                    <p role="status">
                      Une opération sur les poules est en cours.
                    </p>
                  )}
                  {publicationError && (
                    <p className="planning-lab__publication-error" role="alert">
                      {publicationError}
                    </p>
                  )}
                  <p
                    className="planning-lab__publication-status"
                    data-ready={publicationCheck.ready}
                    role="status"
                  >
                    {publicationCheck.ready
                      ? "Planning prêt à être publié fictivement."
                      : "Publication impossible : corrigez les conditions signalées ci-dessus."}
                  </p>
                  <button
                    className="planning-lab__publish-button"
                    type="button"
                    disabled={busy || !publicationCheck.ready}
                    onClick={() => void publishSimulation()}
                  >
                    {busy ? "Contrôle en cours…" : "Simuler la publication"}
                  </button>
                </>
              )}
              {published && (
                <>
                  <button
                    type="button"
                    disabled={busy}
                    onClick={() => setPublishedResult(null)}
                  >
                    Annuler la publication fictive
                  </button>
                  <div className="planning-lab__publication-filters">
                    <label>
                      Date
                      <select
                        value={publicationDate}
                        onChange={(event) =>
                          setPublicationDate(event.target.value)
                        }
                      >
                        <option value="">Toutes les dates</option>
                        {publicationDates.map((date) => (
                          <option key={date} value={date}>
                            {date}
                          </option>
                        ))}
                      </select>
                    </label>
                    <label>
                      Installation
                      <select
                        value={publicationResource}
                        onChange={(event) =>
                          setPublicationResource(event.target.value)
                        }
                      >
                        <option value="">Toutes les installations</option>
                        {publicationResources.map((resource) => (
                          <option key={resource} value={resource}>
                            {resource}
                          </option>
                        ))}
                      </select>
                    </label>
                  </div>
                  <div className="planning-lab__published-matches">
                    {chronological
                      .filter(
                        ({ slot }) =>
                          (!publicationDate || slot.date === publicationDate) &&
                          (!publicationResource ||
                            slot.resourceName === publicationResource),
                      )
                      .map(({ match, slot }) => (
                        <article key={match.id}>
                          <strong>
                            {slot.date} · {slot.startsAt.slice(0, 5)} ·{" "}
                            {slot.resourceName}
                          </strong>
                          <span>
                            {teamLabels.get(match.teamAId)} /{" "}
                            {teamLabels.get(match.teamBId)}
                          </span>
                          <small>
                            {
                              snapshots
                                .flatMap((snapshot) => snapshot.pools.series)
                                .find((series) => series.id === match.seriesId)
                                ?.name
                            }
                          </small>
                        </article>
                      ))}
                  </div>
                </>
              )}
            </div>
          )}
          {(view === "results" || view === "rankings" || view === "finals") &&
            !published && (
              <div className="admin-card">
                <h2>Résultats simulés</h2>
                <p>
                  Publiez d’abord le planning dans le laboratoire pour saisir
                  des scores fictifs.
                </p>
              </div>
            )}
          {published && result && (
            <div
              hidden={
                view !== "results" && view !== "rankings" && view !== "finals"
              }
            >
              <PlanningLabResults
                result={result}
                view={
                  view === "finals"
                    ? "finals"
                    : view === "rankings"
                      ? "rankings"
                      : "results"
                }
                finalConfigs={finalConfigs}
                finalAvailability={finalAvailability}
                finalAvailabilityError={finalAvailabilityError}
                seriesNames={
                  new Map(
                    snapshots.flatMap((snapshot) =>
                      snapshot.pools.series.map(
                        (series) => [series.id, series.name] as const,
                      ),
                    ),
                  )
                }
                rulesByTournament={sportingRules}
                tournamentNames={
                  new Map(
                    snapshots.map((snapshot) => [
                      snapshot.input.id,
                      snapshot.pools.tournament.name,
                    ]),
                  )
                }
                teamLabels={teamLabels}
              />
            </div>
          )}
          {view === "planning" && (
            <div className="admin-card">
              <h2>Programmation expérimentale</h2>
              <p>
                Le calcul conserve les compositions actuelles, y compris les
                échanges non enregistrés du tournoi ouvert dans l’onglet Poules.
                Les autres tournois utilisent leur composition enregistrée. La
                validation des poules n’est nécessaire que pour publier
                fictivement.
              </p>
              {activeDraft?.dirty && (
                <p role="status">
                  Les modifications non enregistrées de ce tournoi sont incluses
                  dans le test.
                </p>
              )}
              <button
                type="button"
                disabled={busy || activeDraft?.pending}
                onClick={() => void runSavedPools()}
              >
                {busy
                  ? "Calcul en cours…"
                  : "Tester la faisabilité du planning"}
              </button>
              {busy && <p role="status">{stage}</p>}
              {calculating && (
                <button
                  type="button"
                  onClick={() => cancelCalculation.current?.()}
                >
                  Annuler le calcul
                </button>
              )}
              {planningError && (
                <p
                  role="alert"
                  style={{
                    color: "var(--admin-ink, #b91c1c)",
                    fontWeight: 600,
                  }}
                >
                  ⚠ {planningError}
                </p>
              )}
              {!result && !busy && (
                <p>Aucun planning calculé pour la composition actuelle.</p>
              )}
            </div>
          )}
        </>
      )}
      {view === "planning" && result && (
        <div className="admin-card admin-tournament-planning">
          <h2>Résultat expérimental</h2>
          <p>
            {result.proposal.quality.scheduledMatches} /{" "}
            {result.proposal.quality.totalMatches} parties placées ·{" "}
            {result.proposal.quality.completionRate} %
          </p>
          <details className="planning-missing">
            <summary>
              Rythme hebdomadaire :{" "}
              {
                [...lateHourStats.values()].filter(
                  (stats) => stats.weeklyExcess > 0,
                ).length
              }{" "}
              équipe(s) avec plusieurs parties dans une semaine
            </summary>
            <p>
              Objectif : une partie par semaine (du lundi au dimanche). Deux
              parties le même jour sont interdites.
            </p>
            {result.proposal.weeklySearch && (
              <>
                <p>
                  Recherche stricte :{" "}
                  {result.proposal.weeklySearch.strictScheduled} /{" "}
                  {result.proposal.weeklySearch.totalMatches} parties placées,
                  sans dépasser une partie par semaine.
                </p>
                {result.proposal.weeklySearch.unavoidableTeamIds.length > 0 && (
                  <p>
                    Rythme strict impossible pour les équipes suivantes avec
                    leurs créneaux communs actuels :{" "}
                    {result.proposal.weeklySearch.unavoidableTeamIds
                      .map((id) => teamLabels.get(id) ?? "Équipe inconnue")
                      .join(" ; ")}
                    .
                  </p>
                )}
                {result.proposal.weeklySearch.strictScheduled <
                  result.proposal.weeklySearch.totalMatches && (
                  <p>
                    La recherche est limitée : les autres exceptions ne prouvent
                    pas que le planning strict est impossible.
                  </p>
                )}
              </>
            )}
            <ul>
              {[...lateHourStats.entries()]
                .filter(([, stats]) => stats.weeklyExcess > 0)
                .map(([id, stats]) => (
                  <li key={id}>
                    {teamLabels.get(id) ?? "Équipe inconnue"} :{" "}
                    {stats.weeklyExcess} partie(s) au-delà du rythme idéal
                  </li>
                ))}
            </ul>
          </details>
          <details className="planning-missing">
            <summary>
              Horaires tardifs (21 h et après) : {exclusivelyLateTeams.length}{" "}
              équipe(s) jouant toutes leurs parties tard
            </summary>
            {result.proposal.lateHourComparison && (
              <p>
                Avant optimisation : {result.proposal.lateHourComparison.before}{" "}
                · Après optimisation :{" "}
                {result.proposal.lateHourComparison.after} équipe(s).
                Comparaison sur la même composition de poules, sans modifier le
                nombre de rencontres placées.
              </p>
            )}
            <p>
              Seules les équipes ayant au moins deux parties et dont toutes les
              rencontres sont placées sont comptées ici. Les disponibilités et
              la réalisation du planning restent prioritaires.
            </p>
            {exclusivelyLateTeams.length > 0 ? (
              <ul>
                {exclusivelyLateTeams.map(([id, stats]) => {
                  const match = result.matches.find(
                    (item) => item.teamAId === id || item.teamBId === id,
                  );
                  const snapshot = match ? poolOwner.get(match.poolId) : null;
                  const series = snapshot?.planning.series.find(
                    (item) => item.id === match?.seriesId,
                  );
                  return (
                    <li key={id}>
                      {teamLabels.get(id) ?? "Équipe inconnue"} —{" "}
                      {snapshot?.planning.tournament.name ?? "Tournoi"} —{" "}
                      {series?.name ?? "Série"} : {stats.late}/{stats.total}{" "}
                      parties tardives{" "}
                      <button
                        type="button"
                        aria-expanded={lateDiagnosticTeam === id}
                        onClick={() =>
                          setLateDiagnosticTeam((current) =>
                            current === id ? null : id,
                          )
                        }
                      >
                        Analyser les créneaux avant 21 h
                      </button>
                      {lateDiagnosticTeam === id && (
                        <ul>
                          {earlyOptions.map((option) => (
                            <li key={option.matchId}>
                              {teamLabels.get(option.opponentId) ??
                                "Adversaire"}{" "}
                              :{" "}
                              {option.commonCount === 0
                                ? "Aucun créneau commun avant 21 h."
                                : `${option.commonCount} créneau(x) commun(s) avant 21 h ; ${option.directCount} déplacement(s), ${option.swapCount} échange(s) autorisé(s).`}
                              {option.commonCount > 0 && !option.bestOption && (
                                <span>
                                  {" "}
                                  Aucune solution simple respectant toutes les
                                  contraintes actuelles ({
                                    option.conflictCount
                                  }{" "}
                                  conflit(s), {option.fairnessCount} refus liés
                                  à l’équité). Une réorganisation plus large
                                  peut rester possible.
                                </span>
                              )}
                              {option.bestOption && (
                                <button
                                  type="button"
                                  onClick={() => {
                                    setPlanningPanel("calendar");
                                    openMatch(option.matchId);
                                    setTargetSlotId(option.bestOption!.slotId);
                                  }}
                                >
                                  Voir {describeSlot(option.bestOption.slotId)}
                                </button>
                              )}
                            </li>
                          ))}
                        </ul>
                      )}
                    </li>
                  );
                })}
              </ul>
            ) : (
              <p>Aucune équipe entièrement programmée dans ce cas.</p>
            )}
          </details>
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
          <div className="admin-tournament-planning__metrics">
            {(
              [
                ["Rencontres", result.matches.length, "calendar"],
                ["Planifiées", simulationRows.length, "calendar"],
                ["À placer", missingSimulationMatches.length, "missing"],
                [
                  "Réalisation",
                  result.proposal.quality.completionRate + " %",
                  "diagnostics",
                ],
              ] as const
            ).map(([label, value, target]) => (
              <button
                key={label}
                type="button"
                className="admin-card planning-metric"
                data-attention={
                  target === "missing" && missingSimulationMatches.length > 0
                }
                onClick={() => setPlanningPanel(target)}
              >
                <span>{label}</span>
                <strong>{value}</strong>
              </button>
            ))}
          </div>
          <div className="planning-shortcuts">
            <button type="button" onClick={() => setView("pools")}>
              Poules simulées
            </button>
            <button type="button" onClick={() => setView("publication")}>
              Publication fictive
            </button>
          </div>
          <nav
            className="planning-workspace-tabs"
            aria-label="Programmation simulée"
          >
            {(
              [
                ["calendar", "Calendrier"],
                ["missing", `À placer (${missingSimulationMatches.length})`],
                ["diagnostics", "Diagnostics"],
                ["pools", "Détail des poules"],
              ] as const
            ).map(([id, label]) => (
              <button
                key={id}
                type="button"
                aria-pressed={planningPanel === id}
                onClick={() => setPlanningPanel(id)}
              >
                {label}
              </button>
            ))}
          </nav>
          {planningPanel === "calendar" && (
            <section className="planning-global">
              <p>
                Cliquez sur une carte pour déplacer la rencontre dans la
                simulation. Les créneaux communs et les conflits des deux
                tournois sont contrôlés avant modification.
              </p>
              <PlanningOverviewCalendar
                rows={simulationRows}
                simulation
                selectedMatchId={editingMatchId}
                onSelectMatch={(row) => openMatch(row.id)}
              />
            </section>
          )}
          {planningPanel === "missing" && (
            <section className="planning-missing">
              <h3>Rencontres restant à placer</h3>
              {missingSimulationMatches.length === 0 && (
                <p>Toutes les rencontres sont placées.</p>
              )}
              {missingSimulationMatches.map((match) => (
                <button
                  key={match.id}
                  type="button"
                  className="planning-missing__match"
                  data-risk="warning"
                  onClick={() => openMatch(match.id)}
                >
                  <span>
                    <small>
                      {poolOwner.get(match.poolId)?.planning.tournament.name} ·{" "}
                      {
                        poolOwner
                          .get(match.poolId)
                          ?.planning.series.find(
                            (item) => item.id === match.seriesId,
                          )?.name
                      }
                    </small>
                    <strong>
                      {teamLabels.get(match.teamAId)} —{" "}
                      {teamLabels.get(match.teamBId)}
                    </strong>
                  </span>
                  <span>Non programmée · Placer</span>
                </button>
              ))}
            </section>
          )}
          {editMessage && (
            <p role="status" className="planning-edit-success">
              {editMessage}
            </p>
          )}
          {editingMatch && (
            <aside className="admin-card planning-match-editor">
              <header>
                <div>
                  <p>
                    Déplacement fictif ·{" "}
                    {
                      poolOwner.get(editingMatch.poolId)?.planning.tournament
                        .name
                    }
                  </p>
                  <h2>
                    {teamLabels.get(editingMatch.teamAId)} —{" "}
                    {teamLabels.get(editingMatch.teamBId)}
                  </h2>
                  <p>
                    {currentSlotId
                      ? (() => {
                          const slot = slotById.get(currentSlotId);
                          return slot
                            ? `${slot.date} · ${slot.startsAt.slice(0, 5)} · ${slot.resourceName}`
                            : "Créneau actuel inconnu";
                        })()
                      : "Rencontre non programmée"}
                  </p>
                </div>
                <button
                  type="button"
                  aria-label="Fermer l’éditeur"
                  onClick={() => setEditingMatchId(null)}
                >
                  ×
                </button>
              </header>
              <div className="planning-move-summary" role="status">
                <strong>
                  {moveChoices?.options.filter((option) => !option.swapMatchId)
                    .length ?? 0}{" "}
                  déplacement(s) direct(s) ·{" "}
                  {moveChoices?.options.filter((option) => option.swapMatchId)
                    .length ?? 0}{" "}
                  échange(s) possible(s)
                </strong>
                <small>
                  {moveChoices?.conflictCount ?? 0} créneau(x) écarté(s) pour
                  conflit ou échange impossible ·{" "}
                  {moveChoices?.fairnessCount ?? 0} écarté(s) pour préserver
                  l’équité.
                </small>
              </div>
              <label>
                Choisir une solution contrôlée
                <select
                  value={targetSlotId}
                  disabled={busy}
                  onChange={(event) => {
                    setTargetSlotId(event.target.value);
                    setEditError("");
                  }}
                >
                  {currentSlotId && (
                    <option value={currentSlotId}>
                      Conserver le créneau actuel
                    </option>
                  )}
                  <option value="">Non programmée</option>
                  <optgroup label="Déplacements directs">
                    {moveChoices?.options
                      .filter((option) => !option.swapMatchId)
                      .map((option) => (
                        <option key={option.slotId} value={option.slotId}>
                          {describeSlot(option.slotId)}
                          {option.fairnessWarnings.length
                            ? " · Équité à vérifier"
                            : ""}
                        </option>
                      ))}
                  </optgroup>
                  <optgroup label="Échanges de deux parties">
                    {moveChoices?.options
                      .filter((option) => option.swapMatchId)
                      .map((option) => (
                        <option key={option.slotId} value={option.slotId}>
                          {describeSlot(option.slotId)} ·{" "}
                          {describeExchange(option.swapMatchId)}
                        </option>
                      ))}
                  </optgroup>
                </select>
              </label>
              {chosenMove && (
                <div className="planning-move-preview">
                  <strong>
                    {chosenMove.swapMatchId
                      ? "Échange atomique de deux rencontres"
                      : "Déplacement direct"}
                  </strong>
                  <span>
                    {teamLabels.get(editingMatch.teamAId)} —{" "}
                    {teamLabels.get(editingMatch.teamBId)} →{" "}
                    {describeSlot(chosenMove.slotId)}
                  </span>
                  {chosenMove.swapMatchId &&
                    chosenMove.returnSlotId &&
                    (() => {
                      const counterpart = result?.matches.find(
                        (match) => match.id === chosenMove.swapMatchId,
                      );
                      return counterpart ? (
                        <span>
                          {describeExchange(counterpart.id)} →{" "}
                          {describeSlot(chosenMove.returnSlotId!)}
                        </span>
                      ) : null;
                    })()}
                  {chosenMove.fairnessWarnings.length ? (
                    <span role="alert">
                      Attention : placement supplémentaire avec dégradation de
                      l’équité pour {chosenMove.fairnessWarnings.length}{" "}
                      équipe(s).
                    </span>
                  ) : (
                    <span>
                      ✓ Aucun conflit détecté et pas de dégradation des critères
                      d’équité par équipe.
                    </span>
                  )}
                  <small>
                    Excès d’horaires tardifs (21h et après) :{" "}
                    {chosenMove.lateDelta > 0 ? "+" : ""}
                    {chosenMove.lateDelta} · Concentration sur une journée :{" "}
                    {chosenMove.dayDelta > 0 ? "+" : ""}
                    {chosenMove.dayDelta} · Excès hebdomadaire :{" "}
                    {chosenMove.weeklyDelta > 0 ? "+" : ""}
                    {chosenMove.weeklyDelta}. Les autres rencontres restent
                    inchangées.
                  </small>
                </div>
              )}
              {moveChoices?.options.length === 0 && (
                <p>
                  Aucune solution directe ou échange simple ne préserve les
                  contraintes du planning. La rencontre actuelle est conservée.
                </p>
              )}
              {targetSlotId === "" && currentSlotId && (
                <p role="alert">
                  Attention : déprogrammer rend le planning incomplet. Aucune
                  autre rencontre ne sera déplacée.
                </p>
              )}
              <p>
                Les solutions tiennent compte des disponibilités, du terrain,
                des joueurs communs et du repos minimum. Les échanges sont
                validés ensemble, jamais séparément.
              </p>
              {editError && (
                <p role="alert" className="planning-editor-error">
                  {editError}
                </p>
              )}
              {published && (
                <p>
                  Un déplacement annule la publication et les résultats fictifs.
                </p>
              )}
              <button
                type="button"
                className="planning-edit-apply"
                disabled={
                  busy ||
                  currentSlotId === targetSlotId ||
                  (!!targetSlotId && !chosenMove)
                }
                onClick={applyManualAssignment}
              >
                {chosenMove?.swapMatchId
                  ? "Échanger dans la simulation"
                  : "Appliquer dans la simulation"}
              </button>
            </aside>
          )}
          {planningPanel === "diagnostics" && (
            <section className="planning-missing">
              <h3>Contrôles du moteur</h3>
              <p>
                {result.validation.valid
                  ? "Aucun conflit détecté par le contrôle du moteur."
                  : "Le contrôle du moteur a détecté des incohérences."}
              </p>
              <p>
                Qualité : {result.proposal.quality.score}/100 ·{" "}
                {missingSimulationMatches.length} rencontre(s) non placée(s).
              </p>
              {[
                ...result.proposal.diagnostics,
                ...result.validation.diagnostics,
              ].map((diagnostic, index) => (
                <p key={index}>{diagnostic.message}</p>
              ))}
            </section>
          )}
          {planningPanel === "pools" &&
            snapshots.map((snapshot) => (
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
                        {
                          getPoolClubMetric(pool, affiliations)
                            .duplicatePairCount
                        }{" "}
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
                                  {player.nickname?.trim() ||
                                    `${player.firstName} ${player.lastName}`}{" "}
                                  (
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
