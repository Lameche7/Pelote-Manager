import { useEffect, useState } from "react";
import { ArrowRight, Trophy } from "lucide-react";
import { Link } from "react-router-dom";
import { ROUTES } from "@/shared/config";
import { supabase } from "@/infrastructure/supabase/client";
import {
  createPlatformTournamentAdminService,
  tournamentAdminService,
  type TournamentSummary,
} from "@/features/admin/tournaments/services/tournamentAdminService";

type Entry = {
  tournament: TournamentSummary;
  accepted: number | null;
  capacity: number | null;
  finance: { unpaid: number; outstanding: number; net: number } | null;
};

const euros = (cents: number) =>
  new Intl.NumberFormat("fr-FR", {
    style: "currency",
    currency: "EUR",
  }).format(cents / 100);

const stages: Record<TournamentSummary["status"], string> = {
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

export function AdminTournamentOverview({
  clubId,
  refresh,
  linkTo,
  financeClubId,
}: {
  clubId?: string;
  refresh: number;
  financeClubId?: string;
  linkTo: (path: string) => string;
}) {
  const [entries, setEntries] = useState<Entry[] | null>(null);
  const [failed, setFailed] = useState(false);

  useEffect(() => {
    let active = true;
    setEntries(null);
    setFailed(false);
    const service = clubId
      ? createPlatformTournamentAdminService(clubId)
      : tournamentAdminService;
    void (async () => {
      try {
        const tournaments = (await service.list()).filter(
          (item) =>
            !["completed", "archived", "cancelled"].includes(item.status),
        );
        const results = await Promise.all(
          tournaments.map(async (tournament): Promise<Entry> => {
            const financePromise = financeClubId
              ? supabase.rpc(
                  "admin_get_tournament_financial_summary_for_club",
                  {
                    target_club_id: financeClubId,
                    target_tournament_id: tournament.id,
                  },
                )
              : Promise.resolve(null);
            const { data, error } = await supabase.rpc(
              clubId
                ? "admin_list_tournament_teams_v3_for_club"
                : "admin_list_tournament_teams_v3",
              {
                target_tournament_id: tournament.id,
                ...(clubId ? { target_club_id: clubId } : {}),
              },
            );
            const financeResponse = await financePromise;
            const summary = financeResponse?.data;
            const finance =
              !financeResponse?.error &&
              summary &&
              [
                summary.unpaid_teams,
                summary.outstanding_cents,
                summary.net_received_cents,
              ].every(Number.isFinite)
                ? {
                    unpaid: summary.unpaid_teams,
                    outstanding: summary.outstanding_cents,
                    net: summary.net_received_cents,
                  }
                : null;
            const series = data?.series;
            if (error || !Array.isArray(series)) {
              return { tournament, accepted: null, capacity: null, finance };
            }
            const enabled = series.filter((item) => item.enabled === true);
            return {
              tournament,
              finance,
              accepted: enabled.reduce(
                (sum, item) => sum + Number(item.accepted_count ?? 0),
                0,
              ),
              capacity: enabled.reduce(
                (sum, item) => sum + Number(item.capacity ?? 0),
                0,
              ),
            };
          }),
        );
        if (active) setEntries(results);
      } catch {
        if (active) setFailed(true);
      }
    })();
    return () => {
      active = false;
    };
  }, [clubId, financeClubId, refresh]);

  return (
    <section className="admin-card admin-dashboard__panel admin-dashboard__tournaments">
      <header>
        <div>
          <span className="admin-dashboard__section-icon">
            <Trophy aria-hidden="true" />
          </span>
          <div>
            <h2>Mes tournois</h2>
            <p>Avancement et inscriptions confirmées.</p>
          </div>
        </div>
        <Link to={linkTo(ROUTES.adminTournaments)}>Tout voir →</Link>
      </header>
      {failed ? (
        <p role="alert">Indicateurs des tournois indisponibles.</p>
      ) : entries === null ? (
        <p role="status">Chargement des tournois…</p>
      ) : entries.length === 0 ? (
        <p className="admin-dashboard__empty">Aucun tournoi actif.</p>
      ) : (
        <>
          <div className="admin-dashboard__tournament-total">
            <strong>{entries.length}</strong> tournoi(s) actif(s)
          </div>
          <div className="admin-dashboard__tournament-grid">
            {entries.map(({ tournament, accepted, capacity, finance }) => (
              <article
                className="admin-dashboard__tournament"
                key={tournament.id}
              >
                <div>
                  <h3>{tournament.name}</h3>
                  <span>{stages[tournament.status]}</span>
                </div>
                {accepted !== null && capacity !== null ? (
                  <>
                    <strong>
                      {accepted} / {capacity} équipes
                    </strong>
                    {capacity > 0 && (
                      <progress
                        value={Math.min(accepted, capacity)}
                        max={capacity}
                        aria-label={`Remplissage de ${tournament.name}`}
                      />
                    )}
                  </>
                ) : (
                  <small>Remplissage indisponible</small>
                )}
                {finance ? (
                  <small>
                    {finance.unpaid} équipe(s) à régler ·{" "}
                    {euros(finance.outstanding)} restant à encaisser ·{" "}
                    {euros(finance.net)} net hors frais
                  </small>
                ) : financeClubId ? (
                  <small>Suivi financier indisponible</small>
                ) : null}
                <Link to={linkTo(ROUTES.adminTournamentTeams)}>
                  Inscriptions <ArrowRight size={14} aria-hidden="true" />
                </Link>
              </article>
            ))}
          </div>
        </>
      )}
    </section>
  );
}
