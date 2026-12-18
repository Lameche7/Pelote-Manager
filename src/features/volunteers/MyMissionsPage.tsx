import { useQuery } from "@tanstack/react-query";
import { useAuth } from "@/shared/hooks/useAuth";
import { Link, Navigate } from "react-router-dom";
import { UserSpaceShell } from "@/features/user-space/components/UserSpaceShell";
import { ROUTES } from "@/shared/config";
import {
  MyVolunteerExchanges,
  VolunteerExchangeRequest,
} from "./VolunteerExchanges";
import { MyVolunteerAvailability } from "./VolunteerAvailability";
import { useVolunteerAccess } from "./useVolunteerAccess";
import {
  formatMissionTime,
  volunteerPlanningService,
} from "./volunteerPlanningService";
import "./volunteers.css";

export function MyMissionsPage() {
  const { access, canAccess, loading, error } = useVolunteerAccess();
  const { user } = useAuth();
  const missions = useQuery({
    queryKey: ["my-volunteer-missions", user?.id],
    queryFn: () => volunteerPlanningService.mine(),
    enabled: canAccess && Boolean(user?.id),
    retry: false,
    refetchOnMount: "always",
    refetchOnWindowFocus: true,
  });
  if (loading) return <p role="status">Vérification de vos habilitations…</p>;
  if (error) return <p role="alert">Accès aux missions indisponible.</p>;
  if (!canAccess) return <Navigate to={ROUTES.forbidden} replace />;
  return (
    <UserSpaceShell>
      <section className="simple-page volunteer-page">
        <h1>Mes missions</h1>
        <p>Vos habilitations bénévoles actives.</p>
        <div className="volunteer-grid">
          {access.map((grant) => (
            <article key={grant.id} className="volunteer-card">
              <h2>{grant.club_name}</h2>
              <p>{grant.event_title ?? "Bénévole permanent"}</p>
              {grant.ends_on && (
                <p>Jusqu’au {grant.ends_on.split("-").reverse().join("/")}</p>
              )}
              <div className="volunteer-tags">
                {grant.posts.map((post) => (
                  <span key={post}>{post}</span>
                ))}
              </div>
            </article>
          ))}
        </div>
        {user?.id && (
          <MyVolunteerAvailability key={user.id} actorId={user.id} />
        )}
        {user?.id && <MyVolunteerExchanges key={user.id} actorId={user.id} />}
        <h2>Créneaux attribués</h2>
        {missions.isFetching ? (
          <p role="status">Chargement de vos missions…</p>
        ) : missions.isError ? (
          <p role="alert">Impossible de charger vos missions.</p>
        ) : missions.data?.length ? (
          <div className="volunteer-grid">
            {missions.data.map((mission) => (
              <article key={mission.id} className="volunteer-card">
                <h3>{mission.post}</h3>
                {mission.team_name && <p>{mission.team_name}</p>}
                {mission.needs_review && (
                  <p role="alert" className="volunteer-missing">
                    Mission à vérifier : le planning ou vos disponibilités ont
                    changé. Contactez l’organisateur.
                  </p>
                )}
                <p>
                  {mission.club_name} · {mission.event_title}
                </p>
                <p>
                  {formatMissionTime(mission.starts_at)} —{" "}
                  {formatMissionTime(mission.ends_at)}
                </p>
                {!!mission.official_referee_count && (
                  <p>
                    {mission.official_referee_count} arbitrage(s) officiel(s) ·{" "}
                    <Link to={ROUTES.myRefereeing}>Mes arbitrages</Link>
                  </p>
                )}
                {user?.id && mission.can_exchange && (
                  <VolunteerExchangeRequest
                    actorId={user.id}
                    sourceId={mission.id}
                  />
                )}
              </article>
            ))}
          </div>
        ) : (
          <p className="volunteer-empty">
            Aucune mission attribuée pour le moment.
          </p>
        )}
      </section>
    </UserSpaceShell>
  );
}
