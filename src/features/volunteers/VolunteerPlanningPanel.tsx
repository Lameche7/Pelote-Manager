import { useState, type FormEvent } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { TournamentVolunteerTeams } from "./TournamentVolunteerTeams";
import type { VolunteerWorkspace } from "./volunteerService";
import {
  formatMissionTime,
  volunteerPlanningService,
  type Shift,
} from "./volunteerPlanningService";

export function VolunteerPlanningPanel({
  clubId,
  actorId,
  data,
}: {
  clubId: string;
  actorId: string;
  data: VolunteerWorkspace;
}) {
  const [eventId, setEventId] = useState("");
  const event = data.events.find((item) => item.id === eventId);
  return (
    <section className="volunteer-card">
      <h2>Planning des bénévoles</h2>
      <label>
        Manifestation
        <select value={eventId} onChange={(e) => setEventId(e.target.value)}>
          <option value="">Sélectionner une manifestation</option>
          {data.events.map((item) => (
            <option key={item.id} value={item.id}>
              {item.title}
            </option>
          ))}
        </select>
      </label>
      {event?.tournament_id ? (
        <TournamentVolunteerTeams
          key={event.id}
          event={event}
          clubId={clubId}
          actorId={actorId}
          grants={data.grants}
        />
      ) : event ? (
        <EventPlanning
          key={event.id}
          event={event}
          clubId={clubId}
          actorId={actorId}
          grants={data.grants}
        />
      ) : (
        <p>Choisissez un tournoi ou une manifestation.</p>
      )}
    </section>
  );
}

function EventPlanning({
  event,
  clubId,
  actorId,
  grants,
}: {
  event: VolunteerWorkspace["events"][number];
  clubId: string;
  actorId: string;
  grants: VolunteerWorkspace["grants"];
}) {
  const client = useQueryClient();
  const queryKey = ["volunteer-planning", actorId, clubId, event.id];
  const planner = useQuery({
    queryKey,
    queryFn: () => volunteerPlanningService.list(clubId, event.id),
    retry: false,
  });
  const [draft, setDraft] = useState({
    post: "",
    start: `${event.starts_on}T10:00`,
    end: `${event.starts_on}T12:00`,
    needed: 1,
  });
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [selected, setSelected] = useState<Record<string, string>>({});
  const eligible = grants.filter(
    (grant) => grant.active && (!grant.event_id || grant.event_id === event.id),
  );
  const posts = [...new Set(eligible.flatMap((grant) => grant.posts))];

  async function save(action: () => Promise<unknown>) {
    if (busy) return;
    setBusy(true);
    setError("");
    try {
      await action();
      await client.invalidateQueries({ queryKey });
      await client.invalidateQueries({ queryKey: ["my-volunteer-missions"] });
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : "Échec de l’action.");
    } finally {
      setBusy(false);
    }
  }
  function createShift(e: FormEvent) {
    e.preventDefault();
    void save(() => volunteerPlanningService.create(clubId, event.id, draft));
  }
  function candidates(shift: Shift) {
    return [
      ...new Map(
        eligible
          .filter((grant) =>
            grant.posts.some(
              (post) =>
                post.toLocaleLowerCase("fr") ===
                shift.post.toLocaleLowerCase("fr"),
            ),
          )
          .filter(
            (grant) =>
              !shift.assignments.some(
                (a) => a.valid && a.profile_id === grant.profile_id,
              ),
          )
          .map((grant) => [grant.profile_id, grant.name] as const),
      ).entries(),
    ];
  }
  if (planner.isPending) return <p role="status">Chargement du planning…</p>;
  if (planner.isError || !planner.data)
    return <p role="alert">Planning indisponible.</p>;
  const shifts = planner.data;
  const open = shifts.filter((shift) => !shift.cancelled);
  const required = open.reduce((sum, shift) => sum + shift.required_count, 0);
  const assigned = open.reduce(
    (sum, shift) => sum + shift.assignments.filter((a) => a.valid).length,
    0,
  );
  return (
    <>
      <p role="status">
        {assigned}/{required} postes pourvus ·{" "}
        {Math.max(0, required - assigned)} places à couvrir
      </p>
      {error && <p role="alert">{error}</p>}
      {!event.expired && (
        <form onSubmit={createShift} className="volunteer-shift-form">
          <fieldset disabled={busy}>
            <legend>Ajouter un créneau</legend>
            <label>
              Poste
              <input
                required
                maxLength={60}
                list="volunteer-posts"
                value={draft.post}
                onChange={(e) => setDraft({ ...draft, post: e.target.value })}
              />
            </label>
            <datalist id="volunteer-posts">
              {posts.map((post) => (
                <option key={post} value={post} />
              ))}
            </datalist>
            <label>
              Début (heure de Paris)
              <input
                type="datetime-local"
                required
                value={draft.start}
                onChange={(e) => setDraft({ ...draft, start: e.target.value })}
              />
            </label>
            <label>
              Fin (heure de Paris)
              <input
                type="datetime-local"
                required
                value={draft.end}
                onChange={(e) => setDraft({ ...draft, end: e.target.value })}
              />
            </label>
            <label>
              Nombre de bénévoles
              <input
                type="number"
                required
                min={1}
                max={50}
                step={1}
                value={draft.needed}
                onChange={(e) =>
                  setDraft({ ...draft, needed: Number(e.target.value) })
                }
              />
            </label>
            <button type="submit" className="button button--primary">
              Ajouter le créneau
            </button>
          </fieldset>
        </form>
      )}
      {shifts.length === 0 && <p>Aucun créneau pour cette manifestation.</p>}
      <div className="volunteer-grid">
        {shifts.map((shift) => {
          const count = shift.assignments.filter((a) => a.valid).length;
          const available = candidates(shift);
          const canEdit = !event.expired && !shift.cancelled;
          return (
            <article key={shift.id} className="volunteer-card">
              <div className="volunteer-shift-heading">
                <h3>{shift.post}</h3>
                <strong
                  className={
                    count >= shift.required_count
                      ? "volunteer-covered"
                      : "volunteer-missing"
                  }
                >
                  {shift.cancelled
                    ? "Annulé"
                    : `${count}/${shift.required_count}`}
                </strong>
              </div>
              <p>
                {formatMissionTime(shift.starts_at)} —{" "}
                {formatMissionTime(shift.ends_at)}
              </p>
              {shift.assignments.map((a) => (
                <div key={a.profile_id} className="volunteer-roster-row">
                  <span>
                    {a.name}
                    {!a.valid && " · Habilitation modifiée ou retirée"}
                  </span>
                  {canEdit && (
                    <button
                      type="button"
                      className="button button--small button--ghost"
                      disabled={busy}
                      onClick={() =>
                        void save(() =>
                          volunteerPlanningService.remove(
                            clubId,
                            shift.id,
                            a.profile_id,
                          ),
                        )
                      }
                    >
                      Retirer
                    </button>
                  )}
                </div>
              ))}
              {canEdit && count < shift.required_count && (
                <>
                  <label>
                    Bénévole habilité
                    <select
                      value={selected[shift.id] ?? ""}
                      onChange={(e) =>
                        setSelected({ ...selected, [shift.id]: e.target.value })
                      }
                    >
                      <option value="">Sélectionner</option>
                      {available.map(([id, name]) => (
                        <option key={id} value={id}>
                          {name}
                        </option>
                      ))}
                    </select>
                  </label>
                  <button
                    type="button"
                    className="button button--small button--primary"
                    disabled={
                      busy ||
                      !available.some(([id]) => id === selected[shift.id])
                    }
                    onClick={() =>
                      void save(() =>
                        volunteerPlanningService.assign(
                          clubId,
                          shift.id,
                          selected[shift.id],
                        ),
                      )
                    }
                  >
                    Affecter
                  </button>
                </>
              )}
              {canEdit && (
                <button
                  type="button"
                  className="button button--small button--ghost"
                  disabled={busy}
                  onClick={() => {
                    if (
                      window.confirm("Annuler ce créneau et ses affectations ?")
                    )
                      void save(() =>
                        volunteerPlanningService.cancel(clubId, shift.id),
                      );
                  }}
                >
                  Annuler le créneau
                </button>
              )}
            </article>
          );
        })}
      </div>
    </>
  );
}
