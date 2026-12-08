import { useEffect, useState } from "react";
import { Link, useLocation } from "react-router-dom";
import {
  CalendarDays,
  CreditCard,
  LayoutGrid,
  RefreshCw,
  Users,
} from "lucide-react";
import { ROUTES } from "@/shared/config";
import { AdminTournamentActions } from "@/features/admin/components/AdminTournamentActions";
import { AdminTournamentOverview } from "@/features/admin/components/AdminTournamentOverview";
import {
  isProgressiveAdminLinkVisible,
  useTournamentNavigation,
} from "@/features/admin/config/useTournamentNavigation";
import {
  adminDashboardService,
  type AdminDashboard,
} from "@/features/admin/services/adminDashboardService";
import type { ClubModules } from "@/features/admin/config/clubModules";
import "@/features/admin/pages/AdminDashboard.css";

export function PlatformScopedDashboard({
  clubId,
  clubName,
  modules,
}: {
  clubId: string;
  clubName: string;
  modules: ClubModules;
}) {
  const location = useLocation();
  const clubSlug = new URLSearchParams(location.search).get("club") ?? "";
  const linkTo = (path: string) =>
    `${path}?club=${encodeURIComponent(clubSlug)}`;
  const hasTournament = useTournamentNavigation(
    clubId,
    modules.tournaments,
    true,
  );
  const [dashboard, setDashboard] = useState<AdminDashboard | null>(null);
  const [error, setError] = useState("");
  const [refresh, setRefresh] = useState(0);

  useEffect(() => {
    let active = true;
    setDashboard(null);
    setError("");
    void adminDashboardService
      .getDashboardForClub(clubId)
      .then((data) => {
        if (active) setDashboard(data);
      })
      .catch(() => {
        if (active) setError("Tableau de bord du club indisponible.");
      });
    return () => {
      active = false;
    };
  }, [clubId, refresh]);

  const metrics = dashboard?.metrics;
  const cards = [
    {
      label: "Parties de tournoi jouées",
      value: metrics?.tournamentMatches,
      enabled: modules.tournaments,
    },
    {
      label: "Réservations du jour",
      value: metrics?.reservationsToday,
      enabled: modules.reservations,
    },
    {
      label: "Réservations sur 7 jours",
      value: metrics?.reservationsNext7Days,
      enabled: modules.reservations,
    },
    {
      label: "Parties de championnat jouées",
      value: metrics?.championshipMatches,
      enabled: modules.championships,
    },
    {
      label: "Licenciés actifs",
      value: metrics?.activeMembers,
      enabled: modules.licences,
    },
    {
      label: "Comptes rattachés",
      value: metrics?.linkedAccounts,
      enabled: modules.licences,
    },
    {
      label: "Alertes de paiement des réservations",
      value: metrics?.paymentAlerts,
      enabled: modules.payments && modules.reservations,
    },
    {
      label: "Messages actifs",
      value: metrics?.activeCommunications,
      enabled: modules.communication,
    },
  ].filter((card) => card.enabled);

  const shortcuts = [
    { label: "Inscriptions", to: ROUTES.adminTournamentTeams, icon: Users },
    { label: "Poules", to: ROUTES.adminTournamentPools, icon: LayoutGrid },
    {
      label: "Planning",
      to: ROUTES.adminTournamentPlanning,
      icon: CalendarDays,
    },
    {
      label: "Paramètres de paiement",
      to: ROUTES.adminPaymentSettings,
      icon: CreditCard,
    },
  ].filter((item) =>
    item.to === ROUTES.adminPaymentSettings
      ? modules.payments
      : modules.tournaments &&
        (item.to !== ROUTES.adminTournamentPlanning ||
          modules.tournamentPlanning) &&
        isProgressiveAdminLinkVisible(item.to, modules, hasTournament),
  );

  return (
    <section className="admin-page admin-dashboard">
      <header className="admin-page__header admin-dashboard__header">
        <div>
          <p className="admin-page__eyebrow">{clubName}</p>
          <h1>Tableau de bord</h1>
        </div>
        <button
          type="button"
          className="admin-dashboard__refresh"
          onClick={() => setRefresh((n) => n + 1)}
        >
          <RefreshCw aria-hidden="true" />
          Actualiser
        </button>
      </header>
      {modules.tournaments && hasTournament && (
        <AdminTournamentActions
          clubId={clubId}
          refresh={refresh}
          linkTo={linkTo}
        />
      )}
      {modules.tournaments && (
        <AdminTournamentOverview
          clubId={clubId}
          refresh={refresh}
          linkTo={linkTo}
          financeClubId={modules.payments ? clubId : undefined}
        />
      )}
      {shortcuts.length > 0 && (
        <section className="admin-card admin-dashboard__panel">
          <h2>Accès rapides</h2>
          <div className="admin-dashboard__shortcuts">
            {shortcuts.map(({ label, to, icon: Icon }) => (
              <Link key={to} to={linkTo(to)}>
                <Icon size={20} aria-hidden="true" />
                {label}
              </Link>
            ))}
          </div>
        </section>
      )}
      {error ? (
        <p role="alert">{error}</p>
      ) : !dashboard ? (
        <p role="status">Chargement des indicateurs du club…</p>
      ) : (
        <div className="admin-dashboard__metrics">
          {cards.map((card) => (
            <article
              className="admin-card admin-dashboard__metric"
              key={card.label}
            >
              <span>{card.label}</span>
              <strong>{card.value}</strong>
            </article>
          ))}
        </div>
      )}
    </section>
  );
}
