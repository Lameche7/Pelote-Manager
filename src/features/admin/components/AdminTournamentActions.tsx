import { useEffect, useState } from "react";
import { CalendarClock, ChevronRight } from "lucide-react";
import { Link } from "react-router-dom";
import { ROUTES } from "@/shared/config";
import { adminTournamentRescheduleService } from "@/features/admin/tournaments/services/adminTournamentRescheduleService";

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

  useEffect(() => {
    let active = true;
    setCounts(null);
    setFailed(false);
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
            <p>Demandes de report encore valides.</p>
          </div>
        </div>
      </header>
      {failed ? (
        <p role="alert">Demandes de report indisponibles.</p>
      ) : !counts ? (
        <p role="status">Chargement des demandes…</p>
      ) : (
        <div className="admin-dashboard__action-list">
          {counts.approved === 0 && counts.pending === 0 && (
            <p>Aucun report en attente ou prêt à appliquer.</p>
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
