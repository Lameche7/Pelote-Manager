import { useEffect, useState } from "react";
import { Navigate, Outlet, useLocation } from "react-router-dom";
import {
  ADMIN_PERMISSIONS,
  adminNavigation,
} from "@/features/admin/config/adminPermissions";
import { AdminBlockedFinalsAlerts } from "@/features/admin/components/AdminBlockedFinalsAlerts";
import {
  AdminAccessProvider,
  useAdminAccess,
} from "@/features/admin/access/AdminAccessProvider";
import { ROUTES } from "@/shared/config";
import { supabase } from "@/infrastructure/supabase/client";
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
import { PlatformScopedAdmin } from "@/features/platform/components/PlatformScopedAdmin";
import {
  AdminNavigationFrame,
  type AdminNavigationItem,
} from "./AdminNavigationFrame";
import "./AdminShell.css";
import "./AdminMobileExperience.css";

const isEnabled = <T extends object>(item: T) =>
  !("enabled" in item) || item.enabled !== false;

export function AdminShell() {
  const location = useLocation();
  const params = new URLSearchParams(location.search);
  const requestedClubId = params.get("adminClubId") ?? "";
  // Explicit business IDs still cannot mount legacy routes.
  if (requestedClubId) {
    return (
      <section className="simple-page" role="status">
        <h1>Administration inter-clubs en préparation</h1>
        <p>
          Les données du club sélectionné restent protégées tant que les
          autorisations métier ne sont pas déployées. Aucune donnée
          administrative ne sera chargée.
        </p>
      </section>
    );
  }
  return (
    <AdminAccessProvider key={requestedClubId}>
      <AdminShellContent key={params.get("club") ?? ""} />
    </AdminAccessProvider>
  );
}

function AdminShellContent() {
  const { access, error, isLoading } = useAdminAccess();
  const location = useLocation();
  const requestedClubId = new URLSearchParams(location.search).get(
    "adminClubId",
  );

  if (isLoading) return <p role="status">Chargement du Back Office…</p>;
  if (error)
    return (
      <section className="simple-page" role="alert">
        <h1>Accès indisponible</h1>
        <p>{error}</p>
      </section>
    );
  if (!access) return <Navigate to={ROUTES.forbidden} replace />;

  // Explicit club selection remains read-only until the business RPCs and
  // platform lease are deployed and validated end-to-end. In particular,
  // never mount Outlet for a selected foreign club: other admin routes still
  // use implicit legacy club context.
  // Business RPCs are still based on the legacy implicit club context.
  // Never expose an admin screen for an explicit cross-club selection until
  // every business read/write is scoped and authorized by club ID server-side.
  if (requestedClubId) {
    return (
      <section className="simple-page" role="status">
        <h1>Administration inter-clubs en préparation</h1>
        <p>
          Le club {access.clubName} est identifié et vos droits sont vérifiés,
          mais ses données ne peuvent pas encore être administrées depuis cet
          espace.
        </p>
        <p>
          Les opérations restent désactivées jusqu’à validation de l’isolation
          des données.
        </p>
      </section>
    );
  }

  return (
    <VerifiedLocalClub
      key={access.clubId}
      clubId={access.clubId}
      clubName={access.clubName}
    />
  );
}

function VerifiedLocalClub({
  clubId,
  clubName,
}: {
  clubId: string;
  clubName: string;
}) {
  const location = useLocation();
  const visualClubSlug = new URLSearchParams(location.search).get("club");
  const [verified, setVerified] = useState<boolean | null>(null);

  useEffect(() => {
    if (!visualClubSlug) return;
    let active = true;
    void (async () => {
      try {
        const current = await supabase.rpc("admin_current_club_id");
        if (current.error || current.data !== clubId) {
          if (active) setVerified(false);
          return;
        }
        const { data, error } = await supabase
          .from("clubs")
          .select("id,slug")
          .eq("id", clubId)
          .single();
        const matches =
          !error && data?.id === clubId && data.slug === visualClubSlug;
        if (active) setVerified(matches);
      } catch {
        if (active) setVerified(false);
      }
    })();
    return () => {
      active = false;
    };
  }, [clubId, visualClubSlug]);

  if (visualClubSlug && verified === null)
    return <p role="status">Vérification du club sélectionné…</p>;
  if (visualClubSlug && !verified)
    return <PlatformScopedAdmin key={visualClubSlug} slug={visualClubSlug} />;

  return (
    <ClubAdminNavigation key={clubId} clubId={clubId} clubName={clubName} />
  );
}

function ClubAdminNavigation({
  clubId,
  clubName,
}: {
  clubId: string;
  clubName: string;
}) {
  const { hasPermission } = useAdminAccess();
  const location = useLocation();
  const requestedClubId = new URLSearchParams(location.search).get(
    "adminClubId",
  );
  const visualClubSlug = new URLSearchParams(location.search).get("club");
  const adminLink = (path: string) => {
    const params = new URLSearchParams();
    if (visualClubSlug) params.set("club", visualClubSlug);
    if (requestedClubId) params.set("adminClubId", requestedClubId);
    const query = params.toString();
    return query ? `${path}?${query}` : path;
  };
  const [modules, setModules] = useState<ClubModules | null>(null);
  const [failed, setFailed] = useState(false);
  useEffect(() => {
    let active = true;
    void (async () => {
      try {
        const { data, error } = await supabase.rpc("admin_get_club_modules", {
          target_club_id: clubId,
        });
        if (error) throw error;
        const profile = parseClubModules(data ?? FULL_CLUB_MODULES);
        if (!profile) throw new Error("Invalid module profile");
        if (active) setModules(profile);
      } catch {
        if (active) setFailed(true);
      }
    })();
    return () => {
      active = false;
    };
  }, [clubId]);
  const hasTournament = useTournamentNavigation(
    clubId,
    !!modules?.tournaments && hasPermission(ADMIN_PERMISSIONS.tournaments),
  );
  if (failed)
    return <p role="alert">Configuration des fonctionnalités indisponible.</p>;
  if (!modules)
    return <p role="status">Chargement des fonctionnalités du club…</p>;
  const routeEnabled = (path: string) => isAdminRouteEnabled(path, modules);
  const menuEnabled = (path: string) =>
    routeEnabled(path) &&
    isProgressiveAdminLinkVisible(path, modules, hasTournament);
  const items: AdminNavigationItem[] = [];
  for (const item of adminNavigation) {
    if (!isEnabled(item)) continue;
    if ("children" in item) {
      const links = item.children
        .filter(
          (child) =>
            isEnabled(child) &&
            hasPermission(child.permission) &&
            menuEnabled(child.to),
        )
        .map((child) => ({
          label: child.label,
          to: adminLink(child.to),
          active: location.pathname === child.to,
        }));
      if (links.length) items.push({ label: item.label, links });
    } else if (hasPermission(item.permission) && menuEnabled(item.to)) {
      items.push({
        label: item.label,
        to: adminLink(item.to),
        active: location.pathname === item.to,
      });
    }
  }

  return (
    <AdminNavigationFrame clubName={clubName} items={items}>
      {modules.tournaments &&
        hasPermission(ADMIN_PERMISSIONS.tournaments) && (
        <AdminBlockedFinalsAlerts />
        )}
      {routeEnabled(location.pathname) ? (
        <Outlet />
      ) : (
        <p role="alert">
        Cette fonctionnalité n’est pas activée pour ce club.
        </p>
      )}
    </AdminNavigationFrame>
  );
}
