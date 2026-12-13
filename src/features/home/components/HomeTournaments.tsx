import { useEffect, useMemo, useState } from "react";
import { Link } from "react-router-dom";
import { homeTournamentPresentation } from "@/features/home/domain/homeTournamentPresentation";
import { tournamentService } from "@/features/tournaments/services/tournamentService";
import type { HomeTournamentSummary } from "@/features/tournaments/types";
import { ROUTES } from "@/shared/config";
import { publicClubQuery } from "@/shared/config/domains";
import { useAuth } from "@/shared/hooks/useAuth";
import "./HomeTournaments.css";

const formatDate = (value: string) =>
  new Date(`${value}T12:00:00`).toLocaleDateString("fr-FR", {
    day: "2-digit",
    month: "2-digit",
    year: "numeric",
  });

const formatDateTime = (value: string) =>
  new Date(value).toLocaleString("fr-FR", {
    dateStyle: "short",
    timeStyle: "short",
    timeZone: "Europe/Paris",
  });

type HomeTournamentsProps = {
  clubSlug?: string | null;
};

type HomeFeed = {
  scope: string;
  tournaments: HomeTournamentSummary[];
  unavailable: boolean;
};

function TournamentCard({
  tournament,
  now,
}: {
  tournament: HomeTournamentSummary;
  now: number;
}) {
  const { state, canRegister } = homeTournamentPresentation(tournament, now);
  const label =
    state === "open"
      ? "Inscriptions ouvertes"
      : state === "full"
        ? "Complet"
        : state === "finished"
          ? "Terminé"
          : state === "ongoing"
            ? "En cours"
            : state === "upcoming"
              ? `Ouverture le ${formatDateTime(tournament.registrationOpensAt)}`
              : "Inscriptions clôturées";
  const tournamentPath = `${ROUTES.tournaments}/${tournament.id}`;
  const anchor = canRegister ? "#inscription" : "";
  const target = `${tournamentPath}${publicClubQuery(tournament.organizerSlug)}${anchor}`;

  return (
    <article className="home-tournament-card">
      <div className="home-tournament-card__topline">
        <span
          className={
            canRegister
              ? "home-tournament-card__status home-tournament-card__status--open"
              : "home-tournament-card__status"
          }
        >
          {label}
        </span>
        <strong>
          {tournament.teamCount} équipe{tournament.teamCount > 1 ? "s" : ""}
        </strong>
      </div>
      <h3>{tournament.name}</h3>
      {!tournament.isHomeClub && <p>{tournament.organizerName}</p>}
      {tournament.description && <p>{tournament.description}</p>}

      <dl>
        <div>
          <dt>Tournoi</dt>
          <dd>
            {formatDate(tournament.startsOn)} → {formatDate(tournament.endsOn)}
          </dd>
        </div>
        <div>
          <dt>Séries</dt>
          <dd>{tournament.series.map((series) => series.name).join(" · ")}</dd>
        </div>
      </dl>

      <Link className="button button--primary" to={target}>
        {canRegister
          ? "S’inscrire"
          : state === "finished"
            ? "Voir les résultats"
            : "Voir le tournoi"}
      </Link>
    </article>
  );
}

export function HomeTournaments({ clubSlug }: HomeTournamentsProps) {
  const { user, isLoading } = useAuth();
  const scope = JSON.stringify([clubSlug ?? null, user?.id ?? null]);
  const [feed, setFeed] = useState<HomeFeed | null>(null);
  const [now, setNow] = useState(() => Date.now());

  useEffect(() => {
    if (isLoading) return;
    let active = true;
    let inFlight = false;
    const load = async () => {
      if (inFlight) return;
      inFlight = true;
      try {
        const tournaments = await tournamentService.listHome(clubSlug);
        if (!active) return;
        setFeed({ scope, tournaments, unavailable: false });
        setNow(Date.now());
      } catch {
        if (!active) return;
        setFeed({
          scope,
          tournaments: [],
          unavailable: true,
        });
      } finally {
        inFlight = false;
      }
    };
    void load();

    const refresh = () => {
      if (document.visibilityState === "visible") void load();
    };
    const interval = window.setInterval(refresh, 60_000);

    window.addEventListener("focus", refresh);
    document.addEventListener("visibilitychange", refresh);
    return () => {
      active = false;
      window.clearInterval(interval);
      window.removeEventListener("focus", refresh);
      document.removeEventListener("visibilitychange", refresh);
    };
  }, [clubSlug, scope, isLoading]);

  const currentTournaments = useMemo(() => {
    if (isLoading || feed?.scope !== scope) return [];
    return feed.tournaments.filter(
      (tournament) => homeTournamentPresentation(tournament, now).visible,
    );
  }, [feed, scope, isLoading, now]);

  const localTournaments = currentTournaments.filter(
    (tournament) => tournament.isHomeClub,
  );
  const networkTournaments = currentTournaments.filter(
    (tournament) => !tournament.isHomeClub,
  );
  const unavailable = !isLoading && feed?.scope === scope && feed.unavailable;

  if (currentTournaments.length === 0 && !unavailable) return null;

  return (
    <section
      className="home-tournaments"
      aria-labelledby="home-tournaments-title"
    >
      <div className="home-tournaments__inner">
        <header className="home-tournaments__heading">
          <p className="section-kicker">Compétitions</p>
          <h2 id="home-tournaments-title">Les tournois</h2>
          <p>
            Retrouvez les tournois du club et les compétitions ouvertes aux
            joueurs du réseau Pilotoki.
          </p>
        </header>

        {unavailable && (
          <p role="status">
            Les tournois sont temporairement indisponibles. Actualisez la page.
          </p>
        )}

        {localTournaments.length > 0 && (
          <div className="home-tournaments__group">
            <h3>Tournois du club</h3>
            <div className="home-tournaments__grid">
              {localTournaments.map((tournament) => (
                <TournamentCard
                  key={tournament.id}
                  tournament={tournament}
                  now={now}
                />
              ))}
            </div>
            <Link
              className="home-tournaments__all-link"
              to={`${ROUTES.tournaments}${publicClubQuery(localTournaments[0].organizerSlug)}`}
            >
              Voir tous les tournois du club →
            </Link>
          </div>
        )}

        {networkTournaments.length > 0 && (
          <div className="home-tournaments__group">
            <h3>Tournois du réseau Pilotoki</h3>
            <div className="home-tournaments__grid">
              {networkTournaments.map((tournament) => (
                <TournamentCard
                  key={tournament.id}
                  tournament={tournament}
                  now={now}
                />
              ))}
            </div>
          </div>
        )}

        <Link className="home-tournaments__all-link" to={ROUTES.tournaments}>
          Voir tous les tournois →
        </Link>
      </div>
    </section>
  );
}
