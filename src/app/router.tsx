import { createBrowserRouter, Outlet, RouterProvider } from "react-router-dom";
import { MainLayout } from "@/app/layouts/MainLayout";
import { ProtectedRoute } from "@/app/router/ProtectedRoute";
import { PermissionRoute } from "@/features/admin/access/PermissionRoute";
import { AdminShell } from "@/features/admin/components/AdminShell";
import { ClubInformationPage } from "@/features/admin/club/pages/ClubInformationPage";
import {
  ClubPricingPage,
  ClubSeasonsPage,
} from "@/features/admin/club/pages/ClubCollectionsPage";
import { ClubHoursPage } from "@/features/admin/club/pages/ClubHoursPage";
import { ClubClosuresPage } from "@/features/admin/club/pages/ClubClosuresPage";
import { AdminCommunicationPage } from "@/features/admin/communication/pages/AdminCommunicationPage";
import { AdminChampionshipImportPage } from "@/features/admin/championships/pages/AdminChampionshipImportPage";
import { AdminChampionshipReservationsPage } from "@/features/admin/championships/pages/AdminChampionshipReservationsPage";
import { AdminChampionshipResultsPage } from "@/features/admin/championships/pages/AdminChampionshipResultsPage";
import { AdminChampionshipsPage } from "@/features/admin/championships/pages/AdminChampionshipsPage";
import {
  ADMIN_PERMISSIONS,
  type AdminPermission,
} from "@/features/admin/config/adminPermissions";
import { AdminEventsPage } from "@/features/admin/events/pages/AdminEventsPage";
import { AdminLicencesPage } from "@/features/admin/members/pages/AdminLicencesPage";
import { AdminMembersPage } from "@/features/admin/members/pages/AdminMembersPage";
import { AdminUnlicensedPilotokiUsersPage } from "@/features/admin/members/pages/AdminUnlicensedPilotokiUsersPage";
import { GlobalMemberSearchPage } from "@/features/admin/members/pages/GlobalMemberSearchPage";
import { MemberDetailPage } from "@/features/admin/members/pages/MemberDetailPage";
import { MemberImportDetailPage } from "@/features/admin/members/pages/MemberImportDetailPage";
import { MemberImportPage } from "@/features/admin/members/pages/MemberImportPage";
import { MemberImportsPage } from "@/features/admin/members/pages/MemberImportsPage";
import { AdminPage } from "@/features/admin/pages/AdminPage";
import { TournamentStripeConnectReturnPage } from "@/features/admin/pages/TournamentStripeConnectReturnPage";
import { TournamentStripeDiagnosticReturnPage } from "@/features/admin/pages/TournamentStripeDiagnosticReturnPage";
import { AdminPaymentSettingsPage } from "@/features/admin/pages/AdminPaymentSettingsPage";
import { AdminPaymentsPage } from "@/features/admin/pages/AdminPaymentsPage";
import { AdminReservationOperationsPage } from "@/features/admin/pages/AdminReservationOperationsPage";
import { AdminReservationsPage } from "@/features/admin/pages/AdminReservationsPage";
import { AdminSlotExchangePage } from "@/features/admin/reservations/pages/AdminSlotExchangePage";
import { AdminUsersPage } from "@/features/admin/pages/AdminUsersPage";
import { AdminVolunteersPage } from "@/features/volunteers/AdminVolunteersPage";
import { MyMissionsPage } from "@/features/volunteers/MyMissionsPage";
import { AdminPermanentSlotsPage } from "@/features/admin/reservations/pages/AdminPermanentSlotsPage";
import { AdminReservationsManagementPage } from "@/features/admin/reservations/pages/AdminReservationsManagementPage";
import { AdminTvSettingsPage } from "@/features/admin/settings/pages/AdminTvSettingsPage";
import { AdminLiveSettingsPage } from "@/features/admin/live/pages/AdminLiveSettingsPage";
import { PilotokiLiveMediaCameraPage } from "@/features/admin/live/pages/PilotokiLiveMediaCameraPage";
import { PilotokiLiveLivekitCameraPage } from "@/features/admin/live/pages/PilotokiLiveLivekitCameraPage";
import { PilotokiLiveMatchLaunchPage } from "@/features/admin/live/pages/PilotokiLiveMatchLaunchPage";
import { AdminStatisticsPage } from "@/features/admin/statistics/pages/AdminStatisticsPage";
import { AdminTournamentAccountsPage } from "@/features/admin/tournaments/pages/AdminTournamentAccountsPage";
import { AdminTournamentImportPage } from "@/features/admin/tournaments/pages/AdminTournamentImportPage";
import { AdminTournamentPlanningPage } from "@/features/admin/tournaments/pages/AdminTournamentPlanningPage";
import { AdminTournamentPoolsPage } from "@/features/admin/tournaments/pages/AdminTournamentPoolsPage";
import { AdminTournamentPublicationPage } from "@/features/admin/tournaments/pages/AdminTournamentPublicationPage";
import { AdminTournamentQualificationPage } from "@/features/admin/tournaments/pages/AdminTournamentQualificationPage";
import { AdminTournamentReschedulePage } from "@/features/admin/tournaments/pages/AdminTournamentReschedulePage";
import { AdminTournamentResultsPage } from "@/features/admin/tournaments/pages/AdminTournamentResultsPage";
import { AdminTournamentTeamsPage } from "@/features/admin/tournaments/pages/AdminTournamentTeamsPage";
import { AdminTournamentsPage } from "@/features/admin/tournaments/pages/AdminTournamentsPage";
import { LoginPage } from "@/features/auth/pages/LoginPage";
import { ForgotPasswordPage } from "@/features/auth/pages/ForgotPasswordPage";
import { ResetPasswordPage } from "@/features/auth/pages/ResetPasswordPage";
import {
  LegalNoticePage,
  PrivacyPage,
  TermsPage,
} from "@/features/legal/pages/LegalPage";
import { RegisterPage } from "@/features/auth/pages/RegisterPage";
import { HomePage } from "@/features/home/pages/HomePage";
import { NetworkDirectoryPage } from "@/features/network/pages/NetworkDirectoryPage";
import { NetworkVideosPage } from "@/features/network/pages/NetworkVideosPage";
import { NetworkClubRegistrationPage } from "@/features/network/pages/NetworkClubRegistrationPage";
import { NetworkDiscoveryPage, NetworkSubscriptionPage } from "@/features/network/pages/NetworkPublicPages";
import { isMarketingHostname } from "@/shared/config/domains";
import { NetworkClubPage, NetworkTournamentPage } from "@/features/network/pages/NetworkDetailsPages";
import { MyLicencePage } from "@/features/licences/pages/MyLicencePage";
import { LicenceReadPage } from "@/features/licences/pages/LicenceReadPage";
import { NotificationsPage } from "@/features/notifications/pages/NotificationsPage";
import { PlatformProtectedRoute } from "@/features/platform/auth/PlatformProtectedRoute";
import { PlatformProviderLayout } from "@/features/platform/auth/PlatformProviderLayout";
import { PlatformDashboardPage } from "@/features/platform/pages/PlatformDashboardPage";
import { PlatformLoginPage } from "@/features/platform/pages/PlatformLoginPage";
import { MyPermanentSlotsPage } from "@/features/reservations/pages/MyPermanentSlotsPage";
import { MyReservationsPage } from "@/features/reservations/pages/MyReservationsPage";
import { MyChampionshipsPage } from "@/features/user-space/championships/pages/MyChampionshipsPage";
import { MyStatisticsPage } from "@/features/user-space/statistics/pages/MyStatisticsPage";
import { RefereeingPage } from "@/features/refereeing/pages/RefereeingPage";
import { AdminRefereeingPage } from "@/features/admin/refereeing/pages/AdminRefereeingPage";
import { PaymentReturnPage } from "@/features/reservations/pages/PaymentReturnPage";
import { ClubCalendarPage } from "@/features/reservations/pages/ClubCalendarPage";
import { ReservationSharePaymentPage } from "@/features/reservations/pages/ReservationSharePaymentPage";
import { TournamentDetailPage } from "@/features/tournaments/pages/TournamentDetailPage";
import { TournamentsPage } from "@/features/tournaments/pages/TournamentsPage";
import { TvDisplayPage } from "@/features/tv/pages/TvDisplayPage";
import { UserSpaceDashboardPage } from "@/features/user-space/dashboard/pages/UserSpaceDashboardPage";
import { MyProfilePage } from "@/features/user-space/profile/pages/MyProfilePage";
import { MyTournamentsPage } from "@/features/user-space/tournaments/pages/MyTournamentsPage";
import { ROUTES, USER_ROLES } from "@/shared/config";
import { Forbidden } from "@/shared/pages/Forbidden";
import { NotFound } from "@/shared/pages/NotFound";

const permitted = (permission: AdminPermission, page: React.ReactNode) => (
  <PermissionRoute permission={permission}>{page}</PermissionRoute>
);
const permittedAny = (permissions: AdminPermission[], page: React.ReactNode) => (
  <PermissionRoute anyOf={permissions}>{page}</PermissionRoute>
);

const allAuthenticatedRoles = [
  USER_ROLES.visitor,
  USER_ROLES.user,
  USER_ROLES.member,
  USER_ROLES.admin,
];

export const routes = [
  { path: "/stripe/diagnostic/return", element: <TournamentStripeDiagnosticReturnPage /> },
  { path: "/stripe/connect/return", element: <TournamentStripeConnectReturnPage /> },
  { path: "/reseau", element: <NetworkDirectoryPage /> },
  { path: "/reseau/tournois", element: <NetworkDirectoryPage /> },
  { path: "/reseau/clubs", element: <NetworkDirectoryPage /> },
  { path: "/reseau/videos", element: <NetworkVideosPage /> },
  { path: "/reseau/decouvrir", element: <NetworkDiscoveryPage /> },
  { path: "/reseau/abonnement", element: <NetworkSubscriptionPage /> },
  { path: "/reseau/inscription", element: <NetworkClubRegistrationPage /> },
  { path: "/reseau/clubs/:clubSlug", element: <NetworkClubPage /> },
  { path: "/reseau/tournois/:tournamentId", element: <NetworkTournamentPage /> },
  { path: `${ROUTES.tv}/:token`, element: <TvDisplayPage /> },
  {
    path: ROUTES.platform,
    element: <PlatformProviderLayout />,
    children: [
      { path: "connexion", element: <PlatformLoginPage /> },
      {
        element: <PlatformProtectedRoute />,
        children: [{ index: true, element: <PlatformDashboardPage /> }],
      },
    ],
  },
  {
    path: ROUTES.home,
    element: typeof window !== "undefined" && isMarketingHostname(window.location.hostname) ? <Outlet /> : <MainLayout />,
    children: [
      { index: true, element: typeof window !== "undefined" && isMarketingHostname(window.location.hostname) ? <NetworkDirectoryPage /> : <HomePage /> },
      { path: ROUTES.login, element: <LoginPage /> },
      { path: ROUTES.register, element: <RegisterPage /> },
      { path: ROUTES.forgotPassword, element: <ForgotPasswordPage /> },
      { path: ROUTES.resetPassword, element: <ResetPasswordPage /> },
      { path: ROUTES.legalNotice, element: <LegalNoticePage /> },
      { path: ROUTES.privacy, element: <PrivacyPage /> },
      { path: ROUTES.terms, element: <TermsPage /> },
      { path: ROUTES.reservations, element: <ClubCalendarPage /> },
      {
        path: "/live/launch",
        element: (
          <ProtectedRoute allowedRoles={allAuthenticatedRoles}>
            <PilotokiLiveMatchLaunchPage />
          </ProtectedRoute>
        ),
      },
      {
        path: "/live/media-camera",
        element: (
          <ProtectedRoute allowedRoles={allAuthenticatedRoles}>
            <PilotokiLiveMediaCameraPage />
          </ProtectedRoute>
        ),
      },
      {
        path: "/live/camera",
        element: (
          <ProtectedRoute allowedRoles={allAuthenticatedRoles}>
            <PilotokiLiveLivekitCameraPage />
          </ProtectedRoute>
        ),
      },
      { path: ROUTES.tournaments, element: <TournamentsPage /> },
      {
        path: `${ROUTES.tournaments}/:tournamentId`,
        element: <TournamentDetailPage />,
      },
      {
        path: ROUTES.userSpace,
        element: (
          <ProtectedRoute allowedRoles={allAuthenticatedRoles}>
            <UserSpaceDashboardPage />
          </ProtectedRoute>
        ),
      },
      {
        path: ROUTES.myTournaments,
        element: (
          <ProtectedRoute allowedRoles={allAuthenticatedRoles}>
            <MyTournamentsPage />
          </ProtectedRoute>
        ),
      },
      {
        path: ROUTES.myChampionships,
        element: (
          <ProtectedRoute allowedRoles={allAuthenticatedRoles}>
            <MyChampionshipsPage />
          </ProtectedRoute>
        ),
      },
      {
        path: ROUTES.myRefereeing,
        element: (<ProtectedRoute allowedRoles={allAuthenticatedRoles}><RefereeingPage /></ProtectedRoute>),
      },
      {
        path: ROUTES.myMissions,
        element: (
          <ProtectedRoute allowedRoles={allAuthenticatedRoles}>
            <MyMissionsPage />
          </ProtectedRoute>
        ),
      },
      {
        path: ROUTES.myStatistics,
        element: (
          <ProtectedRoute allowedRoles={allAuthenticatedRoles}>
            <MyStatisticsPage />
          </ProtectedRoute>
        ),
      },
      {
        path: ROUTES.myLicence,
        element: (
          <ProtectedRoute allowedRoles={allAuthenticatedRoles}>
            <MyLicencePage />
          </ProtectedRoute>
        ),
      },
      {
        path: ROUTES.myLicenceRead,
        element: (
          <ProtectedRoute allowedRoles={allAuthenticatedRoles}>
            <LicenceReadPage />
          </ProtectedRoute>
        ),
      },
      {
        path: ROUTES.myProfile,
        element: (
          <ProtectedRoute allowedRoles={allAuthenticatedRoles}>
            <MyProfilePage />
          </ProtectedRoute>
        ),
      },
      {
        path: ROUTES.myNotifications,
        element: (
          <ProtectedRoute allowedRoles={allAuthenticatedRoles}>
            <NotificationsPage />
          </ProtectedRoute>
        ),
      },
      {
        path: ROUTES.myReservations,
        element: (
          <ProtectedRoute allowedRoles={allAuthenticatedRoles}>
            <MyReservationsPage />
          </ProtectedRoute>
        ),
      },
      {
        path: ROUTES.myPermanentSlots,
        element: (
          <ProtectedRoute allowedRoles={allAuthenticatedRoles}>
            <MyPermanentSlotsPage />
          </ProtectedRoute>
        ),
      },
      { path: ROUTES.reservationPaymentReturn, element: <PaymentReturnPage /> },
      {
        path: ROUTES.reservationSharePayment,
        element: (
          <ProtectedRoute allowedRoles={allAuthenticatedRoles}>
            <ReservationSharePaymentPage />
          </ProtectedRoute>
        ),
      },
      { path: ROUTES.forbidden, element: <Forbidden /> },
      {
        path: ROUTES.admin,
        element: (
          <ProtectedRoute>
            <AdminShell />
          </ProtectedRoute>
        ),
        children: [
          {
            index: true,
            element: permitted(ADMIN_PERMISSIONS.dashboard, <AdminPage />),
          },
          {
            path: "club/informations",
            element: permitted(
              ADMIN_PERMISSIONS.club,
              <ClubInformationPage />,
            ),
          },
          {
            path: "club/horaires",
            element: permitted(
              ADMIN_PERMISSIONS.reservations,
              <ClubHoursPage />,
            ),
          },
          {
            path: "club/fermetures",
            element: permitted(
              ADMIN_PERMISSIONS.reservations,
              <ClubClosuresPage />,
            ),
          },
          {
            path: "club/saisons",
            element: permitted(
              ADMIN_PERMISSIONS.club,
              <ClubSeasonsPage />,
            ),
          },
          {
            path: "club/tarifs",
            element: permitted(
              ADMIN_PERMISSIONS.pricing,
              <ClubPricingPage />,
            ),
          },
          {
            path: "reservations",
            element: permitted(
              ADMIN_PERMISSIONS.reservations,
              <AdminReservationsManagementPage />,
            ),
          },
          {
            path: "reservations/echanges",
            element: permitted(
              ADMIN_PERMISSIONS.reservations,
              <AdminSlotExchangePage />,
            ),
          },
          {
            path: "reservations/creneaux-permanents",
            element: permitted(
              ADMIN_PERMISSIONS.reservations,
              <AdminPermanentSlotsPage />,
            ),
          },
          {
            path: "reservations/parametres",
            element: permitted(
              ADMIN_PERMISSIONS.reservations,
              <AdminReservationsPage />,
            ),
          },
          {
            path: "reservations/suivi",
            element: permitted(
              ADMIN_PERMISSIONS.reservations,
              <AdminReservationOperationsPage />,
            ),
          },
          {
            path: "benevoles",
            element: permitted(ADMIN_PERMISSIONS.settings, <AdminVolunteersPage />),
          },
          {
            path: "utilisateurs",
            element: permitted(ADMIN_PERMISSIONS.settings, <AdminUsersPage />),
          },
          {
            path: "parametres/paiements",
            element: permitted(ADMIN_PERMISSIONS.settings, <AdminPaymentSettingsPage />),
          },
          {
            path: "paiements",
            element: permitted(
              ADMIN_PERMISSIONS.paymentsRead,
              <AdminPaymentsPage />,
            ),
          },
          {
            path: "membres",
            element: permitted(ADMIN_PERMISSIONS.members, <AdminMembersPage />),
          },
          {
            path: "membres/inscrits-sans-licence",
            element: permitted(
              ADMIN_PERMISSIONS.members,
              <AdminUnlicensedPilotokiUsersPage />,
            ),
          },
          {
            path: "membres/licences",
            element: permitted(ADMIN_PERMISSIONS.members, <AdminLicencesPage />),
          },
          {
            path: "membres/importer",
            element: permitted(ADMIN_PERMISSIONS.members, <MemberImportPage />),
          },
          {
            path: "membres/imports/:importId",
            element: permitted(
              ADMIN_PERMISSIONS.members,
              <MemberImportDetailPage />,
            ),
          },
          {
            path: "membres/imports",
            element: permitted(ADMIN_PERMISSIONS.members, <MemberImportsPage />),
          },
          {
            path: "membres/recherche-globale",
            element: permittedAny(
              [ADMIN_PERMISSIONS.members, ADMIN_PERMISSIONS.tournaments],
              <GlobalMemberSearchPage />,
            ),
          },
          {
            path: "membres/:memberId",
            element: permittedAny(
              [ADMIN_PERMISSIONS.members, ADMIN_PERMISSIONS.tournaments],
              <MemberDetailPage />,
            ),
          },
          {
            path: "evenements",
            element: permitted(
              ADMIN_PERMISSIONS.events,
              <AdminEventsPage />,
            ),
          },
          {
            path: "tournois/importer",
            element: permitted(
              ADMIN_PERMISSIONS.tournaments,
              <AdminTournamentImportPage />,
            ),
          },
          {
            path: "tournois/equipes",
            element: permitted(
              ADMIN_PERMISSIONS.tournaments,
              <AdminTournamentTeamsPage />,
            ),
          },
          {
            path: "tournois/comptes-joueurs",
            element: permitted(
              ADMIN_PERMISSIONS.tournaments,
              <AdminTournamentAccountsPage />,
            ),
          },
          {
            path: "tournois/poules",
            element: permitted(
              ADMIN_PERMISSIONS.tournaments,
              <AdminTournamentPoolsPage />,
            ),
          },
          {
            path: "tournois/qualifications",
            element: permitted(
              ADMIN_PERMISSIONS.tournaments,
              <AdminTournamentQualificationPage />,
            ),
          },
          {
            path: "tournois/planning",
            element: permitted(
              ADMIN_PERMISSIONS.tournaments,
              <AdminTournamentPlanningPage />,
            ),
          },
          {
            path: "tournois/publication",
            element: permitted(
              ADMIN_PERMISSIONS.tournaments,
              <AdminTournamentPublicationPage />,
            ),
          },
          {
            path: "tournois/reports",
            element: permitted(
              ADMIN_PERMISSIONS.tournaments,
              <AdminTournamentReschedulePage />,
            ),
          },
          {
            path: "tournois/resultats",
            element: permitted(
              ADMIN_PERMISSIONS.tournaments,
              <AdminTournamentResultsPage />,
            ),
          },
          {
            path: "tournois",
            element: permitted(
              ADMIN_PERMISSIONS.tournaments,
              <AdminTournamentsPage />,
            ),
          },
          {
            path: "championnats",
            element: permitted(
              ADMIN_PERMISSIONS.championships,
              <AdminChampionshipsPage />,
            ),
          },
          {
            path: "championnats/importer",
            element: permitted(
              ADMIN_PERMISSIONS.championships,
              <AdminChampionshipImportPage />,
            ),
          },
          {
            path: "championnats/reservations",
            element: permitted(
              ADMIN_PERMISSIONS.championships,
              <AdminChampionshipReservationsPage />,
            ),
          },
          {
            path: "championnats/arbitrage",
            element: permitted(ADMIN_PERMISSIONS.championships, <AdminRefereeingPage />),
          },
          {
            path: "championnats/resultats",
            element: permitted(
              ADMIN_PERMISSIONS.championships,
              <AdminChampionshipResultsPage />,
            ),
          },
          {
            path: "communication",
            element: permitted(
              ADMIN_PERMISSIONS.communication,
              <AdminCommunicationPage />,
            ),
          },
          {
            path: "statistiques",
            element: permitted(
              ADMIN_PERMISSIONS.statistics,
              <AdminStatisticsPage />,
            ),
          },
          {
            path: "parametres/live",
            element: permitted(
              ADMIN_PERMISSIONS.settings,
              <AdminLiveSettingsPage />,
            ),
          },
          {
            path: "parametres",
            element: permitted(
              ADMIN_PERMISSIONS.settings,
              <AdminTvSettingsPage />,
            ),
          },
        ],
      },
      { path: ROUTES.notFound, element: <NotFound /> },
    ],
  },
] satisfies Parameters<typeof createBrowserRouter>[0];

const router = createBrowserRouter(routes);

export default function AppRouter() {
  return <RouterProvider router={router} />;
}
