import { useState, type FormEvent } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { useAdminAccess } from "@/features/admin/access/AdminAccessProvider";
import { useAuth } from "@/shared/hooks/useAuth";
import { volunteerService, type VolunteerWorkspace } from "./volunteerService";
import { VolunteerPlanningPanel } from "./VolunteerPlanningPanel";
import "./volunteers.css";

const initialEvent = { tournamentId: "", title: "", start: "", end: "" };
const initialGrant = { profileId: "", email: "", eventId: "", posts: "" };
const suggestedPosts = [
  "Arbitrage",
  "Bar / buvette",
  "Cuisine",
  "Accueil",
  "Entretien",
  "Installation",
  "Rangement",
];

export function AdminVolunteersPage() {
  const { access } = useAdminAccess();
  const { user } = useAuth();
  if (!access || !user) return <p role="alert">Club non autorisé.</p>;
  return (
    <VolunteerManager
      key={`${user.id}:${access.clubId}`}
      clubId={access.clubId}
      actorId={user.id}
      clubName={access.clubName}
    />
  );
}

function VolunteerManager({
  clubId,
  clubName,
  actorId,
}: {
  clubId: string;
  clubName: string;
  actorId: string;
}) {
  const client = useQueryClient();
  const queryKey = ["admin-volunteers", actorId, clubId];
  const workspace = useQuery({
    queryKey,
    queryFn: () => volunteerService.workspace(clubId),
    retry: false,
  });
  const [event, setEvent] = useState(initialEvent);
  const [grant, setGrant] = useState(initialGrant);
  const [search, setSearch] = useState("");
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState("");
  const [error, setError] = useState("");

  async function save(
    action: () => Promise<void>,
    message: string,
    onSuccess?: () => void,
  ) {
    if (busy) return;
    setBusy(true);
    setError("");
    setNotice("");
    try {
      await action();
      onSuccess?.();
      await client.invalidateQueries({ queryKey });
      await client.invalidateQueries({
        queryKey: ["volunteer-planning", actorId, clubId],
      });
      await client.invalidateQueries({
        queryKey: ["my-volunteer-access", actorId],
      });
      setNotice(message);
    } catch (reason) {
      setError(
        reason instanceof Error ? reason.message : "L’enregistrement a échoué.",
      );
    } finally {
      setBusy(false);
    }
  }

  function createEvent(e: FormEvent) {
    e.preventDefault();
    void save(
      () => volunteerService.createEvent(clubId, event),
      "Manifestation créée.",
      () => setEvent(initialEvent),
    );
  }

  function grantAccess(e: FormEvent) {
    e.preventDefault();
    const posts = [
      ...new Set(
        grant.posts
          .split(",")
          .map((post) => post.trim())
          .filter(Boolean),
      ),
    ];
    void save(
      () => volunteerService.grant(clubId, { ...grant, posts }),
      "Habilitation enregistrée.",
      () => setGrant(initialGrant),
    );
  }

  function selectTournament(id: string, data: VolunteerWorkspace) {
    const tournament = data.tournaments.find((item) => item.id === id);
    setEvent(
      tournament
        ? {
            tournamentId: id,
            title: tournament.name,
            start: tournament.starts_on,
            end: tournament.ends_on,
          }
        : { ...initialEvent },
    );
  }

  function appendPost(post: string) {
    const posts = grant.posts
      .split(",")
      .map((item) => item.trim())
      .filter(Boolean);
    if (!posts.includes(post))
      setGrant({ ...grant, posts: [...posts, post].join(", ") });
  }

  if (workspace.isPending)
    return <p role="status">Chargement des bénévoles…</p>;
  if (workspace.isError || !workspace.data)
    return <p role="alert">Espace bénévoles indisponible pour ce club.</p>;
  const data = workspace.data;
  const candidates = data.candidates.filter(
    (candidate) =>
      `${candidate.name} ${candidate.email}`
        .toLocaleLowerCase("fr")
        .includes(search.toLocaleLowerCase("fr")) ||
      candidate.id === grant.profileId,
  );
  const active = data.grants.filter((item) => item.active);
  const distinctVolunteers = new Set(active.map((item) => item.profile_id))
    .size;
  const plural = distinctVolunteers === 1 ? "" : "s";
  return (
    <section
      className="simple-page volunteer-page"
      aria-labelledby="volunteer-title"
    >
      <header>
        <h1 id="volunteer-title">Gestion des bénévoles</h1>
        <p>
          {clubName} · {distinctVolunteers} bénévole{plural} actif{plural}
        </p>
      </header>
      {error && <p role="alert">{error}</p>}
      {notice && <p role="status">{notice}</p>}
      <div className="volunteer-grid">
        <form className="volunteer-card" onSubmit={grantAccess}>
          <h2>Désigner un bénévole</h2>
          <fieldset disabled={busy}>
            <label>
              Rechercher un compte du club
              <input
                type="search"
                value={search}
                onChange={(e) => setSearch(e.target.value)}
                placeholder="Nom ou e-mail"
              />
            </label>
            <label>
              Compte
              <select
                value={grant.profileId}
                onChange={(e) =>
                  setGrant({ ...grant, profileId: e.target.value, email: "" })
                }
              >
                <option value="">Autre compte Pilotoki (e-mail exact)</option>
                {candidates.map((candidate) => (
                  <option key={candidate.id} value={candidate.id}>
                    {candidate.name} · {candidate.email}
                  </option>
                ))}
              </select>
            </label>
            {!grant.profileId && (
              <label>
                E-mail du compte confirmé
                <input
                  type="email"
                  required
                  maxLength={254}
                  value={grant.email}
                  onChange={(e) =>
                    setGrant({ ...grant, email: e.target.value })
                  }
                />
              </label>
            )}
            <label>
              Habilitation
              <select
                value={grant.eventId}
                onChange={(e) =>
                  setGrant({ ...grant, eventId: e.target.value })
                }
              >
                <option value="">Permanente — club</option>
                {data.events
                  .filter((item) => !item.expired)
                  .map((item) => (
                    <option key={item.id} value={item.id}>
                      {item.title} (jusqu’au {item.ends_on})
                    </option>
                  ))}
              </select>
            </label>
            <label>
              Postes autorisés
              <input
                required
                value={grant.posts}
                onChange={(e) => setGrant({ ...grant, posts: e.target.value })}
                placeholder="Bar, cuisine…"
              />
            </label>
            <div className="volunteer-tags">
              {suggestedPosts.map((post) => (
                <button
                  key={post}
                  type="button"
                  className="button button--small button--ghost"
                  onClick={() => appendPost(post)}
                >
                  + {post}
                </button>
              ))}
            </div>
            <button type="submit" className="button button--primary">
              Enregistrer l’habilitation
            </button>
          </fieldset>
        </form>
        <form className="volunteer-card" onSubmit={createEvent}>
          <h2>Créer une manifestation</h2>
          <fieldset disabled={busy}>
            <label>
              Tournoi associé
              <select
                value={event.tournamentId}
                onChange={(e) => selectTournament(e.target.value, data)}
              >
                <option value="">Manifestation indépendante</option>
                {data.tournaments.map((tournament) => (
                  <option key={tournament.id} value={tournament.id}>
                    {tournament.name}
                  </option>
                ))}
              </select>
            </label>
            <label>
              Intitulé
              <input
                required
                maxLength={120}
                value={event.title}
                onChange={(e) => setEvent({ ...event, title: e.target.value })}
              />
            </label>
            <label>
              Début
              <input
                type="date"
                readOnly={Boolean(event.tournamentId)}
                required
                value={event.start}
                onChange={(e) => setEvent({ ...event, start: e.target.value })}
              />
            </label>
            <label>
              Fin
              <input
                type="date"
                readOnly={Boolean(event.tournamentId)}
                required
                min={event.start}
                value={event.end}
                onChange={(e) => setEvent({ ...event, end: e.target.value })}
              />
            </label>
            <button type="submit" className="button button--primary">
              Créer la manifestation
            </button>
          </fieldset>
          <p>
            Les habilitations temporaires expirent à la fin de la manifestation.
          </p>
        </form>
      </div>
      <VolunteerPlanningPanel clubId={clubId} actorId={actorId} data={data} />
      <section className="volunteer-card">
        <h2>Habilitations</h2>
        {data.grants.length === 0 && <p>Aucun bénévole désigné.</p>}
        <div className="volunteer-roster">
          {data.grants.map((item) => (
            <article key={item.id} className="volunteer-roster-row">
              <div>
                <strong>{item.name}</strong>
                <p>
                  {item.event_title ?? "Permanente"} ·{" "}
                  {item.active ? "Active" : "Inactive"}
                </p>
                <div className="volunteer-tags">
                  {item.posts.map((post) => (
                    <span key={post}>{post}</span>
                  ))}
                </div>
              </div>
              {item.active && (
                <button
                  type="button"
                  className="button button--small button--ghost"
                  disabled={busy}
                  onClick={() => {
                    if (
                      window.confirm(
                        `Retirer cette habilitation à ${item.name} ?`,
                      )
                    ) {
                      void save(
                        () => volunteerService.revoke(clubId, item.id),
                        "Habilitation retirée.",
                      );
                    }
                  }}
                >
                  Retirer
                </button>
              )}
            </article>
          ))}
        </div>
      </section>
    </section>
  );
}
