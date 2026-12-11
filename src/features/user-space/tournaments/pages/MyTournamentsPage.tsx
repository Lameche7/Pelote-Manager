import { supabase } from "@/infrastructure/supabase/client";
import {
  useCallback,
  useEffect,
  useMemo,
  useState,
  type CSSProperties,
} from "react";
import { Phone } from "lucide-react";
import { TournamentFinalsAvailabilityEditor } from "@/features/tournaments/components/TournamentFinalsAvailabilityEditor";
import { tournamentService } from "@/features/tournaments/services/tournamentService";
import type {
  MyTournamentFinalsAvailability,
  PublicTournamentDetail,
} from "@/features/tournaments/types";
import { Link, useSearchParams } from "react-router-dom";
import { PushActivationNudge } from "@/features/notifications/components/PushActivationNudge";
import { UserSpaceShell } from "@/features/user-space/components/UserSpaceShell";
import { MyTournamentFinalBracket } from "@/features/user-space/tournaments/components/MyTournamentFinalBracket";
import { TournamentRescheduleRequestsPanel } from "@/features/user-space/tournaments/components/TournamentRescheduleRequestsPanel";
import { TournamentRescheduleSuggestions } from "@/features/user-space/tournaments/components/TournamentRescheduleSuggestions";
import {
  myTournamentsService,
  type MyTournamentMatch,
  type MyTournamentOverview,
  type MyTournamentPlayer,
  type MyTournamentSportingRules,
} from "@/features/user-space/tournaments/services/myTournamentsService";
import {
  getFinalStageEncouragement,
  type FinalStageRound,
} from "@/features/tournaments/domain/finalStageEncouragement";
import {
  TournamentScoreEditor,
  type TournamentScorePayload,
} from "@/features/tournaments/components/TournamentScoreEditor";
import { ROUTES } from "@/shared/config";
import "./MyTournamentsPage.css";
import "./MyTournamentResults.css";

const tournamentStatusLabels: Record<string, string> = {
  preparation: "Préparation",
  configuration: "Configuration",
  registrations_open: "Inscriptions ouvertes",
  registrations_closed: "Inscriptions fermées",
  pools_generated: "Poules générées",
  pools_validated: "Poules validées",
  planning_generated: "Planning en préparation",
  planning_published: "Planning publié",
  in_progress: "En cours",
  completed: "Terminé",
  archived: "Archivé",
  cancelled: "Annulé",
};

const teamStatusLabels = {
  pending: "En attente",
  accepted: "Inscrite",
  rejected: "Refusée",
  withdrawn: "Retirée",
} as const;

const finalRoundLabels: Record<string, string> = {
  preliminary: "Barrage",
  round_of_32: "1/16 de finale",
  round_of_16: "1/8 de finale",
  quarterfinal: "Quart de finale",
  semifinal: "Demi-finale",
  final: "Finale",
};

const encouragementRounds = new Set<FinalStageRound>([
  "preliminary",
  "round_of_32",
  "round_of_16",
  "quarterfinal",
  "semifinal",
  "final",
]);

const asEncouragementRound = (value: string | null): FinalStageRound | null =>
  value && encouragementRounds.has(value as FinalStageRound)
    ? (value as FinalStageRound)
    : null;

const longDate = new Intl.DateTimeFormat("fr-FR", {
  weekday: "long",
  day: "numeric",
  month: "long",
  year: "numeric",
});

const shortDate = new Intl.DateTimeFormat("fr-FR", {
  weekday: "short",
  day: "2-digit",
  month: "2-digit",
});

const roleLabels = { front: "Avant", back: "Arrière" } as const;

const dateAtNoon = (value: string) => new Date(`${value}T12:00:00`);
const matchStartsAt = (match: MyTournamentMatch) =>
  new Date(`${match.playDate}T${match.startsAt || "00:00"}:00`);
const matchEndsAt = (match: MyTournamentMatch) =>
  new Date(`${match.playDate}T${match.endsAt || match.startsAt || "00:00"}:00`);

const playerLabel = (player: MyTournamentPlayer) =>
  player.nickname?.trim() || `${player.firstName} ${player.lastName}`.trim();

const teamLabel = (players: MyTournamentPlayer[]) =>
  players.map(playerLabel).filter(Boolean).join(" / ") || "Équipe";

const phoneHref = (phone: string) => `tel:${phone.replace(/[^+\d]/gu, "")}`;

type TournamentPhoneContact = {
  key: string;
  phone: string;
  kind: "verified" | "registration";
  players: MyTournamentPlayer[];
};

const phoneContactKey = (phone: string) =>
  phone.replace(/[^+\d]/gu, "").replace(/^\+33/u, "0");

const buildPhoneContacts = (
  players: MyTournamentPlayer[],
): TournamentPhoneContact[] => {
  const contacts = new Map<string, TournamentPhoneContact>();

  for (const player of players) {
    if (!player.phone) continue;
    const key = phoneContactKey(player.phone);
    if (!key) continue;

    const existing = contacts.get(key);
    if (existing) {
      existing.players.push(player);
      if (player.phoneKind !== "verified") existing.kind = "registration";
      continue;
    }

    contacts.set(key, {
      key,
      phone: player.phone,
      kind: player.phoneKind === "verified" ? "verified" : "registration",
      players: [player],
    });
  }

  return [...contacts.values()];
};

const phoneContactLabel = (contact: TournamentPhoneContact) => {
  if (contact.players.length > 1) return "Contact d’équipe";
  const player = contact.players[0];
  if (!player) return "Contact d’inscription";
  return contact.kind === "verified"
    ? playerLabel(player)
    : `Contact d’inscription · ${playerLabel(player)}`;
};

const isTournamentHistory = (tournament: MyTournamentOverview) =>
  ["completed", "archived", "cancelled"].includes(tournament.status) ||
  dateAtNoon(tournament.endsOn).getTime() < Date.now();

const formatResult = (match: MyTournamentMatch) => {
  if (!match.result) return "";
  return match.result.score.sets
    .map((set) => {
      const mine = match.teamSide === "a" ? set.teamA : set.teamB;
      const opponent = match.teamSide === "a" ? set.teamB : set.teamA;
      return `${mine}-${opponent}`;
    })
    .join(" · ");
};

function MatchCard({
  match,
  teamId,
  rules,
  highlight = false,
  actionRequired = false,
  focused = false,
  onResultSaved,
  onRescheduleCreated,
}: {
  match: MyTournamentMatch;
  teamId: string;
  rules: MyTournamentSportingRules;
  highlight?: boolean;
  actionRequired?: boolean;
  focused?: boolean;
  onResultSaved: () => Promise<void>;
  onRescheduleCreated: () => void;
}) {
  const [editing, setEditing] = useState(false);
  const [saving, setSaving] = useState(false);
  const [rescheduling, setRescheduling] = useState(false);
  const now = Date.now();
  const startsAt = matchStartsAt(match).getTime();
  const endsAt = matchEndsAt(match).getTime();
  const isPast = endsAt < now;
  const isInProgress = startsAt <= now && endsAt >= now;
  const canRequestReschedule = !match.result && startsAt > now;
  const opponent = teamLabel(match.opponentPlayers);
  const opponentContacts = buildPhoneContacts(match.opponentPlayers);
  const resultLabel = formatResult(match);
  const finalRound =
    match.phase === "finals" ? asEncouragementRound(match.finalRound) : null;
  const encouragement = (() => {
    if (!finalRound) return null;
    if (!match.result) {
      return getFinalStageEncouragement({
        round: finalRound,
        state: "pre_match",
        stableKey: match.id,
      });
    }
    if (match.result.status !== "validated" || !match.result.winnerTeamId) {
      return null;
    }
    return getFinalStageEncouragement({
      round: finalRound,
      state: match.result.winnerTeamId === teamId ? "qualified" : "eliminated",
      stableKey: match.id,
    });
  })();

  useEffect(() => {
    if (!focused) return;

    window.setTimeout(() => {
      document
        .getElementById(`tournament-match-${match.id}`)
        ?.scrollIntoView({ behavior: "smooth", block: "center" });
    }, 0);

    if (match.canSubmitResult) setEditing(true);
  }, [focused, match.canSubmitResult, match.id]);

  const saveResult = async (score: TournamentScorePayload) => {
    setSaving(true);
    try {
      await myTournamentsService.submitResult(match.id, score);
      setEditing(false);
      await onResultSaved();
    } finally {
      setSaving(false);
    }
  };

  const statusLabel = actionRequired
    ? "Résultat à saisir"
    : isInProgress
      ? "Partie en cours"
      : highlight
        ? "Prochaine partie"
        : isPast
          ? "Partie jouée"
          : "À venir";

  return (
    <article
      id={`tournament-match-${match.id}`}
      className={`my-tournaments__match${highlight ? " my-tournaments__match--next" : ""}${actionRequired ? " my-tournaments__match--action" : ""}${focused ? " my-tournaments__match--focused" : ""}${isPast && !actionRequired ? " my-tournaments__match--past" : ""}`}
    >
      <div className="my-tournaments__match-date">
        <strong>{shortDate.format(dateAtNoon(match.playDate))}</strong>
        <span>
          {match.startsAt} – {match.endsAt}
        </span>
      </div>
      <div className="my-tournaments__match-opponent">
        <span>{statusLabel}</span>
        <strong>vs {opponent}</strong>
        {opponentContacts.length > 0 && (
          <div className="my-tournaments__opponent-contacts">
            {opponentContacts.map((contact) => (
              <a key={contact.key} href={phoneHref(contact.phone)}>
                <Phone aria-hidden="true" />
                {phoneContactLabel(contact)} · {contact.phone}
              </a>
            ))}
          </div>
        )}
        {encouragement && (
          <span className="my-tournaments__encouragement">
            “{encouragement}”
          </span>
        )}
        {actionRequired && !editing && (
          <span className="my-tournaments__result-hint">
            Si la partie est terminée, transmettez son score au club.
          </span>
        )}
        {match.result && (
          <div className="my-tournaments__result-summary">
            <strong>{resultLabel}</strong>
            <span>
              {match.result.status === "validated"
                ? "Résultat validé"
                : "Résultat transmis · validation du club en attente"}
            </span>
          </div>
        )}
      </div>
      <div className="my-tournaments__match-place">
        <strong>{match.resourceName}</strong>
        {match.phase === "finals" ? (
          <span>
            {finalRoundLabels[match.finalRound ?? ""] ?? "Phase finale"}
          </span>
        ) : (
          match.poolNumber && <span>Poule {match.poolNumber}</span>
        )}
        {match.canSubmitResult && !editing && (
          <button
            className="my-tournaments__result-button"
            type="button"
            onClick={() => setEditing(true)}
          >
            Saisir le score
          </button>
        )}
        {canRequestReschedule && !rescheduling && (
          <button
            className="my-tournaments__result-button"
            type="button"
            onClick={() => setRescheduling(true)}
          >
            Demander un report
          </button>
        )}
      </div>

      {editing && (
        <div className="my-tournaments__score-editor">
          <TournamentScoreEditor
            rules={rules}
            teamSide={match.teamSide}
            leftLabel="Notre équipe"
            rightLabel={opponent}
            disabled={saving}
            submitLabel={saving ? "Enregistrement…" : "Transmettre au club"}
            onCancel={() => setEditing(false)}
            onSubmit={saveResult}
          />
        </div>
      )}

      {rescheduling && (
        <TournamentRescheduleSuggestions
          matchId={match.id}
          teamId={teamId}
          onClose={() => setRescheduling(false)}
          onCreated={onRescheduleCreated}
        />
      )}
    </article>
  );
}

function MyFinalsAvailabilityToggle({
  tournamentId,
  teamId,
}: {
  tournamentId: string;
  teamId: string;
}) {
  const [expanded, setExpanded] = useState(false);
  const [detail, setDetail] = useState<PublicTournamentDetail | null>(null);
  const [registration, setRegistration] =
    useState<MyTournamentFinalsAvailability | null>(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState("");

  const reload = useCallback(async () => {
    const [tournament, teams] = await Promise.all([
      tournamentService.getPublic(tournamentId),
      tournamentService.getMyFinalsAvailabilities(tournamentId),
    ]);
    setDetail(tournament);
    setRegistration(teams.find((team) => team.teamId === teamId) ?? null);
  }, [tournamentId, teamId]);

  useEffect(() => {
    if (!expanded) return;
    let active = true;
    setLoading(true);
    setError("");
    Promise.all([
      tournamentService.getPublic(tournamentId),
      tournamentService.getMyFinalsAvailabilities(tournamentId),
    ])
      .then(([tournament, teams]) => {
        if (!active) return;
        setDetail(tournament);
        setRegistration(teams.find((team) => team.teamId === teamId) ?? null);
      })
      .catch((cause: unknown) => {
        if (active) {
          setError(
            cause instanceof Error
              ? cause.message
              : "Impossible de charger vos disponibilités.",
          );
        }
      })
      .finally(() => {
        if (active) setLoading(false);
      });
    return () => {
      active = false;
    };
  }, [expanded, tournamentId, teamId]);

  return (
    <details
      className="my-tournaments__availability-details"
      onToggle={(event) => setExpanded(event.currentTarget.open)}
    >
      <summary>Afficher / masquer mes disponibilités — phase finale</summary>
      {expanded && (
        <div className="my-tournaments__availability-content">
          {loading && <p role="status">Chargement des disponibilités…</p>}
          {error && <p role="alert">{error}</p>}
          {!loading && detail && registration && (
            <TournamentFinalsAvailabilityEditor
              tournament={detail}
              registration={registration}
              onSaved={reload}
            />
          )}
          {!loading && !error && !registration && (
            <p>
              Les disponibilités de cette équipe ne sont pas accessibles avec ce
              compte.
            </p>
          )}
        </div>
      )}
    </details>
  );
}

function TournamentRulesPanel({ tournamentId }: { tournamentId: string }) {
  const [expanded, setExpanded] = useState(false);
  const [rules, setRules] = useState<string | null>(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState("");

  useEffect(() => {
    if (!expanded) return;
    let active = true;
    setLoading(true);
    setError("");
    setRules(null);
    tournamentService
      .getPublic(tournamentId)
      .then((detail) => {
        if (!active) return;
        if (!detail) {
          setError("Le règlement n’est pas accessible.");
          return;
        }
        setRules(detail.rules);
      })
      .catch(() => {
        if (active) setError("Impossible de charger le règlement.");
      })
      .finally(() => {
        if (active) setLoading(false);
      });
    return () => {
      active = false;
    };
  }, [expanded, tournamentId]);

  return (
    <details
      className="my-tournaments__pool-details"
      onToggle={(event) => setExpanded(event.currentTarget.open)}
    >
      <summary>Consulter le règlement du tournoi</summary>
      {expanded && (
        <div>
          {loading && <p role="status">Chargement du règlement…</p>}
          {error && <p role="alert">{error}</p>}
          {!loading && !error && rules !== null && (
            <p style={{ whiteSpace: "pre-wrap", overflowWrap: "anywhere" }}>
              {rules.trim() || "Aucun règlement publié pour ce tournoi."}
            </p>
          )}
        </div>
      )}
    </details>
  );
}

function TournamentCard({
  tournament,
  focusMatchId,
  onResultSaved,
  onRescheduleCreated,
}: {
  tournament: MyTournamentOverview;
  focusMatchId: string | null;
  onResultSaved: () => Promise<void>;
  onRescheduleCreated: () => void;
}) {
  const now = Date.now();
  const actionRequiredMatches = tournament.matches.filter(
    (match) => match.canSubmitResult,
  );
  const actionRequiredIds = new Set(
    actionRequiredMatches.map((match) => match.id),
  );
  const currentMatch = tournament.matches.find(
    (match) =>
      !actionRequiredIds.has(match.id) &&
      matchStartsAt(match).getTime() <= now &&
      matchEndsAt(match).getTime() >= now,
  );
  const upcomingMatches = tournament.matches.filter(
    (match) =>
      !actionRequiredIds.has(match.id) && matchStartsAt(match).getTime() > now,
  );
  const nextMatch = currentMatch ?? upcomingMatches[0] ?? null;
  const promotedIds = new Set([
    ...actionRequiredMatches.map((match) => match.id),
    ...(nextMatch ? [nextMatch.id] : []),
  ]);
  const remainingMatches = tournament.matches.filter(
    (match) => !promotedIds.has(match.id),
  );
  const focusedInRemaining = remainingMatches.some(
    (match) => match.id === focusMatchId,
  );
  const style = {
    "--series-color": tournament.team.seriesColor,
  } as CSSProperties;
  const qualification = tournament.qualification;
  const teamContacts = buildPhoneContacts(tournament.team.players);

  return (
    <article className="my-tournaments__card" style={style}>
      <header className="my-tournaments__card-header">
        <div>
          <p className="my-tournaments__series">
            <span aria-hidden="true" /> {tournament.team.seriesName}
          </p>
          <h2>{tournament.name}</h2>
          <p>
            Du {longDate.format(dateAtNoon(tournament.startsOn))} au{" "}
            {longDate.format(dateAtNoon(tournament.endsOn))}
          </p>
        </div>
        <div className="my-tournaments__statuses">
          <span>{teamStatusLabels[tournament.team.status]}</span>
          <span>
            {tournamentStatusLabels[tournament.status] ?? tournament.status}
          </span>
        </div>
      </header>

      <TournamentRulesPanel tournamentId={tournament.id} />

      <div className="my-tournaments__team-block">
        <div>
          <p className="my-tournaments__label">Mon équipe</p>
          <div className="my-tournaments__players">
            {tournament.team.players.map((player) => (
              <div
                key={`${player.role}-${player.firstName}-${player.lastName}`}
              >
                <strong>{playerLabel(player)}</strong>
                <span>
                  {roleLabels[player.role]}
                  {player.clubName ? ` · ${player.clubName}` : ""}
                </span>
              </div>
            ))}
          </div>
          {teamContacts.length > 0 && (
            <div className="my-tournaments__team-contacts">
              {teamContacts.map((contact) => (
                <a key={contact.key} href={phoneHref(contact.phone)}>
                  <Phone aria-hidden="true" />
                  {phoneContactLabel(contact)} · {contact.phone}
                </a>
              ))}
            </div>
          )}
        </div>
        <div className="my-tournaments__pool">
          <span>Poule</span>
          <strong>{tournament.team.poolNumber ?? "—"}</strong>
        </div>
      </div>

      <MyTournamentFinalBracket
        tournamentId={tournament.id}
        seriesId={tournament.team.seriesId}
        teamId={tournament.team.id}
      />

      <details className="my-tournaments__pool-details">
        <summary>Afficher / masquer les informations de poules</summary>
        {qualification && qualification.qualifierCount > 0 && (
          <div
            className={`my-tournaments__qualification my-tournaments__qualification--${qualification.status}`}
            role="status"
          >
            <div className="my-tournaments__qualification-heading">
              <div>
                <p className="my-tournaments__label">
                  Course à la qualification
                </p>
                <strong>
                  {qualification.currentPosition}
                  <sup>e</sup> au général · {qualification.qualifierCount}{" "}
                  qualifiés
                </strong>
              </div>
              <span>
                {qualification.remainingMatches} partie
                {qualification.remainingMatches > 1 ? "s" : ""} restante
                {qualification.remainingMatches > 1 ? "s" : ""}
              </span>
            </div>
            <p>{qualification.message}</p>
            {qualification.bestPossiblePosition !== null &&
              qualification.worstPossiblePosition !== null && (
                <small>
                  Selon le score de votre prochaine partie : classement possible
                  entre {qualification.bestPossiblePosition}
                  <sup>e</sup> et {qualification.worstPossiblePosition}
                  <sup>e</sup>.
                </small>
              )}
          </div>
        )}
      </details>

      {!tournament.planningPublished ? (
        <div className="my-tournaments__planning-waiting">
          <strong>Planning en préparation</strong>
          <span>
            Vos parties apparaîtront ici dès que le club aura publié le
            planning.
          </span>
        </div>
      ) : tournament.matches.length === 0 ? (
        <div className="my-tournaments__planning-waiting">
          <strong>Aucune partie programmée</strong>
          <span>
            Le planning publié ne contient pas encore de partie pour votre
            équipe.
          </span>
        </div>
      ) : (
        <section className="my-tournaments__matches" aria-label="Mes parties">
          {actionRequiredMatches.length > 0 && (
            <div className="my-tournaments__action-block">
              <div className="my-tournaments__action-heading">
                <strong>
                  {actionRequiredMatches.length === 1
                    ? "Score à transmettre"
                    : `${actionRequiredMatches.length} scores à transmettre`}
                </strong>
                <span>À faire avant de passer à vos prochaines parties.</span>
              </div>
              {actionRequiredMatches.map((match) => (
                <MatchCard
                  key={match.id}
                  match={match}
                  teamId={tournament.team.id}
                  rules={tournament.sportingRules}
                  actionRequired
                  focused={match.id === focusMatchId}
                  onResultSaved={onResultSaved}
                  onRescheduleCreated={onRescheduleCreated}
                />
              ))}
            </div>
          )}

          {nextMatch && (
            <MatchCard
              match={nextMatch}
              teamId={tournament.team.id}
              rules={tournament.sportingRules}
              highlight
              focused={nextMatch.id === focusMatchId}
              onResultSaved={onResultSaved}
              onRescheduleCreated={onRescheduleCreated}
            />
          )}

          {remainingMatches.length > 0 && (
            <details open={focusedInRemaining || undefined}>
              <summary>
                Toutes mes autres parties ({remainingMatches.length})
              </summary>
              <div className="my-tournaments__match-list">
                {remainingMatches.map((match) => (
                  <MatchCard
                    key={match.id}
                    match={match}
                    teamId={tournament.team.id}
                    rules={tournament.sportingRules}
                    focused={match.id === focusMatchId}
                    onResultSaved={onResultSaved}
                    onRescheduleCreated={onRescheduleCreated}
                  />
                ))}
              </div>
            </details>
          )}
        </section>
      )}

      {["planning_published", "in_progress"].includes(tournament.status) &&
        tournament.matches.some((match) => match.phase === "finals") && (
          <MyFinalsAvailabilityToggle
            tournamentId={tournament.id}
            teamId={tournament.team.id}
          />
        )}
      <footer className="my-tournaments__actions">
        {["planning_published", "in_progress"].includes(tournament.status) &&
          !tournament.matches.some((match) => match.phase === "finals") && (
            <Link
              to={`${ROUTES.tournaments}/${tournament.id}#disponibilites-finales-${tournament.team.id}`}
            >
              Modifier mes disponibilités — phase finale
            </Link>
          )}
        <Link to={`${ROUTES.tournaments}/${tournament.id}`}>
          {tournament.team.canManageRegistration
            ? "Gérer mon inscription"
            : "Voir le tournoi"}
        </Link>
      </footer>
    </article>
  );
}

type ExternalErrebotTournament = {
  id: string;
  name: string;
  venueName: string;
  fixtures: Array<{
    date: string;
    time: string;
    series: string;
    pool: string;
    team1ExternalId: string;
    team2ExternalId: string;
    score1: number | null;
    score2: number | null;
  }>;
  teams: Array<{
    externalId: string;
    players: Array<{ firstName: string; lastName: string }>;
  }>;
};
const externalTeamLabel = (
  team: ExternalErrebotTournament["teams"][number] | undefined,
) =>
  team?.players.map((p) => [p.firstName, p.lastName].join(" ")).join(" / ") ??
  "Équipe";

export function MyTournamentsPage() {
  const [searchParams] = useSearchParams();
  const focusMatchId = searchParams.get("match");
  const [tournaments, setTournaments] = useState<MyTournamentOverview[]>([]);
  const [externalTournaments, setExternalTournaments] = useState<
    ExternalErrebotTournament[]
  >([]);
  const [externalError, setExternalError] = useState("");
  const [view, setView] = useState<"current" | "history">("current");
  const [isLoading, setIsLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [rescheduleRefreshKey, setRescheduleRefreshKey] = useState(0);

  const load = useCallback(async () => {
    const items = await myTournamentsService.list();
    setTournaments(items);
  }, []);

  useEffect(() => {
    let active = true;
    void supabase
      .rpc("list_my_external_errebot_tournaments")
      .then(({ data, error }) => {
        if (!active) return;
        if (error) {
          setExternalError(
            "Les tournois extérieurs ne sont pas disponibles pour le moment.",
          );
          return;
        }
        setExternalTournaments(
          Array.isArray(data)
            ? (data as unknown as ExternalErrebotTournament[])
            : [],
        );
      });
    return () => {
      active = false;
    };
  }, []);

  useEffect(() => {
    let active = true;
    myTournamentsService
      .list()
      .then((items) => {
        if (active) setTournaments(items);
      })
      .catch((loadError: unknown) => {
        if (active) {
          setError(
            loadError instanceof Error
              ? loadError.message
              : "Impossible de charger vos tournois.",
          );
        }
      })
      .finally(() => {
        if (active) setIsLoading(false);
      });
    return () => {
      active = false;
    };
  }, []);

  const refreshAfterResult = useCallback(async () => {
    setError(null);
    try {
      await load();
    } catch (loadError) {
      setError(
        loadError instanceof Error
          ? loadError.message
          : "Impossible d’actualiser vos tournois.",
      );
    }
  }, [load]);

  const refreshReschedules = useCallback(() => {
    setRescheduleRefreshKey((value) => value + 1);
  }, []);

  const displayed = useMemo(
    () =>
      tournaments.filter((tournament) =>
        view === "history"
          ? isTournamentHistory(tournament)
          : !isTournamentHistory(tournament),
      ),
    [tournaments, view],
  );

  const actionRequiredCount = useMemo(
    () =>
      displayed.reduce(
        (count, tournament) =>
          count +
          tournament.matches.filter((match) => match.canSubmitResult).length,
        0,
      ),
    [displayed],
  );

  return (
    <UserSpaceShell>
      <section
        className="my-tournaments"
        aria-labelledby="my-tournaments-title"
      >
        <header className="my-tournaments__page-header">
          <p className="my-tournaments__eyebrow">Espace personnel</p>
          <h1 id="my-tournaments-title">Mes tournois</h1>
          <p>
            Retrouvez votre équipe, vos parties et transmettez vos résultats au
            club après chaque rencontre.
          </p>
        </header>

        {error && (
          <p className="my-tournaments__alert" role="alert">
            {error}
          </p>
        )}

        {view === "current" && externalTournaments.length > 0 && (
          <section
            className="my-tournaments__external"
            aria-label="Mes tournois extérieurs"
          >
            <h2>Mes tournois extérieurs</h2>
            <p>
              Ces parties ont lieu dans d’autres trinquets : elles n’occupent
              aucun créneau à Lourdes.
            </p>
            {externalTournaments.map((tournament) => (
              <article
                key={tournament.id}
                className="my-tournaments__external-card"
              >
                <h3>
                  {tournament.name} · {tournament.venueName}
                </h3>
                <details>
                  <summary>
                    Voir les parties et résultats ({tournament.fixtures.length})
                  </summary>
                  <ul>
                    {tournament.fixtures
                      .slice()
                      .sort(
                        (a, b) =>
                          a.date.localeCompare(b.date) ||
                          a.time.localeCompare(b.time),
                      )
                      .map((match, i) => (
                        <li key={i}>
                          <strong>
                            {match.date} · {match.time} · {match.series} · Poule{" "}
                            {match.pool}
                          </strong>
                          <span>
                            {externalTeamLabel(
                              tournament.teams.find(
                                (team) =>
                                  team.externalId === match.team1ExternalId,
                              ),
                            )}{" "}
                            –{" "}
                            {externalTeamLabel(
                              tournament.teams.find(
                                (team) =>
                                  team.externalId === match.team2ExternalId,
                              ),
                            )}
                          </span>
                          {match.score1 !== null && match.score2 !== null && (
                            <b>
                              {match.score1} – {match.score2}
                            </b>
                          )}
                        </li>
                      ))}
                  </ul>
                </details>
              </article>
            ))}
          </section>
        )}
        {externalError && <p role="status">{externalError}</p>}
        {view === "current" && <PushActivationNudge context="tournament" />}

        <TournamentRescheduleRequestsPanel refreshKey={rescheduleRefreshKey} />

        <div
          className="my-tournaments__tabs"
          role="tablist"
          aria-label="Période des tournois"
        >
          <button
            type="button"
            role="tab"
            aria-selected={view === "current"}
            onClick={() => setView("current")}
          >
            En cours / à venir
          </button>
          <button
            type="button"
            role="tab"
            aria-selected={view === "history"}
            onClick={() => setView("history")}
          >
            Historique
          </button>
        </div>

        {view === "current" && actionRequiredCount > 0 && (
          <div className="my-tournaments__global-action" role="status">
            <strong>
              {actionRequiredCount === 1
                ? "1 score est à saisir"
                : `${actionRequiredCount} scores sont à saisir`}
            </strong>
            <span>
              Les parties dont le score peut être saisi sont affichées en
              premier.
            </span>
          </div>
        )}

        {isLoading ? (
          <p>Chargement de vos tournois…</p>
        ) : displayed.length === 0 &&
          !(view === "current" && externalTournaments.length > 0) ? (
          <div className="my-tournaments__empty">
            <h2>
              {view === "current"
                ? "Aucun tournoi en cours"
                : "Aucun tournoi dans l’historique"}
            </h2>
            <p>
              Les tournois auxquels votre équipe est inscrite apparaîtront
              automatiquement ici.
            </p>
          </div>
        ) : (
          <div className="my-tournaments__grid">
            {displayed.map((tournament) => (
              <TournamentCard
                key={tournament.id}
                tournament={tournament}
                focusMatchId={focusMatchId}
                onResultSaved={refreshAfterResult}
                onRescheduleCreated={refreshReschedules}
              />
            ))}
          </div>
        )}
      </section>
    </UserSpaceShell>
  );
}
