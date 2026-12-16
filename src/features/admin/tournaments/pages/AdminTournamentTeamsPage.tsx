import {
  AdminTournamentPaymentCell,
  type TeamPayment,
} from "@/features/admin/tournaments/components/AdminTournamentPaymentCell";
import { supabase } from "@/infrastructure/supabase/client";
import { useAdminAccess } from "@/features/admin/access/AdminAccessProvider";
import { AdminTournamentFinancePanel } from "@/features/admin/tournaments/components/AdminTournamentFinancePanel";
import { useEffect, useMemo, useState, type FormEvent } from "react";
import { AdminTournamentPlayerFields } from "@/features/admin/tournaments/components/AdminTournamentPlayerFields";
import { AdminErrebotAvailabilityImport } from "@/features/admin/tournaments/components/AdminErrebotAvailabilityImport";
import { adminTournamentTeamService } from "@/features/admin/tournaments/services/adminTournamentTeamService";
import {
  tournamentAdminService,
  createPlatformTournamentAdminService,
  type TournamentSummary,
} from "@/features/admin/tournaments/services/tournamentAdminService";
import { TournamentAvailabilityGrid } from "@/features/tournaments/components/TournamentAvailabilityGrid";
import type {
  AdminTournamentTeam,
  AdminTournamentTeamDraft,
  AdminTournamentTeamsPayload,
  TournamentAvailabilitySlot,
  TournamentTeamStatus,
} from "@/features/tournaments/types";
import "./AdminTournamentTeamsPage.css";

const teamStatusLabels: Record<TournamentTeamStatus, string> = {
  pending: "À valider",
  accepted: "Inscrite",
  rejected: "Refusée",
  withdrawn: "Retirée",
};

const tournamentStatusLabels: Record<string, string> = {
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

const adminEditableStatuses = new Set([
  "preparation",
  "configuration",
  "registrations_open",
  "registrations_closed",
  "pools_generated",
  "pools_validated",
]);

const poolStatuses = new Set(["pools_generated", "pools_validated"]);

const blankDraft = (seriesId = ""): AdminTournamentTeamDraft => ({
  seriesId,
  status: "accepted",
  comments: "",
  players: [
    {
      firstName: "",
      lastName: "",
      clubName: "",
      email: "",
      phone: "",
      role: "front",
    },
    {
      firstName: "",
      lastName: "",
      clubName: "",
      email: "",
      phone: "",
      role: "back",
    },
  ],
  availabilityRules: [],
  availabilitySlots: [],
});

const teamToDraft = (
  team: AdminTournamentTeam,
  availabilitySlots: TournamentAvailabilitySlot[],
): AdminTournamentTeamDraft => ({
  seriesId: team.seriesId,
  status: team.status === "pending" ? "pending" : "accepted",
  comments: team.comments,
  players: team.players.map((player) => ({ ...player })),
  availabilityRules: [],
  availabilitySlots,
});

const playerName = (team: AdminTournamentTeam) =>
  team.players
    .map(
      (player) =>
        player.nickname?.trim() ||
        `${player.firstName} ${player.lastName}`.trim(),
    )
    .join(" / ");

const teamClubNames = (team: AdminTournamentTeam) => [
  ...new Set(
    team.players.map((player) => player.clubName.trim()).filter(Boolean),
  ),
];

const availabilitySummary = (
  team: AdminTournamentTeam,
  data: AdminTournamentTeamsPayload,
) => {
  const pool = `Poules ${team.poolAvailabilitySlotCount}/${data.tournament.availablePoolSlotCount}`;
  if (data.tournament.availableFinalsSlotCount === 0) return pool;
  return `${pool} · Finale ${team.finalsAvailabilitySlotCount}/${data.tournament.availableFinalsSlotCount}`;
};

const seriesAnchor = (seriesId: string) => `tournament-series-${seriesId}`;

export function AdminTournamentTeamsPage({
  scopedClubId,
}: {
  scopedClubId?: string;
} = {}) {
  const { access } = useAdminAccess();
  const financeClubId = scopedClubId ?? access?.clubId;
  const [tournaments, setTournaments] = useState<TournamentSummary[]>([]);
  const [selectedId, setSelectedId] = useState("");
  const [payments, setPayments] = useState<TeamPayment[]>([]);
  const [paymentRevision, setPaymentRevision] = useState(0);
  const [paymentError, setPaymentError] = useState("");
  const [unpaidOnly, setUnpaidOnly] = useState(false);
  const [tab, setTab] = useState<"teams" | "series" | "finance">("teams");
  const [search, setSearch] = useState("");
  const [seriesFilter, setSeriesFilter] = useState("");
  const [statusFilter, setStatusFilter] = useState("");
  const [paymentFilter, setPaymentFilter] = useState("");
  const [data, setData] = useState<AdminTournamentTeamsPayload | null>(null);
  const [editingId, setEditingId] = useState<string | null | undefined>(
    undefined,
  );
  const [draft, setDraft] = useState<AdminTournamentTeamDraft | null>(null);
  const [loading, setLoading] = useState(true);
  const [loadingDraft, setLoadingDraft] = useState(false);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");
  const [replacementTarget, setReplacementTarget] = useState<{
    team: AdminTournamentTeam;
    player: AdminTournamentTeam["players"][number];
  } | null>(null);
  const [replacementPlayer, setReplacementPlayer] = useState<
    AdminTournamentTeam["players"][number] | null
  >(null);
  const [replacementReason, setReplacementReason] = useState("Blessure");

  const tournamentService = useMemo(
    () =>
      scopedClubId
        ? createPlatformTournamentAdminService(scopedClubId)
        : tournamentAdminService,
    [scopedClubId],
  );

  const loadTeams = async (tournamentId: string) => {
    if (!tournamentId) {
      setData(null);
      return;
    }
    setData(await adminTournamentTeamService.get(tournamentId, scopedClubId));
  };

  const reloadSelected = async () => {
    if (!selectedId) return;
    const [items, payload] = await Promise.all([
      tournamentService.list(),
      adminTournamentTeamService.get(selectedId, scopedClubId),
    ]);
    setTournaments(items);
    setData(payload);
  };

  useEffect(() => {
    let active = true;
    tournamentService
      .list()
      .then(async (items) => {
        if (!active) return;
        setTournaments(items);
        const preferred =
          items.find((item) =>
            [
              "configuration",
              "registrations_open",
              "registrations_closed",
              "pools_generated",
              "pools_validated",
              "preparation",
            ].includes(item.status),
          ) ?? items[0];
        if (preferred) {
          setSelectedId(preferred.id);
          const payload = await adminTournamentTeamService.get(
            preferred.id,
            scopedClubId,
          );
          if (active) setData(payload);
        }
      })
      .catch((loadError: unknown) => {
        if (active) {
          setError(
            loadError instanceof Error
              ? loadError.message
              : "Impossible de charger les équipes.",
          );
        }
      })
      .finally(() => {
        if (active) setLoading(false);
      });
    return () => {
      active = false;
    };
  }, [tournamentService, scopedClubId]);

  useEffect(() => {
    let active = true;
    setPayments([]);
    setPaymentError("");
    if (
      !financeClubId ||
      !selectedId ||
      loading ||
      data?.tournament.id !== selectedId
    )
      return;
    void supabase
      .rpc("admin_list_tournament_stripe_payments_for_club", {
        target_club_id: financeClubId,
        target_tournament_id: selectedId,
      })
      .then(({ data, error }) => {
        if (!active) return;
        if (error || !Array.isArray(data)) {
          setPaymentError("Règlements indisponibles.");
          return;
        }
        setPayments(data as TeamPayment[]);
      });
    return () => {
      active = false;
    };
  }, [financeClubId, selectedId, loading, data, paymentRevision]);

  const paymentsByTeam = useMemo(
    () => new Map(payments.map((payment) => [payment.team_id, payment])),
    [payments],
  );

  const editable = data
    ? adminEditableStatuses.has(data.tournament.status)
    : false;
  const poolsAlreadyBuilt = data
    ? poolStatuses.has(data.tournament.status)
    : false;
  const replacementAllowed =
    !scopedClubId && data
      ? !["completed", "archived", "cancelled"].includes(data.tournament.status)
      : false;

  const counts = useMemo(() => {
    const result: Record<TournamentTeamStatus, number> = {
      pending: 0,
      accepted: 0,
      rejected: 0,
      withdrawn: 0,
    };
    for (const team of data?.teams ?? []) result[team.status] += 1;
    return result;
  }, [data]);

  const teamsBySeries = useMemo(() => {
    const grouped = new Map<string, AdminTournamentTeam[]>();
    for (const series of data?.series ?? []) grouped.set(series.id, []);
    for (const team of data?.teams ?? []) {
      const current = grouped.get(team.seriesId) ?? [];
      current.push(team);
      grouped.set(team.seriesId, current);
    }
    for (const teams of grouped.values()) {
      teams.sort((left, right) =>
        playerName(left).localeCompare(playerName(right), "fr", {
          sensitivity: "base",
        }),
      );
    }
    return grouped;
  }, [data]);

  const normalizeSearch = (value: string) =>
    value
      .normalize("NFD")
      .replace(/[\u0300-\u036f]/g, "")
      .toLowerCase()
      .trim();
  const matchesFilters = (team: AdminTournamentTeam) => {
    const payment = paymentsByTeam.get(team.id);
    return (
      (!seriesFilter || team.seriesId === seriesFilter) &&
      (!statusFilter || team.status === statusFilter) &&
      (!paymentFilter || payment?.status === paymentFilter) &&
      (!unpaidOnly ||
        ((team.status === "pending" || team.status === "accepted") &&
          (payment?.remaining_cents ?? 0) > 0)) &&
      normalizeSearch(search)
        .split(/\s+/)
        .every((word) =>
          normalizeSearch(
            [playerName(team), ...teamClubNames(team)].join(" "),
          ).includes(word),
        )
    );
  };
  const filteredCount = (data?.teams ?? []).filter(matchesFilters).length;
  const unpaidCount = (data?.teams ?? []).filter(
    (team) =>
      (team.status === "pending" || team.status === "accepted") &&
      (paymentsByTeam.get(team.id)?.remaining_cents ?? 0) > 0,
  ).length;
  const resetFilters = () => {
    setSearch("");
    setSeriesFilter("");
    setStatusFilter("");
    setPaymentFilter("");
    setUnpaidOnly(false);
  };

  const chooseTournament = async (id: string) => {
    setSelectedId(id);
    resetFilters();
    setTab("teams");
    setData(null);
    setPayments([]);
    setLoading(true);
    setError("");
    setMessage("");
    setDraft(null);
    setEditingId(undefined);
    try {
      await loadTeams(id);
    } catch (loadError) {
      setError(
        loadError instanceof Error
          ? loadError.message
          : "Impossible de charger les équipes.",
      );
    } finally {
      setLoading(false);
    }
  };

  const closeRegistrations = async () => {
    if (
      saving ||
      loadingDraft ||
      loading ||
      !data ||
      data.tournament.id !== selectedId ||
      data.tournament.status !== "registrations_open"
    )
      return;

    const tournament = tournaments.find((item) => item.id === selectedId);
    if (!tournament) return;
    if (
      !window.confirm(
        `Clôturer maintenant les inscriptions de « ${tournament.name} » ? Les équipes déjà enregistrées sont conservées. Les joueurs ne pourront plus s’inscrire, modifier leur inscription ou lancer un nouveau paiement en ligne. Vérifiez les règlements en attente avant de générer les poules.`,
      )
    )
      return;

    setSaving(true);
    setError("");
    setMessage("");
    try {
      await tournamentService.transition(selectedId, "registrations_closed");
      setMessage(
        "Inscriptions clôturées. Les équipes enregistrées sont conservées.",
      );
      // Reflect the confirmed transition even if the subsequent reload fails.
      setTournaments((items) =>
        items.map((item) =>
          item.id === selectedId
            ? { ...item, status: "registrations_closed" }
            : item,
        ),
      );
      setData((current) =>
        current?.tournament.id === selectedId
          ? {
              ...current,
              tournament: {
                ...current.tournament,
                status: "registrations_closed",
              },
            }
          : current,
      );
      await reloadSelected();
    } catch (closeError) {
      setError(
        closeError instanceof Error
          ? closeError.message
          : "Impossible de clôturer les inscriptions ou d’actualiser les équipes.",
      );
    } finally {
      setSaving(false);
    }
  };

  const beginCreate = () => {
    setTab("teams");
    setEditingId(null);
    setDraft(
      blankDraft(data?.series.find((series) => series.enabled)?.id ?? ""),
    );
    setError("");
    setMessage("");
  };

  const beginEdit = async (team: AdminTournamentTeam) => {
    setLoadingDraft(true);
    setError("");
    setMessage("");
    try {
      const availabilitySlots =
        await adminTournamentTeamService.getDatedAvailability(
          team.id,
          scopedClubId,
        );
      setEditingId(team.id);
      setDraft(teamToDraft(team, availabilitySlots));
      window.setTimeout(() => {
        document
          .querySelector(".admin-tournament-team-form")
          ?.scrollIntoView({ behavior: "smooth", block: "start" });
      }, 0);
    } catch (loadError) {
      setError(
        loadError instanceof Error
          ? loadError.message
          : "Impossible de charger les disponibilités de l’équipe.",
      );
    } finally {
      setLoadingDraft(false);
    }
  };

  const submit = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    if (!draft || !selectedId) return;
    if (draft.players.some((player) => !player.clubName.trim())) {
      setError("Renseignez le club de chacun des deux joueurs.");
      return;
    }
    if (
      draft.players.some(
        (player) =>
          (!player.emailFromMember && !(player.email ?? "").trim()) ||
          (!player.phoneFromMember && !(player.phone ?? "").trim()),
      )
    ) {
      setError(
        "Renseignez l’e-mail et le téléphone de chacun des deux joueurs.",
      );
      return;
    }
    setSaving(true);
    setError("");
    setMessage("");
    try {
      const result = await adminTournamentTeamService.save(
        selectedId,
        editingId ?? null,
        draft,
        scopedClubId,
      );
      await reloadSelected();
      setDraft(null);
      setEditingId(undefined);
      const baseMessage = editingId
        ? "Équipe mise à jour."
        : "Équipe ajoutée au tournoi.";
      setMessage(
        result.poolsInvalidated
          ? `${baseMessage} Les poules ont été invalidées : régénérez-les.`
          : baseMessage,
      );
    } catch (saveError) {
      setError(
        saveError instanceof Error
          ? saveError.message
          : "Impossible d’enregistrer l’équipe.",
      );
    } finally {
      setSaving(false);
    }
  };

  const changeStatus = async (
    team: AdminTournamentTeam,
    status: TournamentTeamStatus,
  ) => {
    setSaving(true);
    setError("");
    setMessage("");
    try {
      const result = await adminTournamentTeamService.setStatus(
        team.id,
        status,
        scopedClubId,
      );
      await reloadSelected();
      const baseMessage = `Équipe ${teamStatusLabels[status].toLowerCase()}.`;
      setMessage(
        result.poolsInvalidated
          ? `${baseMessage} Les poules ont été invalidées : régénérez-les.`
          : baseMessage,
      );
    } catch (statusError) {
      setError(
        statusError instanceof Error
          ? statusError.message
          : "Impossible de modifier le statut de l’équipe.",
      );
    } finally {
      setSaving(false);
    }
  };

  const deleteTeam = async (team: AdminTournamentTeam) => {
    const name = playerName(team);
    const poolWarning =
      poolsAlreadyBuilt && team.status === "accepted"
        ? " Les poules actuelles seront supprimées et devront être régénérées."
        : "";
    if (
      !window.confirm(
        `Supprimer définitivement l’équipe ${name} ? Cette action est irréversible.${poolWarning}`,
      )
    ) {
      return;
    }

    setSaving(true);
    setError("");
    setMessage("");
    try {
      const result = await adminTournamentTeamService.delete(
        team.id,
        scopedClubId,
      );
      await reloadSelected();
      if (editingId === team.id) {
        setDraft(null);
        setEditingId(undefined);
      }
      setMessage(
        result.poolsInvalidated
          ? "Équipe supprimée. Les poules ont été invalidées : régénérez-les."
          : "Équipe supprimée définitivement.",
      );
    } catch (deleteError) {
      setError(
        deleteError instanceof Error
          ? deleteError.message
          : "Impossible de supprimer l’équipe.",
      );
    } finally {
      setSaving(false);
    }
  };

  const beginReplacement = (
    team: AdminTournamentTeam,
    player: AdminTournamentTeam["players"][number],
  ) => {
    setReplacementTarget({ team, player });
    setReplacementPlayer({
      memberId: null,
      firstName: "",
      lastName: "",
      clubName: "",
      email: "",
      phone: "",
      emailFromMember: false,
      phoneFromMember: false,
      role: player.role,
    });
    setReplacementReason("Blessure");
    setError("");
    setMessage("");
  };

  const submitReplacement = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    if (!replacementTarget || !replacementPlayer) return;

    if (
      !replacementPlayer.firstName.trim() ||
      !replacementPlayer.lastName.trim()
    ) {
      setError("Le prénom et le nom du remplaçant sont obligatoires.");
      return;
    }

    if (
      (!replacementPlayer.emailFromMember &&
        !(replacementPlayer.email ?? "").trim()) ||
      (!replacementPlayer.phoneFromMember &&
        !(replacementPlayer.phone ?? "").trim())
    ) {
      setError("L’e-mail et le téléphone du remplaçant sont obligatoires.");
      return;
    }

    setSaving(true);
    setError("");
    setMessage("");
    try {
      const result = await adminTournamentTeamService.replacePlayer(
        replacementTarget.team.id,
        replacementTarget.player.role,
        replacementPlayer,
        replacementReason,
        scopedClubId,
      );
      await reloadSelected();
      setReplacementTarget(null);
      setReplacementPlayer(null);
      setMessage(
        result.accountLinked
          ? "Joueur remplacé. Le compte PILOTOKI du remplaçant a été reconnu et rattaché."
          : "Joueur remplacé. Son futur compte PILOTOKI pourra reconnaître cette participation.",
      );
    } catch (replacementError) {
      setError(
        replacementError instanceof Error
          ? replacementError.message
          : "Impossible de remplacer ce joueur.",
      );
    } finally {
      setSaving(false);
    }
  };

  const jumpToSeries = (seriesId: string) => {
    resetFilters();
    setSeriesFilter(seriesId);
    setTab("teams");
  };

  if (loading && tournaments.length === 0) {
    return (
      <section className="admin-page admin-tournament-teams">
        <p role="status">Chargement des inscriptions…</p>
      </section>
    );
  }

  return (
    <section className="admin-page admin-tournament-teams">
      <header className="admin-page__header admin-tournament-teams__heading">
        <div>
          <p className="admin-page__eyebrow">Tournois</p>
          <h1>Équipes & inscriptions</h1>
          <p className="admin-page__lead">
            Suivez les capacités par série, les clubs des joueurs et les
            disponibilités avant la génération du planning.
          </p>
        </div>
        {editable && (
          <button
            className="admin-tournament-teams__primary"
            type="button"
            disabled={loadingDraft || saving}
            onClick={beginCreate}
          >
            Ajouter une équipe
          </button>
        )}
      </header>

      {error && (
        <p
          className="admin-tournament-teams__alert admin-tournament-teams__alert--error"
          role="alert"
        >
          {error}
        </p>
      )}
      {message && (
        <p className="admin-tournament-teams__alert" role="status">
          {message}
        </p>
      )}
      {loadingDraft && <p role="status">Chargement de l’équipe…</p>}

      {tournaments.length === 0 ? (
        <div className="admin-card">
          <p>Créez d’abord un tournoi dans le module Tournois.</p>
        </div>
      ) : (
        <>
          <div className="admin-card admin-tournament-teams__selector">
            <label>
              Tournoi
              <select
                value={selectedId}
                disabled={saving || loadingDraft || loading}
                onChange={(event) => void chooseTournament(event.target.value)}
              >
                {tournaments.map((tournament) => (
                  <option key={tournament.id} value={tournament.id}>
                    {tournament.name} ·{" "}
                    {tournamentStatusLabels[tournament.status] ??
                      tournament.status}
                  </option>
                ))}
              </select>
            </label>
            {data?.tournament.id === selectedId &&
              data.tournament.status === "registrations_open" && (
                <button
                  className="admin-tournament-teams__close-registrations"
                  type="button"
                  disabled={
                    saving ||
                    loadingDraft ||
                    loading ||
                    !!draft ||
                    !!replacementTarget
                  }
                  onClick={() => void closeRegistrations()}
                >
                  Clôturer les inscriptions
                </button>
              )}
            {data && (
              <div className="admin-tournament-teams__counters">
                <span>
                  <strong>{counts.accepted}</strong> inscrites
                </span>
                <span>
                  <strong>{counts.pending}</strong> en attente
                </span>
                <span>
                  <strong>{counts.rejected}</strong> refusées
                </span>
                <span>
                  <strong>{counts.withdrawn}</strong> retirées
                </span>
              </div>
            )}
          </div>

          {data && (
            <>
              {unpaidCount > 0 && !paymentError && (
                <button
                  className="admin-tournament-teams__payment-alert"
                  type="button"
                  disabled={saving || loadingDraft}
                  onClick={() => {
                    resetFilters();
                    setUnpaidOnly(true);
                    setTab("teams");
                  }}
                >
                  {unpaidCount} équipe(s) restant à régler — Voir les
                  inscriptions
                </button>
              )}
              <nav
                className="admin-tournament-teams__tabs"
                aria-label="Vue des inscriptions"
              >
                {(
                  [
                    ["teams", "Équipes"],
                    ["series", "Séries"],
                    ...(financeClubId ? [["finance", "Finances"]] : []),
                  ] as const
                ).map(([id, label]) => (
                  <button
                    key={id}
                    type="button"
                    aria-pressed={tab === id}
                    disabled={saving || loadingDraft}
                    onClick={() => setTab(id as typeof tab)}
                  >
                    {label}
                  </button>
                ))}
              </nav>
            </>
          )}

          {data && financeClubId && !loading && (
            <AdminTournamentFinancePanel
              key={`${financeClubId}:${selectedId}:${paymentRevision}`}
              clubId={financeClubId}
              tournamentId={selectedId}
              revision={data}
              compact={tab !== "finance"}
            />
          )}

          {tab === "teams" && data && !scopedClubId && (
            <AdminErrebotAvailabilityImport
              tournamentId={selectedId}
              onImported={reloadSelected}
            />
          )}

          {tab === "series" && data && (
            <div className="admin-tournament-teams__series">
              {data.series.map((series) => (
                <button
                  className="admin-card admin-tournament-series-card"
                  key={series.id}
                  type="button"
                  onClick={() => jumpToSeries(series.id)}
                >
                  <span>{series.enabled ? "Série active" : "Désactivée"}</span>
                  <h2>{series.name}</h2>
                  <strong>
                    {series.acceptedCount}/{series.capacity} inscrites
                  </strong>
                  {series.capacity > 0 && (
                    <progress
                      max={series.capacity}
                      value={Math.min(series.acceptedCount, series.capacity)}
                      aria-label={`Remplissage ${series.name}`}
                    />
                  )}
                  <small>
                    {series.remainingSlots} place
                    {series.remainingSlots > 1 ? "s" : ""} disponible
                    {series.remainingSlots > 1 ? "s" : ""} · Voir les équipes →
                  </small>
                </button>
              ))}
            </div>
          )}

          {tab === "series" && data && (
            <div className="admin-card admin-tournament-teams__phase-summary">
              <div>
                <span>Phase de poules</span>
                <strong>
                  {data.tournament.poolStartsOn} → {data.tournament.poolEndsOn}
                </strong>
                <small>
                  {data.tournament.availablePoolSlotCount} créneaux possibles ·
                  minimum {data.tournament.minimumAvailabilitySlots} par équipe
                </small>
              </div>
              <div>
                <span>Phase finale</span>
                <strong>
                  {data.tournament.finalsStartsOn &&
                  data.tournament.finalsEndsOn
                    ? `${data.tournament.finalsStartsOn} → ${data.tournament.finalsEndsOn}`
                    : "Non planifiée"}
                </strong>
                <small>
                  {data.tournament.availableFinalsSlotCount} créneau
                  {data.tournament.availableFinalsSlotCount > 1 ? "x" : ""}{" "}
                  possible
                  {data.tournament.availableFinalsSlotCount > 1 ? "s" : ""}
                </small>
              </div>
            </div>
          )}

          {draft && data && (
            <form
              className="admin-card admin-tournament-team-form"
              onSubmit={submit}
            >
              <header>
                <div>
                  <p className="admin-page__eyebrow">
                    {editingId ? "Modification" : "Ajout manuel"}
                  </p>
                  <h2>
                    {editingId ? "Modifier l’équipe" : "Ajouter une équipe"}
                  </h2>
                </div>
                <button
                  type="button"
                  disabled={saving}
                  onClick={() => {
                    setDraft(null);
                    setEditingId(undefined);
                  }}
                >
                  Fermer
                </button>
              </header>

              {poolsAlreadyBuilt && (
                <p className="admin-tournament-teams__alert" role="status">
                  Les corrections de nom, club, coordonnées ou disponibilités
                  conservent les poules. Un ajout, une réactivation ou un
                  changement de série les invalidera automatiquement.
                </p>
              )}

              <div className="admin-tournament-team-form__grid">
                <label>
                  Série
                  <select
                    required
                    disabled={saving}
                    value={draft.seriesId}
                    onChange={(event) =>
                      setDraft({ ...draft, seriesId: event.target.value })
                    }
                  >
                    <option value="">Choisir une série</option>
                    {data.series
                      .filter((series) => series.enabled)
                      .map((series) => (
                        <option key={series.id} value={series.id}>
                          {series.name} · {series.remainingSlots} place
                          {series.remainingSlots > 1 ? "s" : ""}
                        </option>
                      ))}
                  </select>
                </label>
              </div>

              <div className="admin-tournament-team-form__players">
                {draft.players.map((player, index) => (
                  <AdminTournamentPlayerFields
                    key={player.role}
                    tournamentId={selectedId}
                    scopedClubId={scopedClubId}
                    teamId={editingId ?? null}
                    player={player}
                    excludedMemberId={
                      draft.players.find(
                        (_, playerIndex) => playerIndex !== index,
                      )?.memberId ?? null
                    }
                    disabled={saving}
                    onError={setError}
                    onChange={(nextPlayer) =>
                      setDraft({
                        ...draft,
                        players: draft.players.map((item, itemIndex) =>
                          itemIndex === index ? nextPlayer : item,
                        ),
                      })
                    }
                  />
                ))}
              </div>

              <label>
                Commentaire
                <textarea
                  rows={3}
                  disabled={saving}
                  value={draft.comments}
                  onChange={(event) =>
                    setDraft({ ...draft, comments: event.target.value })
                  }
                />
              </label>

              <TournamentAvailabilityGrid
                variant="admin"
                tournament={data.tournament}
                value={draft.availabilitySlots}
                disabled={saving}
                onChange={(availabilitySlots) =>
                  setDraft({ ...draft, availabilitySlots })
                }
              />

              <button
                className="admin-tournament-teams__primary"
                type="submit"
                disabled={saving}
              >
                Enregistrer l’équipe et ses disponibilités
              </button>
            </form>
          )}

          {tab === "teams" && data && (
            <div className="admin-card admin-tournament-team-table-card">
              <header>
                <div>
                  <p className="admin-page__eyebrow">Inscriptions</p>
                  <h2>Tableau des équipes</h2>
                </div>
                <small>
                  {filteredCount} / {data.teams.length} équipe(s)
                </small>
                {financeClubId && (
                  <button
                    type="button"
                    onClick={() => setPaymentRevision((value) => value + 1)}
                  >
                    Actualiser les règlements
                  </button>
                )}
              </header>

              <div className="admin-tournament-teams__filters">
                <label>
                  Rechercher un joueur ou un club
                  <input
                    value={search}
                    onChange={(event) => setSearch(event.target.value)}
                    placeholder="Nom, prénom, club…"
                  />
                </label>
                <label>
                  Série
                  <select
                    value={seriesFilter}
                    onChange={(event) => setSeriesFilter(event.target.value)}
                  >
                    <option value="">Toutes les séries</option>
                    {data.series.map((series) => (
                      <option key={series.id} value={series.id}>
                        {series.name}
                      </option>
                    ))}
                  </select>
                </label>
                <label>
                  Statut
                  <select
                    value={statusFilter}
                    onChange={(event) => setStatusFilter(event.target.value)}
                  >
                    <option value="">Tous les statuts</option>
                    {Object.entries(teamStatusLabels).map(([id, label]) => (
                      <option key={id} value={id}>
                        {label}
                      </option>
                    ))}
                  </select>
                </label>
                {financeClubId && (
                  <label>
                    Règlement
                    <select
                      value={paymentFilter}
                      onChange={(event) => setPaymentFilter(event.target.value)}
                      disabled={payments.length === 0 || Boolean(paymentError)}
                    >
                      <option value="">Tous les règlements</option>
                      {Object.entries({
                        paid: "Réglé",
                        unpaid: "Non réglé",
                        partial: "Partiel",
                        processing: "En cours",
                        free: "Gratuit",
                        expired: "Expiré",
                        failed: "Non abouti",
                        disputed: "En litige",
                        refunded: "Remboursé",
                        partially_refunded: "Partiellement remboursé",
                        refund_pending: "Remboursement en cours",
                      }).map(([id, label]) => (
                        <option key={id} value={id}>
                          {label}
                        </option>
                      ))}
                    </select>
                  </label>
                )}
                <button type="button" onClick={resetFilters}>
                  Réinitialiser
                </button>
              </div>

              {financeClubId && (
                <label>
                  <input
                    type="checkbox"
                    checked={unpaidOnly}
                    disabled={payments.length === 0 || Boolean(paymentError)}
                    onChange={(event) => setUnpaidOnly(event.target.checked)}
                  />{" "}
                  Uniquement les équipes restant à régler
                </label>
              )}
              {paymentError && <p role="status">{paymentError}</p>}
              {filteredCount === 0 ? (
                <p>Aucune équipe ne correspond aux filtres.</p>
              ) : (
                <div className="admin-tournament-team-table-wrap">
                  <table className="admin-tournament-team-table">
                    <thead>
                      <tr>
                        <th scope="col">Équipe</th>
                        <th scope="col">Club(s)</th>
                        <th scope="col">Coordonnées joueurs</th>
                        <th scope="col">Disponibilités</th>
                        <th scope="col">Origine</th>
                        <th scope="col">Statut</th>
                        {financeClubId && <th scope="col">Règlement</th>}
                        <th scope="col">Actions</th>
                      </tr>
                    </thead>
                    {data.series.map((series) => {
                      const seriesTeams = (
                        teamsBySeries.get(series.id) ?? []
                      ).filter(matchesFilters);
                      if (seriesFilter && seriesFilter !== series.id)
                        return null;
                      if (
                        !seriesTeams.length &&
                        (search || statusFilter || paymentFilter || unpaidOnly)
                      )
                        return null;
                      return (
                        <tbody
                          id={seriesAnchor(series.id)}
                          key={series.id}
                          className="admin-tournament-team-table__series"
                        >
                          <tr className="admin-tournament-team-table__series-heading">
                            <th
                              colSpan={financeClubId ? 8 : 7}
                              scope="rowgroup"
                            >
                              <strong>{series.name}</strong>
                              <span>
                                {series.acceptedCount}/{series.capacity}{" "}
                                inscrites
                              </span>
                            </th>
                          </tr>
                          {seriesTeams.length === 0 ? (
                            <tr>
                              <td
                                colSpan={financeClubId ? 8 : 7}
                                className="admin-tournament-team-table__empty"
                              >
                                {unpaidOnly
                                  ? "Aucune équipe restant à régler."
                                  : "Aucune équipe dans cette série."}
                              </td>
                            </tr>
                          ) : (
                            seriesTeams.map((team) => (
                              <tr key={team.id}>
                                <td
                                  className="admin-tournament-team-table__team"
                                  data-label="Équipe"
                                >
                                  <strong>{playerName(team)}</strong>
                                  {team.comments && (
                                    <small>{team.comments}</small>
                                  )}
                                </td>
                                <td data-label="Club(s)">
                                  {teamClubNames(team).length > 0 ? (
                                    teamClubNames(team).map((clubName) => (
                                      <small key={clubName}>{clubName}</small>
                                    ))
                                  ) : (
                                    <small>Non renseigné</small>
                                  )}
                                </td>
                                <td
                                  className="admin-tournament-team-table__contacts"
                                  data-label="Coordonnées joueurs"
                                >
                                  {team.players.map((player) => (
                                    <div key={player.role}>
                                      <strong>
                                        {player.role === "front"
                                          ? "Avant"
                                          : "Arrière"}
                                      </strong>
                                      <span>
                                        {player.email || "E-mail manquant"}
                                      </span>
                                      <small>
                                        {player.phone || "Téléphone manquant"}
                                      </small>
                                      {replacementAllowed &&
                                        team.status !== "withdrawn" && (
                                          <button
                                            type="button"
                                            className="admin-tournament-team-table__replace"
                                            disabled={saving || loadingDraft}
                                            onClick={() =>
                                              beginReplacement(team, player)
                                            }
                                          >
                                            Remplacer
                                          </button>
                                        )}
                                    </div>
                                  ))}
                                </td>
                                <td data-label="Disponibilités">
                                  <strong>
                                    {availabilitySummary(team, data)}
                                  </strong>
                                  <small>
                                    Week-end poules:{" "}
                                    {team.weekendAvailabilitySlotCount}
                                  </small>
                                </td>
                                <td data-label="Origine">
                                  {team.submittedBy ? "En ligne" : "Admin"}
                                </td>
                                <td data-label="Statut">
                                  <span
                                    className={`admin-tournament-team-status admin-tournament-team-status--${team.status}`}
                                  >
                                    {teamStatusLabels[team.status]}
                                  </span>
                                </td>
                                {financeClubId && (
                                  <td data-label="Règlement">
                                    {paymentsByTeam.has(team.id) ? (
                                      <AdminTournamentPaymentCell
                                        key={`${selectedId}:${team.id}`}
                                        clubId={financeClubId}
                                        tournamentId={selectedId}
                                        payment={paymentsByTeam.get(team.id)!}
                                        disabled={
                                          saving || loadingDraft || loading
                                        }
                                        onRecorded={() =>
                                          setPaymentRevision(
                                            (value) => value + 1,
                                          )
                                        }
                                      />
                                    ) : (
                                      <small>—</small>
                                    )}
                                  </td>
                                )}
                                <td data-label="Actions">
                                  <details className="admin-tournament-team-table__action-menu">
                                    <summary>Actions</summary>
                                    <div className="admin-tournament-team-table__actions">
                                      {editable &&
                                        team.status !== "withdrawn" && (
                                          <button
                                            type="button"
                                            disabled={saving || loadingDraft}
                                            onClick={() => void beginEdit(team)}
                                          >
                                            Modifier
                                          </button>
                                        )}
                                      {editable &&
                                        team.status !== "accepted" &&
                                        team.status !== "withdrawn" && (
                                          <button
                                            type="button"
                                            disabled={saving || loadingDraft}
                                            onClick={() =>
                                              void changeStatus(
                                                team,
                                                "accepted",
                                              )
                                            }
                                          >
                                            Réactiver
                                          </button>
                                        )}
                                      {editable &&
                                        team.status !== "withdrawn" && (
                                          <button
                                            className="admin-tournament-team-card__danger"
                                            type="button"
                                            disabled={saving || loadingDraft}
                                            onClick={() =>
                                              void changeStatus(
                                                team,
                                                "withdrawn",
                                              )
                                            }
                                          >
                                            Retirer
                                          </button>
                                        )}
                                      {editable && (
                                        <button
                                          className="admin-tournament-team-card__danger"
                                          type="button"
                                          disabled={saving || loadingDraft}
                                          onClick={() => void deleteTeam(team)}
                                        >
                                          Supprimer
                                        </button>
                                      )}
                                    </div>
                                  </details>
                                </td>
                              </tr>
                            ))
                          )}
                        </tbody>
                      );
                    })}
                  </table>
                </div>
              )}
            </div>
          )}
        </>
      )}

      {replacementTarget && replacementPlayer && (
        <div
          className="admin-tournament-replacement-backdrop"
          role="presentation"
          onMouseDown={(event) => {
            if (event.currentTarget === event.target && !saving) {
              setReplacementTarget(null);
              setReplacementPlayer(null);
            }
          }}
        >
          <form
            className="admin-card admin-tournament-team-form admin-tournament-replacement"
            onSubmit={submitReplacement}
            role="dialog"
            aria-modal="true"
            aria-labelledby="tournament-replacement-title"
          >
            <header>
              <div>
                <p className="admin-page__eyebrow">Remplacement joueur</p>
                <h2 id="tournament-replacement-title">
                  Remplacer {replacementTarget.player.firstName}{" "}
                  {replacementTarget.player.lastName}
                </h2>
                <p>
                  {replacementTarget.team.seriesName} ·{" "}
                  {replacementTarget.player.role === "front"
                    ? "Avant"
                    : "Arrière"}
                </p>
              </div>
              <button
                type="button"
                disabled={saving}
                onClick={() => {
                  setReplacementTarget(null);
                  setReplacementPlayer(null);
                }}
              >
                Fermer
              </button>
            </header>

            <p className="admin-tournament-teams__alert" role="status">
              L’équipe, la série, la poule, le planning et les parties sont
              conservés. Seul le joueur est remplacé.
            </p>

            <AdminTournamentPlayerFields
              tournamentId={selectedId}
              teamId={replacementTarget.team.id}
              player={replacementPlayer}
              clubRequired={false}
              excludedMemberId={
                replacementTarget.team.players.find(
                  (player) => player.role !== replacementTarget.player.role,
                )?.memberId ?? null
              }
              disabled={saving}
              onError={setError}
              onChange={setReplacementPlayer}
            />

            <label>
              <span>
                Motif <strong aria-hidden="true">*</strong>
              </span>
              <input
                required
                disabled={saving}
                value={replacementReason}
                onChange={(event) => setReplacementReason(event.target.value)}
              />
            </label>

            <button
              className="admin-tournament-teams__primary"
              type="submit"
              disabled={saving}
            >
              {saving ? "Remplacement…" : "Confirmer le remplacement"}
            </button>
          </form>
        </div>
      )}
    </section>
  );
}
