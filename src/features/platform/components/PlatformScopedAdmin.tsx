import { useEffect, useRef, useState } from "react";
import { useLocation } from "react-router-dom";
import { platformSupabase } from "@/infrastructure/platform/platformClient";
import { supabase } from "@/infrastructure/supabase/client";
import { PlatformTournamentsPage } from "@/features/admin/tournaments/pages/AdminTournamentsPage";
import { PlatformClubInformationEditor } from "@/features/admin/club/pages/PlatformClubInformationEditor";
import { ClubSeasonsPage } from "@/features/admin/club/pages/ClubCollectionsPage";
import { AdminTournamentImportPage } from "@/features/admin/tournaments/pages/AdminTournamentImportPage";
import { platformAdminLeaseService } from "../services/platformAdminLeaseService";
import {
  FULL_CLUB_MODULES,
  parseClubModules,
  type ClubModules,
} from "@/features/admin/config/clubModules";
import {
  useTournamentNavigation,
  isProgressiveAdminLinkVisible,
} from "@/features/admin/config/useTournamentNavigation";
import { isAdminRouteEnabled } from "@/features/admin/config/clubModuleNavigation";
import { ROUTES } from "@/shared/config";
import { PlatformScopedDashboard } from "./PlatformScopedDashboard";
import { AdminMembersPage } from "@/features/admin/members/pages/AdminMembersPage";
import { AdminLicencesPage } from "@/features/admin/members/pages/AdminLicencesPage";
import { AdminTournamentQualificationPage } from "@/features/admin/tournaments/pages/AdminTournamentQualificationPage";
import { AdminTournamentPoolsPage } from "@/features/admin/tournaments/pages/AdminTournamentPoolsPage";
import { SuperAdminPlanningLabPage } from "@/features/admin/tournaments/pages/SuperAdminPlanningLabPage";
import { AdminTournamentPlanningPage } from "@/features/admin/tournaments/pages/AdminTournamentPlanningPage";
import { AdminPaymentSettingsPage } from "@/features/admin/pages/AdminPaymentSettingsPage";
import { AdminTournamentAccountsPage } from "@/features/admin/tournaments/pages/AdminTournamentAccountsPage";
import { AdminTournamentTeamsPage } from "@/features/admin/tournaments/pages/AdminTournamentTeamsPage";
import { AdminTournamentResultsPage } from "@/features/admin/tournaments/pages/AdminTournamentResultsPage";
import { AdminTournamentReschedulePage } from "@/features/admin/tournaments/pages/AdminTournamentReschedulePage";

import {
  AdminNavigationFrame,
  type AdminNavigationItem,
} from "@/features/admin/components/AdminNavigationFrame";

type Club = { id: string; name: string; slug: string };

// One server lease per business identity: serialize lifecycle operations.
let leaseQueue: Promise<void> = Promise.resolve();
function queueLease(operation: () => Promise<void>) {
  leaseQueue = leaseQueue.then(operation, operation).catch(() => undefined);
  return leaseQueue;
}

export function PlatformScopedAdmin({ slug }: { slug: string }) {
  const location = useLocation();
  const [club, setClub] = useState<Club | null>(null);
  const [modules, setModules] = useState<ClubModules | null>(null);
  const [error, setError] = useState("");
  const refreshLease = useRef<(() => Promise<void>) | null>(null);
  const [leaseRevision, setLeaseRevision] = useState(0);
  useEffect(() => {
    let active = true;
    let renewal: ReturnType<typeof setTimeout> | undefined;
    let expiry: ReturnType<typeof setTimeout> | undefined;
    let issued = false;
    let closed = false;
    const close = () => {
      if (closed) return;
      closed = true;
      if (renewal) clearTimeout(renewal);
      if (expiry) clearTimeout(expiry);
      if (active) {
        setClub(null);
        setModules(null);
        setError("Autorisation expirée ou accès inter-clubs refusé.");
      }
      active = false;
      void queueLease(async () => {
        if (issued) await platformAdminLeaseService.revoke();
      });
    };
    const platform = platformSupabase;
    const listeners = [platform, supabase].map((client) =>
      client?.auth.onAuthStateChange((event) => {
        if (event === "SIGNED_OUT") close();
      }),
    );
    const authorize = (selected: Club) =>
      queueLease(async () => {
        if (!active) return;
        if (renewal) clearTimeout(renewal);
        try {
          const lease = await platformAdminLeaseService.issue(selected.id);
          issued = true;
          if (!active) return;
          const remaining =
            lease.remainingMs - (performance.now() - lease.receivedAt);
          if (!lease.enabled || remaining <= 0 || !Number.isFinite(remaining))
            throw new Error("Invalid lease");
          if (expiry) clearTimeout(expiry);
          expiry = setTimeout(close, remaining);
          const { data, error } = await supabase.rpc(
            "platform_admin_get_club_modules",
            { target_club_id: selected.id },
          );
          if (error) throw error;
          const profile = parseClubModules(data ?? FULL_CLUB_MODULES);
          if (!profile) throw new Error("Invalid modules");
          if (!active) return;
          setClub(selected);
          setModules(profile);
          setLeaseRevision((revision) => revision + 1);
          renewal = setTimeout(
            () => void authorize(selected),
            Math.max(1_000, Math.min(60_000, remaining - 60_000)),
          );
        } catch {
          close();
        }
      });
    void (async () => {
      try {
        if (!platform) throw new Error("Platform unavailable");
        const { data, error } = await platform.functions.invoke(
          "platform-business-clubs",
          { method: "GET" },
        );
        if (error || !Array.isArray(data?.clubs))
          throw new Error("Catalogue unavailable");
        const matches = (data.clubs as Club[]).filter(
          (entry) => entry.slug === slug && typeof entry.id === "string",
        );
        if (matches.length !== 1) throw new Error("Unknown club");
        if (active) {
          const selected = matches[0];
          refreshLease.current = async () => {
            await authorize(selected);
            if (!active) throw new Error("Autorisation super-admin refusée.");
          };
          await authorize(selected);
        }
      } catch {
        close();
      }
    })();
    return () => {
      refreshLease.current = null;
      close();
      listeners.forEach((listener) =>
        listener?.data.subscription.unsubscribe(),
      );
    };
  }, [slug]);

  const hasTournament = useTournamentNavigation(
    club?.id,
    !!modules?.tournaments && !error,
    true,
    leaseRevision,
  );
  if (error)
    return (
      <section className="simple-page" role="alert">
        <h1>Administration inter-clubs</h1>
        <p>{error}</p>
        <button type="button" onClick={() => window.location.reload()}>
          Réessayer
        </button>
      </section>
    );
  if (!club || club.slug !== slug || !modules)
    return <p role="status">Vérification de votre accès Super Admin…</p>;

  const links = [
    { to: ROUTES.admin, label: "Tableau de bord" },
    { to: ROUTES.adminClubInformation, label: "Informations du club" },
    { to: ROUTES.adminClubSeasons, label: "Saisons & terrains" },
    ...(modules.licences
      ? [
          { to: ROUTES.adminMembers, label: "Liste des licenciés" },
          { to: ROUTES.adminLicences, label: "Licences" },
        ]
      : []),
    ...(modules.payments
      ? [{ to: ROUTES.adminPaymentSettings, label: "Paramètres de paiement" }]
      : []),
    ...(modules.tournaments
      ? [
          { to: ROUTES.adminTournaments, label: "Tournois" },
          { to: ROUTES.adminTournamentImport, label: "Importer Tournoi" },
          { to: ROUTES.adminTournamentTeams, label: "Équipes & inscriptions" },
          { to: ROUTES.adminTournamentAccounts, label: "Comptes joueurs" },
          { to: ROUTES.adminTournamentPools, label: "Poules" },
          { to: ROUTES.adminTournamentQualification, label: "Qualifications" },
          { to: ROUTES.adminTournamentPlanning, label: "Programmation" },
          { to: ROUTES.adminTournamentReschedules, label: "Reports" },
          { to: ROUTES.adminTournamentResults, label: "Résultats" },
        ]
      : []),
  ].filter(
    (link) =>
      isAdminRouteEnabled(link.to, modules) &&
      isProgressiveAdminLinkVisible(link.to, modules, hasTournament),
  );
  const path = location.pathname;
  const labOpen =
    new URLSearchParams(location.search).get("planningLab") === "1";
  const canOpenLab = modules.tournaments && modules.tournamentPlanning;
  const labPath = `${ROUTES.adminTournamentPlanning}?club=${encodeURIComponent(slug)}&planningLab=1`;
  const toItem = (link: (typeof links)[number]) => ({
    label: link.label,
    to: `${link.to}?club=${encodeURIComponent(slug)}`,
    active:
      link.to === path &&
      !(labOpen && link.to === ROUTES.adminTournamentPlanning && canOpenLab),
  });
  const clubLinks: (typeof links)[number][] = links.filter(
    (link) =>
      link.to === ROUTES.adminClubInformation ||
      link.to === ROUTES.adminClubSeasons ||
      link.to === ROUTES.adminPaymentSettings,
  );
  const licenceLinks = links.filter(
    (link) =>
      link.to === ROUTES.adminLicences || link.to === ROUTES.adminMembers,
  );
  const tournamentLinks = links
    .filter(
      (link) =>
        link.to !== ROUTES.admin &&
        !clubLinks.includes(link) &&
        link.to !== ROUTES.adminLicences &&
        link.to !== ROUTES.adminMembers,
    )
    .map(toItem);
  const items: AdminNavigationItem[] = links
    .filter((link) => link.to === ROUTES.admin)
    .map(toItem);
  if (clubLinks.length) {
    items.push({ label: "Club", links: clubLinks.map(toItem) });
  }
  if (licenceLinks.length) {
    items.push({ label: "Licenciés", links: licenceLinks.map(toItem) });
  }
  if (tournamentLinks.length) {
    items.push({ label: "Tournois", links: tournamentLinks });
  }
  // The read-only super-admin lab handles its own empty/error states.
  // Keep the entry visible even when the tournament navigation lookup fails.
  if (canOpenLab) {
    items.push({
      label: "Laboratoire de planification",
      to: labPath,
      active: labOpen && path === ROUTES.adminTournamentPlanning,
    });
  }
  return (
    <AdminNavigationFrame clubName={club.name} items={items} superAdmin>
      {path === ROUTES.admin ? (
        <PlatformScopedDashboard
          key={club.id}
          clubId={club.id}
          clubName={club.name}
          modules={modules}
          scopedRoutes={links.map((link) => link.to)}
        />
      ) : path === ROUTES.adminMembers && modules.licences ? (
        <AdminMembersPage key={club.id} scopedClubId={club.id} />
      ) : path === ROUTES.adminLicences && modules.licences ? (
        <AdminLicencesPage
          key={club.id}
          scopedClub={{ clubId: club.id, clubName: club.name }}
        />
      ) : path === ROUTES.adminPaymentSettings && modules.payments ? (
        <AdminPaymentSettingsPage
          key={club.id}
          scopedClubId={club.id}
          licencesEnabled={modules.licences}
        />
      ) : path === ROUTES.adminTournamentPlanning && modules.tournaments ? (
        labOpen && canOpenLab ? (
          <SuperAdminPlanningLabPage
            key={club.id}
            clubId={club.id}
            ensureAuthorization={async () => {
              if (!refreshLease.current)
                throw new Error("Autorisation super-admin indisponible.");
              await refreshLease.current();
            }}
            leaseRevision={leaseRevision}
          />
        ) : (
          <AdminTournamentPlanningPage key={club.id} scopedClubId={club.id} />
        )
      ) : path === ROUTES.adminTournamentQualification &&
        modules.tournaments ? (
        <AdminTournamentQualificationPage
          key={club.id}
          scopedClubId={club.id}
        />
      ) : path === ROUTES.adminTournamentPools && modules.tournaments ? (
        <AdminTournamentPoolsPage key={club.id} scopedClubId={club.id} />
      ) : path === ROUTES.adminTournamentAccounts && modules.tournaments ? (
        <AdminTournamentAccountsPage key={club.id} scopedClubId={club.id} />
      ) : path === ROUTES.adminTournamentTeams && modules.tournaments ? (
        <AdminTournamentTeamsPage key={club.id} scopedClubId={club.id} />
      ) : path === ROUTES.adminTournamentReschedules && modules.tournaments ? (
        <AdminTournamentReschedulePage key={club.id} scopedClubId={club.id} />
      ) : path === ROUTES.adminTournamentResults && modules.tournaments ? (
        <AdminTournamentResultsPage key={club.id} scopedClubId={club.id} />
      ) : path === ROUTES.adminTournaments && modules.tournaments ? (
        <PlatformTournamentsPage clubId={club.id} />
      ) : path === ROUTES.adminClubSeasons &&
        isAdminRouteEnabled(path, modules) ? (
        <ClubSeasonsPage key={club.id} scopedClubId={club.id} />
      ) : path === ROUTES.adminTournamentImport && modules.tournaments ? (
        <AdminTournamentImportPage
          key={club.id}
          scopedClubId={club.id}
          scopedClubSlug={slug}
        />
      ) : path === ROUTES.adminClubInformation ? (
        <PlatformClubInformationEditor clubId={club.id} />
      ) : (
        <section className="simple-page">
          <h1>Administration de {club.name}</h1>
          <p>
            Accès Super Administrateur vérifié. Les écrans non encore isolés
            restent indisponibles dans cet espace.
          </p>
        </section>
      )}
    </AdminNavigationFrame>
  );
}
