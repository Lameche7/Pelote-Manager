import { useEffect, useMemo, useState } from "react";
import {
  adminTournamentPoolService,
  type TournamentPoolTeam,
  type TournamentPoolWorkspace,
} from "@/features/admin/tournaments/services/adminTournamentPoolService";
import {
  createPlatformTournamentAdminService,
  tournamentAdminService,
  type TournamentSummary,
} from "@/features/admin/tournaments/services/tournamentAdminService";
import {
  buildClubAffiliationMap,
  buildCompatibilityMap,
  commonSlots,
  displayPoolClubName,
  generateOptimizedPools,
  getPoolClubMetric,
  getPoolMetric,
  getSeriesClubMetric,
  getSeriesMetric,
  movePoolTeam,
  poolSizesAreValidFor,
  poolSizesFor,
  swapPoolTeams,
  type PoolDraft,
} from "@/features/tournaments/domain/poolEngine";
import "./AdminTournamentPoolsPage.css";

const statusLabels: Record<string, string> = {
  preparation: "Préparation",
  configuration: "Configuration",
  registrations_open: "Inscriptions ouvertes",
  registrations_closed: "Inscriptions fermées",
  pools_generated: "Poules générées",
  pools_validated: "Poules validées",
  planning_generated: "Planning généré",
  planning_published: "Planning publié",
  in_progress: "En cours",
  completed: "Terminé",
  archived: "Archivé",
  cancelled: "Annulé",
};

type PoolCounts = {
  3: number;
  4: number;
  5: number;
  6: number;
};

const emptyPoolCounts = (): PoolCounts => ({ 3: 0, 4: 0, 5: 0, 6: 0 });

const poolCountsFromSizes = (sizes: readonly number[]): PoolCounts => {
  const result = emptyPoolCounts();
  for (const size of sizes) {
    if (size === 3 || size === 4 || size === 5 || size === 6) result[size] += 1;
  }
  return result;
};

const poolSizesFromCounts = (counts: PoolCounts): (3 | 4 | 5 | 6)[] => [
  ...Array.from({ length: Math.max(counts[3], 0) }, () => 3 as const),
  ...Array.from({ length: Math.max(counts[4], 0) }, () => 4 as const),
  ...Array.from({ length: Math.max(counts[5], 0) }, () => 5 as const),
  ...Array.from({ length: Math.max(counts[6], 0) }, () => 6 as const),
];

const formatPoolSizes = (sizes: readonly number[]) => {
  const counts = poolCountsFromSizes(sizes);
  return ([3, 4, 5, 6] as const)
    .filter((size) => counts[size] > 0)
    .map((size) => `${counts[size]} × ${size}`)
    .join(" · ");
};

const poolName = (index: number) => {
  let current = index;
  let result = "";
  do {
    result = String.fromCharCode(65 + (current % 26)) + result;
    current = Math.floor(current / 26) - 1;
  } while (current >= 0);
  return `Poule ${result}`;
};

const teamName = (team: TournamentPoolTeam) =>
  team.players
    .map(
      (player) =>
        player.nickname?.trim() ||
        `${player.firstName} ${player.lastName}`.trim(),
    )
    .join(" / ");

const teamClubs = (team: TournamentPoolTeam) =>
  [...new Set(team.clubNames.map(displayPoolClubName).filter(Boolean))].join(
    " · ",
  ) || "Club non renseigné";

const signature = (pools: PoolDraft[]) =>
  JSON.stringify(
    pools.map((pool) => ({
      seriesId: pool.seriesId,
      displayOrder: pool.displayOrder,
      targetSize: pool.teams.length,
      teams: pool.teams.map((team) => team.teamId),
    })),
  );

const clonePools = (pools: PoolDraft[]) =>
  pools.map((pool) => ({
    ...pool,
    teams: pool.teams.map((team) => ({ ...team })),
  }));

const clubMetricLabel = (
  maxTeamsPerClub: number,
  duplicatePairCount: number,
) =>
  duplicatePairCount === 0
    ? "Clubs parfaitement répartis"
    : `Max ${maxTeamsPerClub} équipes d’un même club · ${duplicatePairCount} rapprochement${duplicatePairCount > 1 ? "s" : ""}`;

export type PoolWorkspaceSource = {
  list: () => Promise<TournamentSummary[]>;
  get: (id: string) => Promise<TournamentPoolWorkspace>;
  save: (id: string, pools: PoolDraft[]) => Promise<unknown>;
  validate: (id: string) => Promise<unknown>;
  reopen: (id: string) => Promise<unknown>;
};

export function AdminTournamentPoolsPage({
  scopedClubId,
}: {
  scopedClubId?: string;
} = {}) {
  const source = useMemo<PoolWorkspaceSource>(() => {
    const tournamentService = scopedClubId
      ? createPlatformTournamentAdminService(scopedClubId)
      : tournamentAdminService;
    return {
      list: () => tournamentService.list(),
      get: (id) => adminTournamentPoolService.get(id, scopedClubId),
      save: (id, pools) =>
        adminTournamentPoolService.save(id, pools, scopedClubId),
      validate: (id) => adminTournamentPoolService.validate(id, scopedClubId),
      reopen: (id) => adminTournamentPoolService.reopen(id, scopedClubId),
    };
  }, [scopedClubId]);

  return <TournamentPoolsWorkspace source={source} />;
}

export type LabPoolDraft = {
  tournamentId: string;
  pools: PoolDraft[];
  dirty: boolean;
  pending: boolean;
};

export function TournamentPoolsWorkspace({
  source,
  simulation = false,
  onDraftChange,
  onTestPlanning,
}: {
  source: PoolWorkspaceSource;
  simulation?: boolean;
  onDraftChange?: (draft: LabPoolDraft | null) => void;
  onTestPlanning?: () => void;
}) {
  const [tournaments, setTournaments] = useState<TournamentSummary[]>([]);
  const [selectedId, setSelectedId] = useState("");
  const [workspace, setWorkspace] = useState<TournamentPoolWorkspace | null>(
    null,
  );
  const [pools, setPools] = useState<PoolDraft[]>([]);
  const [persistedPools, setPersistedPools] = useState<PoolDraft[]>([]);
  const [poolCounts, setPoolCounts] = useState<Record<string, PoolCounts>>({});
  const [activeSeriesId, setActiveSeriesId] = useState("");
  const [onlyClubAlerts, setOnlyClubAlerts] = useState(false);
  const [compact, setCompact] = useState(true);
  const [selectedTeamId, setSelectedTeamId] = useState<string | null>(null);
  const [draggedTeamId, setDraggedTeamId] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");

  const countsForWorkspace = (
    loaded: TournamentPoolWorkspace,
    loadedPools: PoolDraft[],
  ) =>
    Object.fromEntries(
      loaded.series.map((series) => {
        const seriesPools = loadedPools.filter(
          (pool) => pool.seriesId === series.id,
        );
        const sizes =
          seriesPools.length > 0
            ? seriesPools.map((pool) => pool.teams.length)
            : poolSizesFor(series.acceptedCount);
        return [series.id, poolCountsFromSizes(sizes)];
      }),
    );

  const hydrate = (loaded: TournamentPoolWorkspace) => {
    const loadedPools = clonePools(loaded.pools);
    setWorkspace(loaded);
    setPools(loadedPools);
    setPersistedPools(clonePools(loadedPools));
    setPoolCounts(countsForWorkspace(loaded, loadedPools));
    setActiveSeriesId((current) =>
      loaded.series.some((series) => series.id === current)
        ? current
        : (loaded.series[0]?.id ?? ""),
    );
  };

  const refresh = async (tournamentId: string) => {
    const [items, loaded] = await Promise.all([
      source.list(),
      source.get(tournamentId),
    ]);
    setTournaments(items);
    hydrate(loaded);
  };

  useEffect(() => {
    let active = true;
    source
      .list()
      .then(async (items) => {
        if (!active) return;
        setTournaments(items);
        const preferred =
          items.find((item) =>
            [
              "registrations_closed",
              "pools_generated",
              "pools_validated",
            ].includes(item.status),
          ) ?? items[0];
        if (!preferred) return;
        setSelectedId(preferred.id);
        const loaded = await source.get(preferred.id);
        if (active) hydrate(loaded);
      })
      .catch((loadError: unknown) => {
        if (active) {
          setError(
            loadError instanceof Error
              ? loadError.message
              : "Impossible de charger les poules.",
          );
        }
      })
      .finally(() => {
        if (active) setLoading(false);
      });
    return () => {
      active = false;
    };
  }, [source]);

  const teamById = useMemo(
    () => new Map((workspace?.teams ?? []).map((team) => [team.id, team])),
    [workspace?.teams],
  );
  const compatibility = useMemo(
    () => buildCompatibilityMap(workspace?.pairings ?? []),
    [workspace?.pairings],
  );
  const clubAffiliations = useMemo(
    () => buildClubAffiliationMap(workspace?.teams ?? []),
    [workspace?.teams],
  );
  const dirty = signature(pools) !== signature(persistedPools);
  const draftTournamentId = workspace?.tournament.id;
  useEffect(() => {
    onDraftChange?.(
      draftTournamentId
        ? {
            tournamentId: draftTournamentId,
            pools,
            dirty,
            pending: saving || loading,
          }
        : null,
    );
  }, [onDraftChange, draftTournamentId, pools, dirty, saving, loading]);
  const editable =
    workspace?.tournament.status === "registrations_closed" ||
    workspace?.tournament.status === "pools_generated";
  const validated = workspace?.tournament.status === "pools_validated";
  const activeSeries = workspace?.series.find(
    (series) => series.id === activeSeriesId,
  );
  const activePools = pools
    .filter((pool) => pool.seriesId === activeSeriesId)
    .sort((left, right) => left.displayOrder - right.displayOrder);
  const assignedIds = pools.flatMap((pool) =>
    pool.teams.map((team) => team.teamId),
  );
  const assignedSet = new Set(assignedIds);
  const knownTeams = workspace?.teams ?? [];
  const assignedCount = knownTeams.filter((team) =>
    assignedSet.has(team.id),
  ).length;
  const unassignedCount = knownTeams.length - assignedCount;
  const duplicateCount = assignedIds.length - assignedSet.size;
  const invalidPools = pools.filter(
    (pool) =>
      pool.teams.length < 3 ||
      pool.teams.length > 6 ||
      pool.teams.some(
        (team) => teamById.get(team.teamId)?.seriesId !== pool.seriesId,
      ),
  ).length;
  const availabilityAlerts = useMemo(
    () =>
      pools.flatMap((pool) =>
        pool.teams.flatMap((left, index) =>
          pool.teams
            .slice(index + 1)
            .map((right) => ({
              pool,
              left: left.teamId,
              right: right.teamId,
              count: commonSlots(compatibility, left.teamId, right.teamId),
            }))
            .filter((pair) => pair.count <= 2),
        ),
      ),
    [pools, compatibility],
  );
  const impossibleCount = availabilityAlerts.filter(
    (pair) => pair.count === 0,
  ).length;
  const clubAlertCount = pools.filter(
    (pool) => getPoolClubMetric(pool, clubAffiliations).duplicatePairCount > 0,
  ).length;
  const unknownClubCount = knownTeams.filter((team) =>
    team.players.some((player) => !displayPoolClubName(player.clubName)),
  ).length;
  const visiblePools = activePools.filter(
    (pool) =>
      !onlyClubAlerts ||
      getPoolClubMetric(pool, clubAffiliations).duplicatePairCount > 0,
  );
  const activeSeriesIndex = Math.max(
    0,
    workspace?.series.findIndex((series) => series.id === activeSeriesId) ?? 0,
  );
  const stage = workspace?.tournament.status;
  const planningPublished =
    stage === "planning_published" ||
    stage === "in_progress" ||
    stage === "completed" ||
    stage === "archived";
  const poolsValidated =
    stage === "pools_validated" ||
    stage === "planning_generated" ||
    planningPublished;
  const steps = [
    { label: "Génération", done: pools.length > 0 },
    { label: "Enregistrement", done: pools.length > 0 && !dirty },
    { label: "Validation", done: poolsValidated },
    { label: "Planning publié", done: planningPublished },
  ];
  const activePoolCounts = poolCounts[activeSeriesId] ?? emptyPoolCounts();
  const activeRequestedSizes = poolSizesFromCounts(activePoolCounts);
  const activeAssignedCount = activeRequestedSizes.reduce(
    (sum, size) => sum + size,
    0,
  );
  const activeDistributionValid = activeSeries
    ? poolSizesAreValidFor(activeSeries.acceptedCount, activeRequestedSizes)
    : false;
  const activeDistributionTotalClass = activeDistributionValid
    ? "admin-tournament-pools__distribution-total admin-tournament-pools__distribution-total--valid"
    : "admin-tournament-pools__distribution-total admin-tournament-pools__distribution-total--invalid";
  const activeAutomaticSizes = activeSeries
    ? poolSizesFor(activeSeries.acceptedCount)
    : [];

  const exportPoolsAsPdf = (seriesOnly: boolean) => {
    if (!workspace || pools.length === 0) return;
    const printWindow = window.open("", "_blank");
    if (!printWindow) {
      setError("Autorisez les fenêtres de Pilotoki pour exporter les poules.");
      return;
    }
    const doc = printWindow.document;
    doc.title = `Pilotoki - ${simulation ? "SIMULATION - " : ""}Poules - ${workspace.tournament.name}`;
    const style = doc.createElement("style");
    style.textContent = `
      @page { size: A4 portrait; margin: 12mm; }
      body { font: 11pt Arial, sans-serif; color: #17253a; }
      h1 { font-size: 19pt; margin: 0 0 8px; }
      h2 { font-size: 15pt; margin: 18px 0 8px; }
      .pool-grid { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 10px; }
      article { border: 1px solid #bcc9cd; border-radius: 6px; padding: 8px; break-inside: avoid; }
      h3 { margin: 0 0 8px; font-size: 12pt; }
      p { margin: 4px 0; overflow-wrap: anywhere; }
      small { display: block; color: #526371; font-size: 9pt; }
      footer { margin-top: 12px; font-size: 9pt; }
    `;
    doc.head.appendChild(style);
    const heading = doc.createElement("h1");
    heading.textContent = `${simulation ? "SIMULATION — " : ""}${workspace.tournament.name}`;
    doc.body.appendChild(heading);
    const status = doc.createElement("p");
    status.textContent = dirty
      ? "Projet de composition — modifications non enregistrées"
      : poolsValidated
        ? "Composition validée"
        : "Composition enregistrée — non validée";
    doc.body.appendChild(status);
    for (const series of workspace.series) {
      if (seriesOnly && series.id !== activeSeriesId) continue;
      const seriesPools = pools
        .filter((pool) => pool.seriesId === series.id)
        .sort((left, right) => left.displayOrder - right.displayOrder);
      if (seriesPools.length === 0) continue;
      const title = doc.createElement("h2");
      title.textContent = series.name;
      doc.body.appendChild(title);
      const grid = doc.createElement("div");
      grid.className = "pool-grid";
      for (const [index, pool] of seriesPools.entries()) {
        const card = doc.createElement("article");
        const name = doc.createElement("h3");
        name.textContent = `${poolName(index)} · ${pool.teams.length} équipes`;
        card.appendChild(name);
        for (const assignment of pool.teams) {
          const team = teamById.get(assignment.teamId);
          const line = doc.createElement("p");
          line.textContent = team ? teamName(team) : "Équipe introuvable";
          card.appendChild(line);
          if (team) {
            const clubs = doc.createElement("small");
            clubs.textContent = team.players
              .map(
                (player) =>
                  displayPoolClubName(player.clubName) || "Club non renseigné",
              )
              .join(" / ");
            card.appendChild(clubs);
          }
        }
        grid.appendChild(card);
      }
      doc.body.appendChild(grid);
    }
    const footer = doc.createElement("footer");
    footer.textContent =
      "Pilotoki · Document de travail administratif · Aucun envoi aux joueurs";
    doc.body.appendChild(footer);
    printWindow.focus();
    printWindow.print();
  };

  const chooseTournament = async (id: string) => {
    if (
      simulation &&
      dirty &&
      !window.confirm(
        "Les modifications non enregistrées de ce tournoi seront perdues. Continuer ?",
      )
    )
      return;
    setSelectedId(id);
    setWorkspace(null);
    setPools([]);
    setPersistedPools([]);
    setPoolCounts({});
    setActiveSeriesId("");
    setOnlyClubAlerts(false);
    setSelectedTeamId(null);
    setDraggedTeamId(null);
    setLoading(true);
    setError("");
    setMessage("");
    try {
      const loaded = await source.get(id);
      hydrate(loaded);
    } catch (loadError) {
      setError(
        loadError instanceof Error
          ? loadError.message
          : "Impossible de charger les poules.",
      );
    } finally {
      setLoading(false);
    }
  };

  const buildSeriesInputs = () =>
    (workspace?.series ?? []).map((series) => ({
      id: series.id,
      name: series.name,
      teams: (workspace?.teams ?? [])
        .filter((team) => team.seriesId === series.id)
        .map((team) => ({
          id: team.id,
          seriesId: team.seriesId,
          clubNames: team.clubNames,
        })),
    }));

  const autoPoolSizesBySeries = () =>
    Object.fromEntries(
      (workspace?.series ?? []).map((series) => [
        series.id,
        poolSizesFor(series.acceptedCount),
      ]),
    );

  const generate = () => {
    if (!workspace || !editable) return;
    setError("");
    setMessage("");
    if (workspace.tournament.pendingCount > 0) {
      setError(
        `Il reste ${workspace.tournament.pendingCount} équipe${workspace.tournament.pendingCount > 1 ? "s" : ""} en attente. Traitez-les avant de générer les poules.`,
      );
      return;
    }

    try {
      const sizesBySeries = autoPoolSizesBySeries();
      const generated = generateOptimizedPools({
        series: buildSeriesInputs(),
        pairings: workspace.pairings,
        poolSizesBySeries: sizesBySeries,
      });
      setPools(generated);
      setPoolCounts(
        Object.fromEntries(
          Object.entries(sizesBySeries).map(([seriesId, sizes]) => [
            seriesId,
            poolCountsFromSizes(sizes),
          ]),
        ),
      );
      setMessage(
        "Nouvelle proposition : poules de 4 privilégiées, clubs répartis au mieux, puis disponibilités optimisées.",
      );
    } catch (generationError) {
      setError(
        generationError instanceof Error
          ? generationError.message
          : "Impossible de générer les poules.",
      );
    }
  };

  const useAutomaticDistribution = () => {
    if (!activeSeries) return;
    setPoolCounts((current) => ({
      ...current,
      [activeSeries.id]: poolCountsFromSizes(activeAutomaticSizes),
    }));
  };

  const changePoolSizeCount = (size: 3 | 4 | 5 | 6, value: number) => {
    if (!activeSeries) return;
    setPoolCounts((current) => ({
      ...current,
      [activeSeries.id]: {
        ...(current[activeSeries.id] ?? emptyPoolCounts()),
        [size]: Math.max(0, Math.floor(Number.isFinite(value) ? value : 0)),
      },
    }));
  };

  const applyActiveDistribution = () => {
    if (!workspace || !activeSeries || !editable) return;
    setError("");
    setMessage("");
    if (!activeDistributionValid) {
      setError(
        `La répartition choisie représente ${activeAssignedCount} équipes alors que ${activeSeries.acceptedCount} sont inscrites dans ${activeSeries.name}.`,
      );
      return;
    }

    try {
      const activeInput = buildSeriesInputs().find(
        (series) => series.id === activeSeries.id,
      );
      if (!activeInput) return;
      const generated = generateOptimizedPools({
        series: [activeInput],
        pairings: workspace.pairings,
        poolSizesBySeries: { [activeSeries.id]: activeRequestedSizes },
      });
      setPools((current) => [
        ...current.filter((pool) => pool.seriesId !== activeSeries.id),
        ...generated,
      ]);
      setMessage(
        `${activeSeries.name} : répartition ${formatPoolSizes(activeRequestedSizes)} appliquée et équipes réoptimisées.`,
      );
    } catch (generationError) {
      setError(
        generationError instanceof Error
          ? generationError.message
          : "Impossible d’appliquer cette répartition.",
      );
    }
  };

  const save = async () => {
    if (!workspace || !editable || pools.length === 0) return;
    setSaving(true);
    setError("");
    setMessage("");
    try {
      await source.save(workspace.tournament.id, pools);
      await refresh(workspace.tournament.id);
      setMessage("Composition des poules enregistrée.");
    } catch (saveError) {
      setError(
        saveError instanceof Error
          ? saveError.message
          : "Impossible d’enregistrer les poules.",
      );
    } finally {
      setSaving(false);
    }
  };

  const validate = async () => {
    if (!workspace || workspace.tournament.status !== "pools_generated") return;
    if (dirty) {
      setError(
        "Enregistrez vos dernières modifications avant de valider les poules.",
      );
      return;
    }
    if (
      !window.confirm(
        "Valider cette composition ? Vous pourrez encore la rouvrir tant que le planning n’a pas été généré.",
      )
    ) {
      return;
    }

    setSaving(true);
    setError("");
    setMessage("");
    try {
      await source.validate(workspace.tournament.id);
      await refresh(workspace.tournament.id);
      setMessage(
        "Poules validées. Elles restent réouvrables avant le planning.",
      );
    } catch (validationError) {
      setError(
        validationError instanceof Error
          ? validationError.message
          : "Impossible de valider les poules.",
      );
    } finally {
      setSaving(false);
    }
  };

  const reopen = async () => {
    if (!workspace || !validated) return;
    setSaving(true);
    setError("");
    setMessage("");
    try {
      await source.reopen(workspace.tournament.id);
      await refresh(workspace.tournament.id);
      setMessage(
        "Poules rouvertes : vous pouvez les modifier ou les régénérer.",
      );
    } catch (reopenError) {
      setError(
        reopenError instanceof Error
          ? reopenError.message
          : "Impossible de rouvrir les poules.",
      );
    } finally {
      setSaving(false);
    }
  };

  const dropOnTeam = (targetTeamId: string) => {
    if (!draggedTeamId || draggedTeamId === targetTeamId || !editable) return;
    setPools((current) => swapPoolTeams(current, draggedTeamId, targetTeamId));
    setDraggedTeamId(null);
  };

  const moveTeam = (teamId: string, targetPoolKey: string) => {
    if (!editable || saving) return;
    setPools((current) => {
      const moved = movePoolTeam(current, teamId, targetPoolKey);
      const sizes = moved
        .filter((pool) => pool.seriesId === activeSeriesId)
        .map((pool) => pool.teams.length);
      setPoolCounts((counts) => ({
        ...counts,
        [activeSeriesId]: poolCountsFromSizes(sizes),
      }));
      return moved;
    });
    setSelectedTeamId(null);
    setDraggedTeamId(null);
  };

  const dropOnPool = (targetPoolKey: string) => {
    if (draggedTeamId) moveTeam(draggedTeamId, targetPoolKey);
  };

  const selectedTeamPool = activePools.find((pool) =>
    pool.teams.some((team) => team.teamId === selectedTeamId),
  );

  if (loading && tournaments.length === 0) {
    return (
      <section className="admin-page admin-tournament-pools">
        <p role="status">Chargement du Pool Engine…</p>
      </section>
    );
  }

  return (
    <section className="admin-page admin-tournament-pools">
      <header className="admin-page__header admin-tournament-pools__heading">
        <div>
          <p className="admin-page__eyebrow">Tournois</p>
          <h1>{simulation ? "Poules simulées" : "Poules"}</h1>
          <p className="admin-page__lead">
            Le moteur privilégie les poules de 4, puis répartit au mieux les
            clubs et optimise les disponibilités. L’administrateur peut imposer
            une autre répartition de poules de 3, 4, 5 ou 6.
          </p>
        </div>
      </header>

      {error && (
        <p
          className="admin-tournament-pools__alert admin-tournament-pools__alert--error"
          role="alert"
        >
          {error}
        </p>
      )}
      {message && (
        <p className="admin-tournament-pools__alert" role="status">
          {message}
        </p>
      )}

      {tournaments.length === 0 ? (
        <div className="admin-card">
          <p>Créez d’abord un tournoi et ses inscriptions.</p>
        </div>
      ) : (
        <>
          <div className="admin-card admin-tournament-pools__toolbar">
            <label>
              Tournoi
              <select
                value={selectedId}
                disabled={saving || loading}
                onChange={(event) => void chooseTournament(event.target.value)}
              >
                {tournaments.map((tournament) => (
                  <option key={tournament.id} value={tournament.id}>
                    {tournament.name} ·{" "}
                    {statusLabels[tournament.status] ?? tournament.status}
                  </option>
                ))}
              </select>
            </label>

            {workspace && (
              <div className="admin-tournament-pools__toolbar-actions">
                {editable && (
                  <button type="button" disabled={saving} onClick={generate}>
                    {pools.length === 0
                      ? "Générer la proposition"
                      : "Régénérer la proposition auto"}
                  </button>
                )}
                {editable && pools.length > 0 && (
                  <button
                    type="button"
                    disabled={saving || !dirty}
                    onClick={() => {
                      setPools(clonePools(persistedPools));
                      if (workspace) {
                        setPoolCounts(
                          countsForWorkspace(workspace, persistedPools),
                        );
                      }
                    }}
                  >
                    Annuler les modifications
                  </button>
                )}
                {editable && pools.length > 0 && (
                  <button
                    className="admin-tournament-pools__primary"
                    type="button"
                    disabled={saving || !dirty}
                    onClick={() => void save()}
                  >
                    Enregistrer la composition
                  </button>
                )}
                {workspace.tournament.status === "pools_generated" && (
                  <button
                    className="admin-tournament-pools__validate"
                    type="button"
                    disabled={saving || dirty}
                    onClick={() => void validate()}
                  >
                    Valider les poules
                  </button>
                )}
                {simulation && onTestPlanning && pools.length > 0 && (
                  <button
                    className="admin-tournament-pools__primary"
                    type="button"
                    disabled={
                      saving ||
                      loading ||
                      unassignedCount > 0 ||
                      duplicateCount > 0 ||
                      invalidPools > 0
                    }
                    onClick={onTestPlanning}
                  >
                    Tester le planning de cette composition
                  </button>
                )}
                {pools.length > 0 && (
                  <button
                    type="button"
                    disabled={saving}
                    onClick={() => exportPoolsAsPdf(false)}
                  >
                    Export PDF · Toutes les séries
                  </button>
                )}
                {validated && (
                  <button
                    type="button"
                    disabled={saving}
                    onClick={() => void reopen()}
                  >
                    Rouvrir les poules
                  </button>
                )}
              </div>
            )}
          </div>

          {workspace && pools.length > 0 && (
            <div
              className="admin-card admin-tournament-pools__notice"
              role="status"
            >
              <strong>
                {impossibleCount > 0
                  ? "⚠ " + impossibleCount + " rencontre(s) sans créneau commun"
                  : "Aucune rencontre sans disponibilité commune déclarée"}{" "}
                · {availabilityAlerts.length - impossibleCount} rencontre(s)
                avec seulement 1 ou 2 créneaux
              </strong>
              <span>
                Contrôle indicatif des disponibilités déclarées, recalculé après
                chaque échange. Il ne garantit pas la faisabilité du planning
                global.
              </span>
              {availabilityAlerts.length > 0 && (
                <details open={impossibleCount > 0}>
                  <summary>Voir les rencontres à risque</summary>
                  <ul>
                    {availabilityAlerts.map((pair) => (
                      <li
                        key={JSON.stringify([
                          pair.pool.key,
                          pair.left,
                          pair.right,
                        ])}
                      >
                        {
                          workspace.series.find(
                            (series) => series.id === pair.pool.seriesId,
                          )?.name
                        }{" "}
                        · {poolName(pair.pool.displayOrder)} :{" "}
                        {teamById.get(pair.left)
                          ? teamName(teamById.get(pair.left)!)
                          : pair.left}{" "}
                        /{" "}
                        {teamById.get(pair.right)
                          ? teamName(teamById.get(pair.right)!)
                          : pair.right}{" "}
                        — <strong>{pair.count} créneau(x) commun(s)</strong>
                      </li>
                    ))}
                  </ul>
                </details>
              )}
            </div>
          )}

          {workspace && !editable && !validated && (
            <div className="admin-card admin-tournament-pools__notice">
              <strong>
                {statusLabels[workspace.tournament.status] ??
                  workspace.tournament.status}
              </strong>
              <span>
                Fermez les inscriptions avant de générer les poules. Le moteur
                utilisera uniquement les équipes réellement acceptées.
              </span>
            </div>
          )}

          {validated && (
            <div className="admin-card admin-tournament-pools__notice admin-tournament-pools__notice--success">
              <strong>✅ Poules validées</strong>
              <span>
                Cette composition est approuvée, mais elle peut encore être
                rouverte avant la génération du planning.
              </span>
            </div>
          )}

          {workspace && workspace.tournament.pendingCount > 0 && editable && (
            <div className="admin-card admin-tournament-pools__notice">
              <strong>
                Équipes en attente : {workspace.tournament.pendingCount}
              </strong>
              <span>
                Elles doivent être acceptées ou refusées dans Équipes &
                inscriptions avant la génération.
              </span>
            </div>
          )}

          {workspace && (
            <>
              <section
                className="admin-card admin-tournament-pools__progress"
                aria-label="Progression du tournoi"
              >
                {steps.map((step, index) => (
                  <div key={step.label} className={step.done ? "is-done" : ""}>
                    <span aria-label={step.done ? "Terminé" : "Non terminé"}>
                      {step.done ? "✓" : index + 1}
                    </span>
                    <strong>{step.label}</strong>
                  </div>
                ))}
              </section>
              <section
                className="admin-tournament-pools__summary"
                aria-label="Indicateurs de répartition"
              >
                {[
                  [
                    "Équipes réparties",
                    `${assignedCount} / ${knownTeams.length}`,
                  ],
                  ["Poules", pools.length],
                  ["Équipes non affectées", unassignedCount],
                  ["Poules avec clubs communs", clubAlertCount],
                ].map(([label, value]) => (
                  <div className="admin-card" key={label}>
                    <span>{label}</span>
                    <strong>{value}</strong>
                  </div>
                ))}
              </section>
              <section className="admin-card admin-tournament-pools__checks">
                <h2>Contrôles de composition</h2>
                {pools.length === 0 ? (
                  <p>Aucune composition à contrôler pour le moment.</p>
                ) : (
                  <>
                    <p>
                      {unassignedCount === 0
                        ? "✓ Toutes les équipes présentes sont affectées"
                        : `⚠ ${unassignedCount} équipe(s) non affectée(s)`}
                    </p>
                    <p>
                      {duplicateCount === 0
                        ? "✓ Aucune affectation en double"
                        : `⚠ ${duplicateCount} affectation(s) en double`}
                    </p>
                    <p>
                      {invalidPools === 0
                        ? "✓ Tailles et séries des poules cohérentes"
                        : `⚠ ${invalidPools} poule(s) incohérente(s)`}
                    </p>
                    <p>
                      {pools.length - clubAlertCount} / {pools.length} poules
                      sans club commun identifié.
                    </p>
                    {unknownClubCount > 0 && (
                      <small>
                        {unknownClubCount} équipe(s) avec au moins un club non
                        renseigné ou non identifiable.
                      </small>
                    )}
                    {clubAlertCount > 0 && (
                      <small>
                        Les clubs communs sont signalés à titre informatif et ne
                        bloquent pas la validation.
                      </small>
                    )}
                  </>
                )}
              </section>
            </>
          )}

          {workspace && (
            <div
              className="admin-tournament-pools__series-tabs"
              role="tablist"
              aria-label="Séries du tournoi"
            >
              {workspace.series.map((series, seriesIndex) => {
                const seriesPools = pools.filter(
                  (pool) => pool.seriesId === series.id,
                );
                const metric = getSeriesMetric(seriesPools, compatibility);
                const clubMetric = getSeriesClubMetric(
                  seriesPools,
                  clubAffiliations,
                );
                return (
                  <button
                    key={series.id}
                    type="button"
                    role="tab"
                    aria-selected={activeSeriesId === series.id}
                    className={
                      activeSeriesId === series.id
                        ? "admin-tournament-pools__series-tab admin-tournament-pools__series-tab--active"
                        : "admin-tournament-pools__series-tab"
                    }
                    data-series-color={seriesIndex % 6}
                    onClick={() => {
                      setActiveSeriesId(series.id);
                      setSelectedTeamId(null);
                    }}
                  >
                    <strong>{series.name}</strong>
                    <span>
                      {series.acceptedCount} équipes · {seriesPools.length}{" "}
                      poule{seriesPools.length > 1 ? "s" : ""}
                    </span>
                    {seriesPools.length > 0 && (
                      <small>
                        {clubMetricLabel(
                          clubMetric.maxTeamsPerClub,
                          clubMetric.duplicatePairCount,
                        )}
                        {" · "}Pire duel {metric.minimum} · moyenne{" "}
                        {metric.average.toFixed(1)}
                      </small>
                    )}
                  </button>
                );
              })}
            </div>
          )}

          {workspace &&
            activeSeries &&
            editable &&
            activeSeries.acceptedCount > 0 && (
              <div className="admin-card admin-tournament-pools__distribution">
                <div className="admin-tournament-pools__distribution-copy">
                  <span>Répartition des poules · {activeSeries.name}</span>
                  <strong>
                    Proposition automatique :{" "}
                    {formatPoolSizes(activeAutomaticSizes)}
                  </strong>
                  <small>
                    Priorité aux poules de 4. Vous pouvez modifier les quantités
                    ci-dessous avant de réoptimiser cette série.
                  </small>
                </div>

                <div className="admin-tournament-pools__distribution-controls">
                  {([3, 4, 5, 6] as const).map((size) => (
                    <label key={size}>
                      Poules de {size}
                      <input
                        type="number"
                        min={0}
                        step={1}
                        disabled={saving}
                        value={activePoolCounts[size]}
                        onChange={(event) =>
                          changePoolSizeCount(size, Number(event.target.value))
                        }
                      />
                    </label>
                  ))}
                </div>

                <div className="admin-tournament-pools__distribution-actions">
                  <span className={activeDistributionTotalClass}>
                    {activeAssignedCount} / {activeSeries.acceptedCount} équipes
                  </span>
                  <button
                    type="button"
                    disabled={saving}
                    onClick={useAutomaticDistribution}
                  >
                    Reprendre la proposition
                  </button>
                  <button
                    className="admin-tournament-pools__primary"
                    type="button"
                    disabled={saving || !activeDistributionValid}
                    onClick={applyActiveDistribution}
                  >
                    Appliquer cette répartition
                  </button>
                </div>
              </div>
            )}

          {workspace && activeSeries && activePools.length === 0 && (
            <div className="admin-card admin-tournament-pools__empty">
              <h2>{activeSeries.name}</h2>
              <p>
                {activeSeries.acceptedCount === 0
                  ? "Aucune équipe inscrite dans cette série."
                  : "Aucune poule n’a encore été générée pour cette série."}
              </p>
              {editable && activeSeries.acceptedCount > 0 && (
                <button type="button" onClick={generate}>
                  Générer maintenant
                </button>
              )}
            </div>
          )}

          {workspace && activePools.length > 0 && (
            <>
              <div className="admin-card admin-tournament-pools__help">
                <strong>{activeSeries?.name}</strong>
                <span>
                  Le moteur limite d’abord les équipes représentant le même club
                  dans une poule, puis optimise les créneaux communs. Une équipe
                  composée de joueurs de deux clubs représente les deux. Le
                  glisser-déposer reste libre et les indicateurs clubs/dispos se
                  recalculent immédiatement.
                </span>
              </div>

              <div className="admin-card admin-tournament-pools__view-controls">
                <label>
                  <input
                    type="checkbox"
                    checked={onlyClubAlerts}
                    onChange={(event) =>
                      setOnlyClubAlerts(event.target.checked)
                    }
                  />
                  Uniquement les poules avec clubs communs
                </label>
                <label>
                  <input
                    type="checkbox"
                    checked={compact}
                    onChange={(event) => setCompact(event.target.checked)}
                  />
                  Vue compacte
                </label>
                <button
                  type="button"
                  className="admin-tournament-pools__move"
                  disabled={saving}
                  onClick={() => exportPoolsAsPdf(true)}
                >
                  Export PDF · Cette série
                </button>
                <small>
                  {visiblePools.length} / {activePools.length} poules affichées
                </small>
              </div>
              {editable && selectedTeamPool && selectedTeamId && (
                <div
                  className="admin-card admin-tournament-pools__selection"
                  role="status"
                >
                  <strong>
                    Équipe sélectionnée :{" "}
                    {teamById.get(selectedTeamId)
                      ? teamName(teamById.get(selectedTeamId)!)
                      : ""}
                  </strong>
                  <span>
                    Choisissez une équipe dans une autre poule pour l’échanger,
                    ou une poule compatible pour la déplacer.
                  </span>
                  <button type="button" onClick={() => setSelectedTeamId(null)}>
                    Annuler la sélection
                  </button>
                </div>
              )}
              {visiblePools.length === 0 && (
                <p role="status">
                  Aucune poule avec clubs communs dans cette série.
                </p>
              )}
              <div
                className={`admin-tournament-pools__board${compact ? " admin-tournament-pools__board--compact" : ""}`}
              >
                {visiblePools.map((pool) => {
                  const poolIndex = activePools.findIndex(
                    (item) => item.key === pool.key,
                  );
                  const metric = getPoolMetric(pool, compatibility);
                  const clubMetric = getPoolClubMetric(pool, clubAffiliations);
                  return (
                    <article
                      className="admin-tournament-pool"
                      data-series-color={activeSeriesIndex % 6}
                      data-club-alert={clubMetric.duplicatePairCount > 0}
                      key={pool.key}
                      onDragOver={(event) => {
                        if (editable) event.preventDefault();
                      }}
                      onDrop={(event) => {
                        event.preventDefault();
                        dropOnPool(pool.key);
                      }}
                    >
                      <header>
                        <div>
                          <span>{activeSeries?.name}</span>
                          <h2>{poolName(poolIndex)}</h2>
                          <small>
                            {pool.teams.length} équipes ·{" "}
                            {clubMetricLabel(
                              clubMetric.maxTeamsPerClub,
                              clubMetric.duplicatePairCount,
                            )}
                            {" · "}pire duel {metric.minimum} · moyenne{" "}
                            {metric.average.toFixed(1)}
                          </small>
                        </div>
                      </header>

                      {editable &&
                        selectedTeamId &&
                        selectedTeamPool &&
                        selectedTeamPool.key !== pool.key &&
                        selectedTeamPool.teams.length > 3 &&
                        pool.teams.length < 6 && (
                          <button
                            type="button"
                            className="admin-tournament-pools__move"
                            disabled={saving}
                            onClick={() => moveTeam(selectedTeamId, pool.key)}
                          >
                            Déplacer ici l’équipe sélectionnée
                          </button>
                        )}
                      <div className="admin-tournament-pool__teams">
                        {pool.teams.map((assignment) => {
                          const team = teamById.get(assignment.teamId);
                          if (!team) return null;
                          const opponents = pool.teams
                            .filter(
                              (other) => other.teamId !== assignment.teamId,
                            )
                            .map((other) => ({
                              team: teamById.get(other.teamId),
                              count: commonSlots(
                                compatibility,
                                assignment.teamId,
                                other.teamId,
                              ),
                            }))
                            .filter(
                              (
                                item,
                              ): item is {
                                team: TournamentPoolTeam;
                                count: number;
                              } => Boolean(item.team),
                            )
                            .sort((left, right) => left.count - right.count);
                          const minimum = opponents[0]?.count;
                          const availabilityRisk =
                            minimum === 0
                              ? "danger"
                              : minimum !== undefined && minimum <= 2
                                ? "warning"
                                : "normal";

                          return (
                            <div
                              className="admin-tournament-pool-team"
                              key={assignment.teamId}
                              data-availability-risk={availabilityRisk}
                              data-team-selected={
                                selectedTeamId === assignment.teamId
                              }
                              draggable={Boolean(editable && !saving)}
                              onDragStart={() =>
                                setDraggedTeamId(assignment.teamId)
                              }
                              onDragEnd={() => setDraggedTeamId(null)}
                              onDragOver={(event) => {
                                if (editable) {
                                  event.preventDefault();
                                  event.stopPropagation();
                                }
                              }}
                              onDrop={(event) => {
                                event.preventDefault();
                                event.stopPropagation();
                                dropOnTeam(assignment.teamId);
                              }}
                            >
                              <header>
                                <div>
                                  <strong>{teamName(team)}</strong>
                                  <small>{teamClubs(team)}</small>
                                  {team.players.map((player) => (
                                    <small key={player.role}>
                                      {player.nickname?.trim() ||
                                        `${player.firstName} ${player.lastName}`}{" "}
                                      ·{" "}
                                      {displayPoolClubName(player.clubName) ||
                                        "Club non renseigné"}
                                    </small>
                                  ))}
                                  <div className="admin-tournament-pool-team__indicators">
                                    <span className="admin-tournament-pool-team__availability">
                                      {team.poolAvailabilityCount}{" "}
                                      disponibilités
                                    </span>
                                    {availabilityRisk !== "normal" && (
                                      <span className="admin-tournament-pool-team__risk">
                                        {availabilityRisk === "danger"
                                          ? "0 créneau commun"
                                          : minimum +
                                            " créneau(x) commun(s) min."}
                                      </span>
                                    )}
                                    {selectedTeamId === assignment.teamId && (
                                      <span className="admin-tournament-pool-team__selected">
                                        Équipe sélectionnée
                                      </span>
                                    )}
                                  </div>
                                </div>
                              </header>

                              {editable && (
                                <button
                                  className="admin-tournament-pools__move"
                                  type="button"
                                  disabled={
                                    saving ||
                                    Boolean(
                                      selectedTeamPool &&
                                      selectedTeamPool.key === pool.key &&
                                      selectedTeamId !== assignment.teamId,
                                    )
                                  }
                                  aria-pressed={
                                    selectedTeamId === assignment.teamId
                                  }
                                  onClick={() => {
                                    if (selectedTeamId === assignment.teamId) {
                                      setSelectedTeamId(null);
                                    } else if (
                                      selectedTeamId &&
                                      selectedTeamPool &&
                                      selectedTeamPool.key !== pool.key
                                    ) {
                                      setPools((current) =>
                                        swapPoolTeams(
                                          current,
                                          selectedTeamId,
                                          assignment.teamId,
                                        ),
                                      );
                                      setSelectedTeamId(null);
                                    } else {
                                      setSelectedTeamId(assignment.teamId);
                                    }
                                  }}
                                >
                                  {selectedTeamId === assignment.teamId
                                    ? "Annuler la sélection"
                                    : selectedTeamPool &&
                                        selectedTeamPool.key !== pool.key
                                      ? "Échanger avec l’équipe sélectionnée"
                                      : "Sélectionner pour déplacer / échanger"}
                                </button>
                              )}
                              <details
                                className="admin-tournament-pool-team__details"
                                open={!compact}
                              >
                                <summary>
                                  Créneaux communs
                                  {minimum !== undefined &&
                                    ` · min. ${minimum}`}
                                </summary>
                                <div className="admin-tournament-pool-team__compatibility">
                                  {opponents.map((opponent) => (
                                    <span
                                      key={opponent.team.id}
                                      className={
                                        opponent.count === metric.minimum
                                          ? "admin-tournament-pool-team__duel admin-tournament-pool-team__duel--minimum"
                                          : "admin-tournament-pool-team__duel"
                                      }
                                    >
                                      <small>
                                        avec {teamName(opponent.team)}
                                      </small>
                                      <strong>{opponent.count}</strong>
                                    </span>
                                  ))}
                                </div>
                              </details>
                            </div>
                          );
                        })}
                      </div>
                    </article>
                  );
                })}
              </div>
            </>
          )}
        </>
      )}
    </section>
  );
}
