import { useEffect, useState } from "react";
import { ROUTES } from "@/shared/config";
import {
  tournamentAdminService,
  createPlatformTournamentAdminService,
} from "@/features/admin/tournaments/services/tournamentAdminService";
import type { ClubModules } from "./clubModules";

export const tournamentNavigationChanged =
  "pilotoki:tournament-navigation-changed";

export function useTournamentNavigation(
  clubId: string | undefined,
  enabled: boolean,
  scoped = false,
  leaseRevision = 0,
) {
  const [hasTournament, setHasTournament] = useState(false);
  useEffect(() => {
    if (!clubId || !enabled) {
      setHasTournament(false);
      return;
    }
    let active = true;
    let revision = 0;
    const service = scoped
      ? createPlatformTournamentAdminService(clubId)
      : tournamentAdminService;
    const refresh = () => {
      const current = ++revision;
      void service
        .list()
        .then((items) => {
          if (active && current === revision)
            setHasTournament(items.length > 0);
        })
        .catch(() => {
          if (active && current === revision) setHasTournament(false);
        });
    };
    refresh();
    window.addEventListener(tournamentNavigationChanged, refresh);
    window.addEventListener("focus", refresh);
    return () => {
      active = false;
      window.removeEventListener(tournamentNavigationChanged, refresh);
      window.removeEventListener("focus", refresh);
    };
  }, [clubId, enabled, scoped, leaseRevision]);
  return hasTournament;
}

export function isProgressiveAdminLinkVisible(
  path: string,
  modules: ClubModules,
  hasTournament: boolean,
) {
  const tournamentDetails: string[] = [
    ROUTES.adminTournamentTeams,
    ROUTES.adminTournamentAccounts,
    ROUTES.adminTournamentPools,
    ROUTES.adminTournamentQualification,
    ROUTES.adminTournamentPlanning,
    ROUTES.adminTournamentPublication,
    ROUTES.adminTournamentReschedules,
    ROUTES.adminTournamentResults,
    "/admin/membres/recherche-globale",
  ];
  if (tournamentDetails.includes(path))
    return modules.tournaments && hasTournament;
  if (path === ROUTES.adminRefereeing && !modules.championships)
    return hasTournament && modules.tournamentRefereeing;
  if (path === ROUTES.adminTournamentImport) return modules.tournaments;
  if (path === ROUTES.adminClubSeasons)
    return (
      modules.tournaments ||
      modules.reservations ||
      modules.licences ||
      modules.championships
    );
  if (!modules.reservations && !modules.licences && !modules.championships) {
    const unrelated: string[] = [
      ROUTES.adminClubHours,
      ROUTES.adminClubClosures,
      ROUTES.adminClubPricing,
      ROUTES.adminEvents,
      ROUTES.adminSettings,
      ROUTES.adminStatistics,
    ];
    if (unrelated.includes(path)) return false;
  }
  return true;
}
