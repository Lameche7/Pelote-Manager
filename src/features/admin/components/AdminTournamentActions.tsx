import { useEffect, useState } from "react";
import { CalendarClock, ChevronRight } from "lucide-react";
import { Link } from "react-router-dom";
import { ROUTES } from "@/shared/config";
import { adminTournamentRescheduleService } from "@/features/admin/tournaments/services/adminTournamentRescheduleService";
import { tournamentResultsAdminService } from "@/features/admin/tournaments/services/tournamentResultsAdminService";
import { adminTournamentUnprogrammedService } from "@/features/admin/tournaments/services/adminTournamentUnprogrammedService";

export function AdminTournamentActions({
  clubId,
  refresh,
  linkTo,
}: {
  clubId?: string;
  refresh: number;
  linkTo: (path: string) => string;
}) {
  const [counts, setCounts] = useState<{
    approved: number;
    pending: number;
  } | null>(null);
  const [failed, setFailed] = useState(false);
  const [results, setResults] = useState<
    { id: string; name: string; count: number }[] | null
  >(null);
  const [resultsFailed, setResultsFailed] = useState(false);

  useEffect(() => {
    let active = true;
    setCounts(null);
    setFailed(false);
    setResults(null);
    setResultsFailed(false);
    void Promise.all([
      tournamentResultsAdminService.getWorkspace(clubId),
      adminTournamentUnprogrammedService.list(clubId),
    ])
      .then(([workspaces, unprogrammed]) => {
        if (!active) return;
        setResults(
          workspaces
            .map((workspace) => {
              const pending = new Set(
                workspace.matches
                  .filter((match) => match.result?.status === "pending_validation")
                  .map((match) => match.id),
              );
              for (const match of unprogrammed) {
                if (
                  match.tournamentId === workspace.id &&
                  match.result?.status === "pending_validation"
                ) {
                  pending.add(match.matchId);
                }
              }
              return {
                id: workspace.id,
                name: workspace.name,
                count: pending.size,
              };
            })
            .filter((item) => item.count > 0),
        );
      })
      .catch(() => {
        if (active) setResultsFailed(true);
      });
    void adminTournamentRescheduleService
      .list(null, clubId)
      .then((requests) => {
        if (!active) return;
        const now = Date.now();
        const current = requests.filter(
          (request) => Date.parse(request.expiresAt) > now,
        );
        setCounts({
          approved: current.filter((request) => request.status === "approved")
            .length,
          pending: current.filter((request) => request.status === "pending")
            .length,
        });
      })
      .catch(() => {
        if (active) setFailed(true);
      });
    return () => {
      active = false;
    };
  }, [clubId, refresh]);

  return (
    <section className="admin-card admin-dashboard__panel">
      <header>
        <div>
          <span className="admin-dashboard__section-icon">
            <CalendarClock aria-hidden="true" />
          </span>
          <div>
            <h2>Actions à traiter</h2>
            <p>Résultats à valider et demandes de report encore valides.</p>
          </div>
        </div>
      </header>
      {resultsFailed ? (
        <p role="alert">Résultats à valider indisponibles.</p>
      ) : !results ? (
        <p role="status">Chargement des résultats à valider…</p>
      ) : (
        results.length > 0 && (
          <div className="admin-dashboard__action-list">
            {results.map((item) => {
              const base = linkTo(ROUTES.adminTournamentResults);
              const params = new URLSearchParams({
                tournament: item.id,
                view: "pending",
              });
              return (
                <Link
                  key={item.id}
                  to={base + (base.includes("?") ? "&" : "?") + params.toString()}
                >
                  <strong>{item.count}</strong>
                  <span>
                    {item.count === 1 ? "Résultat à valider" : "Résultats à valider"}
                    {" · "}{item.name}
                  </span>
                  <ChevronRight aria-hidden="true" size={18} />
                </Link>
              );
            })}
          </div>
        )
      )}
      {failed ? (
        <p role="alert">Demandes de report indisponibles.</p>
      ) : !counts ? (
        <p role="status">Chargement des demandes…</p>
      ) : (
        <div className="admin-dashboard__action-list">
          {counts.approved === 0 && counts.pending === 0 &&
            results?.length === 0 && (
              <p>Aucune action en attente.</p>
            )}
          {counts.approved > 0 && (
            <Link to={linkTo(ROUTES.adminTournamentReschedules)}>
              <strong>{counts.approved}</strong>
              <span>Reports prêts à appliquer</span>
              <ChevronRight aria-hidden="true" size={18} />
            </Link>
          )}
          {counts.pending > 0 && (
            <Link to={linkTo(ROUTES.adminTournamentReschedules)}>
              <strong>{counts.pending}</strong>
              <span>Reports en attente d’accord</span>
              <ChevronRight aria-hidden="true" size={18} />
            </Link>
          )}
        </div>
      )}
    </section>
  );
}
