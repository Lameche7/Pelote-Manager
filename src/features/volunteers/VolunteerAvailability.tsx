import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/infrastructure/supabase/client";
import { formatMissionTime } from "./volunteerPlanningService";
import {
  sessionKey,
  type AvailabilityResponse,
  type TournamentSession,
} from "./teamPlanner";

const conflictNames = {
  tournament: "Partie de tournoi",
  championship: "Championnat",
  refereeing: "Arbitrage",
  volunteer: "Autre mission",
};

export type AvailabilityWorkspace = {
  campaign: { closes_at: string; open: boolean } | null;
  sessions: TournamentSession[];
  responses: AvailabilityResponse[];
};

type PersonalCampaign = {
  club_id: string;
  event_id: string;
  club_name: string;
  event_title: string;
  closes_at: string;
  open: boolean;
  sessions: (TournamentSession & { available: boolean | null })[];
};

export function useAdminVolunteerAvailability(
  clubId: string,
  eventId: string,
  actorId: string,
) {
  return useQuery({
    queryKey: ["volunteer-planning", actorId, clubId, eventId, "availability"],
    retry: false,
    refetchOnWindowFocus: true,
    queryFn: async (): Promise<AvailabilityWorkspace> => {
      const { data, error } = await supabase.rpc(
        "admin_volunteer_availability",
        { target_club_id: clubId, target_event_id: eventId },
      );
      if (error) throw new Error(error.message);
      if (
        !data ||
        !Array.isArray(data.sessions) ||
        !Array.isArray(data.responses)
      )
        throw new Error("Disponibilités indisponibles.");
      return data as AvailabilityWorkspace;
    },
  });
}

export function AdminAvailabilityCampaign({
  clubId,
  eventId,
  actorId,
  workspace,
  names,
  expired,
}: {
  clubId: string;
  eventId: string;
  actorId: string;
  workspace: AvailabilityWorkspace;
  names: Map<string, string>;
  expired: boolean;
}) {
  const client = useQueryClient();
  const [hours, setHours] = useState(72);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const { campaign, sessions, responses } = workspace;
  const open = Boolean(
    campaign?.open && Date.parse(campaign.closes_at) > Date.now(),
  );
  const byPerson = new Map<string, number>();
  for (const response of responses)
    byPerson.set(
      response.profile_id,
      (byPerson.get(response.profile_id) ?? 0) + 1,
    );
  const complete = sessions.length
    ? [...names.keys()].filter(
        (id) => (byPerson.get(id) ?? 0) === sessions.length,
      ).length
    : 0;
  async function change(close: boolean) {
    if (busy) return;
    setBusy(true);
    setError("");
    setNotice("");
    try {
      const result = await (close
        ? supabase.rpc("admin_close_volunteer_availability_campaign", {
            target_club_id: clubId,
            target_event_id: eventId,
          })
        : supabase.rpc("admin_set_volunteer_availability_campaign", {
            target_club_id: clubId,
            target_event_id: eventId,
            hours,
          }));
      if (result.error) throw new Error(result.error.message);
      await client.invalidateQueries({
        queryKey: [
          "volunteer-planning",
          actorId,
          clubId,
          eventId,
          "availability",
        ],
      });
      await client.invalidateQueries({
        queryKey: ["my-volunteer-availability"],
      });
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : "Action impossible.");
    } finally {
      setBusy(false);
    }
  }
  async function relaunch() {
    if (
      busy ||
      !window.confirm(
        "Programmer une relance aux bénévoles qui n’ont pas terminé leurs réponses ?",
      )
    )
      return;
    setBusy(true);
    setError("");
    setNotice("");
    try {
      const { data, error: relaunchError } = await supabase.rpc(
        "admin_relaunch_volunteer_availability",
        {
          target_club_id: clubId,
          target_event_id: eventId,
        },
      );
      if (relaunchError) throw new Error(relaunchError.message);
      const count = Number(data ?? 0);
      setNotice(
        count
          ? `${count} relance(s) programmée(s).`
          : "Aucune nouvelle relance à programmer (réponses complètes ou notification récente). ",
      );
    } catch (reason) {
      setError(
        reason instanceof Error ? reason.message : "Relance impossible.",
      );
    } finally {
      setBusy(false);
    }
  }
  return (
    <section className="volunteer-card">
      <h3>Campagne de disponibilités</h3>
      {!campaign ? (
        <p>Pas encore ouverte.</p>
      ) : (
        <p>
          {open ? "Ouverte" : "Clôturée"} · échéance :{" "}
          {formatMissionTime(campaign.closes_at)}
        </p>
      )}
      <p>
        {complete}/{names.size} bénévoles ont répondu à toutes les permanences à
        venir. {sessions.length} permanences à renseigner.
      </p>
      {error && <p role="alert">{error}</p>}
      {notice && <p role="status">{notice}</p>}
      <button
        type="button"
        className="button button--ghost"
        disabled={busy}
        onClick={() =>
          void client.invalidateQueries({
            queryKey: [
              "volunteer-planning",
              actorId,
              clubId,
              eventId,
              "availability",
            ],
          })
        }
      >
        Actualiser les réponses
      </button>
      <fieldset disabled={busy || expired}>
        <label>
          Durée de saisie
          <select
            value={hours}
            onChange={(e) => setHours(Number(e.target.value))}
          >
            {[24, 48, 72, 96, 120, 144, 168].map((h) => (
              <option value={h} key={h}>
                {h / 24} jour(s)
              </option>
            ))}
          </select>
        </label>
        <button
          className="button button--primary"
          type="button"
          disabled={!sessions.length}
          onClick={() => void change(false)}
        >
          {open
            ? "Modifier l’échéance"
            : campaign
              ? "Rouvrir la saisie"
              : "Ouvrir la saisie"}
        </button>
        {open && (
          <button
            type="button"
            className="button button--ghost"
            disabled={!sessions.length || complete >= names.size}
            onClick={() => void relaunch()}
          >
            Relancer les réponses en attente
          </button>
        )}
        {open && (
          <button
            className="button button--ghost"
            type="button"
            onClick={() => {
              if (
                window.confirm(
                  "Clôturer la saisie des disponibilités maintenant ?",
                )
              )
                void change(true);
            }}
          >
            Clôturer maintenant
          </button>
        )}
      </fieldset>
      {open && (
        <p>
          Les notifications d’ouverture et les relances automatiques sont
          ciblées. Une relance manuelle ne double pas une notification récente.
        </p>
      )}
      {campaign && (
        <details>
          <summary>Suivi des réponses</summary>
          {[...names].map(([id, name]) => (
            <div key={id} className="volunteer-roster-row">
              <span>{name}</span>
              <strong>
                {byPerson.get(id) ?? 0}/{sessions.length}
              </strong>
            </div>
          ))}
        </details>
      )}
      {campaign && responses.some((answer) => answer.conflicts?.length) && (
        <details>
          <summary>
            Conflits détectés (
            {responses.filter((answer) => answer.conflicts?.length).length})
          </summary>
          {responses
            .filter((answer) => answer.conflicts?.length)
            .map((answer) => (
              <div
                className="volunteer-roster-row"
                key={`${answer.profile_id}:${sessionKey(answer)}`}
              >
                <span>
                  {names.get(answer.profile_id) ?? "Bénévole"} ·{" "}
                  {formatMissionTime(answer.starts_at)}
                </span>
                <strong className="volunteer-missing">
                  {answer.conflicts
                    ?.map((kind) => conflictNames[kind])
                    .join(", ")}
                </strong>
              </div>
            ))}
        </details>
      )}
      {campaign && (
        <details>
          <summary>Disponibilités par permanence</summary>
          {sessions.map((session) => {
            const list = responses.filter(
              (r) => sessionKey(r) === sessionKey(session),
            );
            return (
              <div key={sessionKey(session)} className="volunteer-roster-row">
                <span>
                  {formatMissionTime(session.starts_at)} —{" "}
                  {formatMissionTime(session.ends_at)}
                </span>
                <strong>
                  {
                    list.filter((r) => r.available && !r.conflicts?.length)
                      .length
                  }{" "}
                  disponibles sans conflit ·{" "}
                  {list.filter((r) => !r.available).length} non ·{" "}
                  {Math.max(0, names.size - list.length)} sans réponse
                </strong>
              </div>
            );
          })}
        </details>
      )}
    </section>
  );
}

export function MyVolunteerAvailability({ actorId }: { actorId: string }) {
  const query = useQuery({
    queryKey: ["my-volunteer-availability", actorId],
    retry: false,
    refetchOnMount: "always",
    refetchOnWindowFocus: true,
    queryFn: async (): Promise<PersonalCampaign[]> => {
      const { data, error } = await supabase.rpc("my_volunteer_availability");
      if (error) throw new Error(error.message);
      if (!Array.isArray(data))
        throw new Error("Disponibilités indisponibles.");
      return data as PersonalCampaign[];
    },
  });
  if (query.isPending)
    return <p role="status">Chargement des disponibilités…</p>;
  if (query.isError)
    return (
      <p role="alert">Impossible de charger les campagnes de disponibilités.</p>
    );
  if (!query.data?.length) return null;
  return (
    <section className="volunteer-page">
      <h2>Mes disponibilités</h2>
      {query.data.map((campaign) => (
        <CampaignResponses
          key={`${campaign.club_id}:${campaign.event_id}`}
          actorId={actorId}
          campaign={campaign}
        />
      ))}
    </section>
  );
}

function CampaignResponses({
  actorId,
  campaign,
}: {
  actorId: string;
  campaign: PersonalCampaign;
}) {
  const client = useQueryClient();
  const [changes, setChanges] = useState<Record<string, boolean | null>>({});
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const open = campaign.open && Date.parse(campaign.closes_at) > Date.now();
  const current = (session: PersonalCampaign["sessions"][number]) =>
    Object.prototype.hasOwnProperty.call(changes, sessionKey(session))
      ? changes[sessionKey(session)]
      : session.available;
  async function save() {
    setBusy(true);
    setError("");
    setNotice("");
    try {
      const answers = campaign.sessions
        .filter((s) =>
          Object.prototype.hasOwnProperty.call(changes, sessionKey(s)),
        )
        .map((s) => ({
          starts_at: s.starts_at,
          ends_at: s.ends_at,
          available: changes[sessionKey(s)],
        }));
      const { error: saveError } = await supabase.rpc(
        "save_my_volunteer_availability",
        {
          target_club_id: campaign.club_id,
          target_event_id: campaign.event_id,
          answers,
        },
      );
      if (saveError) throw new Error(saveError.message);
      await client.invalidateQueries({
        queryKey: ["my-volunteer-availability", actorId],
      });
      setChanges({});
      setNotice("Disponibilités enregistrées.");
    } catch (reason) {
      setError(
        reason instanceof Error ? reason.message : "Enregistrement impossible.",
      );
    } finally {
      setBusy(false);
    }
  }
  const answered = campaign.sessions.filter((s) => current(s) !== null).length;
  return (
    <article className="volunteer-card">
      <h3>{campaign.event_title}</h3>
      <p>
        {campaign.club_name} ·{" "}
        {open
          ? `Répondre avant le ${formatMissionTime(campaign.closes_at)}`
          : "Saisie clôturée"}
      </p>
      <p>
        {answered}/{campaign.sessions.length} réponses renseignées.
      </p>
      {error && <p role="alert">{error}</p>}
      {notice && <p role="status">{notice}</p>}
      <fieldset disabled={!open || busy}>
        {open && (
          <button
            type="button"
            className="button button--ghost"
            onClick={() =>
              setChanges(
                Object.fromEntries(
                  campaign.sessions.map((s) => [sessionKey(s), true]),
                ),
              )
            }
          >
            Disponible sur toutes les permanences
          </button>
        )}
        {campaign.sessions.map((session) => (
          <label key={sessionKey(session)}>
            {formatMissionTime(session.starts_at)} —{" "}
            {formatMissionTime(session.ends_at)}
            <select
              value={
                current(session) === null ? "" : current(session) ? "yes" : "no"
              }
              onChange={(e) =>
                setChanges({
                  ...changes,
                  [sessionKey(session)]:
                    e.target.value === "" ? null : e.target.value === "yes",
                })
              }
            >
              <option value="">Non renseigné</option>
              <option value="yes">Disponible</option>
              <option value="no">Indisponible</option>
            </select>
          </label>
        ))}
        {open && (
          <button
            type="button"
            className="button button--primary"
            disabled={!Object.keys(changes).length}
            onClick={() => void save()}
          >
            {busy ? "Enregistrement…" : "Enregistrer mes disponibilités"}
          </button>
        )}
      </fieldset>
    </article>
  );
}
