import { VolunteerRefereeing } from "./VolunteerRefereeing";
import { AdminVolunteerExchanges } from "./VolunteerExchanges";
import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/infrastructure/supabase/client";
import {
  AdminAvailabilityCampaign,
  useAdminVolunteerAvailability,
} from "./VolunteerAvailability";
import type { VolunteerWorkspace } from "./volunteerService";
import { formatMissionTime } from "./volunteerPlanningService";
import {
  completeAvailableTeams,
  missingNeeds,
  previewAvailableRotation,
  type TeamDraft,
  type TournamentSession,
  type VolunteerTeam,
} from "./teamPlanner";

type Workspace = {
  draft: TeamDraft | null;
  revision: string | null;
  sessions: TournamentSession[];
};
type Props = {
  clubId: string;
  actorId: string;
  event: VolunteerWorkspace["events"][number];
  grants: VolunteerWorkspace["grants"];
};
const norm = (value: string) => value.trim().toLocaleLowerCase("fr");

export function TournamentVolunteerTeams(props: Props) {
  const queryKey = [
    "volunteer-planning",
    props.actorId,
    props.clubId,
    props.event.id,
    "teams",
  ];
  const query = useQuery({
    queryKey,
    retry: false,
    queryFn: async (): Promise<Workspace> => {
      const { data, error } = await supabase.rpc("admin_volunteer_team_draft", {
        target_club_id: props.clubId,
        target_event_id: props.event.id,
      });
      if (error) throw new Error(error.message);
      if (!data || !Array.isArray(data.sessions))
        throw new Error("Planning indisponible.");
      return data as Workspace;
    },
  });
  if (query.isPending) return <p role="status">Lecture du tournoi publié…</p>;
  if (!query.data || query.isError)
    return <p role="alert">Planning du tournoi indisponible.</p>;
  return (
    <TeamEditor
      key={query.data.revision ?? "new"}
      {...props}
      workspace={query.data}
    />
  );
}

function TeamEditor({
  clubId,
  actorId,
  event,
  grants,
  workspace,
}: Props & { workspace: Workspace }) {
  const client = useQueryClient();
  const availability = useAdminVolunteerAvailability(clubId, event.id, actorId);
  const publishedKey = [
    "volunteer-planning",
    actorId,
    clubId,
    event.id,
    "published",
  ];
  const published = useQuery({
    queryKey: publishedKey,
    retry: false,
    refetchOnWindowFocus: true,
    queryFn: async (): Promise<{
      published_at: string | null;
      has_confirmed_exchanges: boolean;
      sessions: {
        starts_at: string;
        ends_at: string;
        team_name: string;
        members: { profile_id: string; name: string; post: string }[];
        needs_review: boolean;
      }[];
    }> => {
      const { data, error } = await supabase.rpc(
        "admin_published_volunteer_team_status",
        { target_club_id: clubId, target_event_id: event.id },
      );
      if (error) throw new Error(error.message);
      if (!data || !Array.isArray(data.sessions))
        throw new Error("État du planning indisponible.");
      return data;
    },
  });
  const eligible = grants.filter(
    (grant) => grant.active && (!grant.event_id || grant.event_id === event.id),
  );
  const names = new Map(
    eligible.map((grant) => [grant.profile_id, grant.name]),
  );
  const posts = [...new Set(eligible.flatMap((grant) => grant.posts))];
  const [draft, setDraft] = useState<TeamDraft>(
    workspace.draft ?? { targetCount: 1, needs: [], teams: [] },
  );
  const [post, setPost] = useState("");
  const [choice, setChoice] = useState<
    Record<string, { profileId: string; post: string }>
  >({});
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState("");
  const manualCount = draft.teams.filter((team) => team.manual).length;
  const autoCount = draft.teams.length - manualCount;
  const future = (availability.data?.sessions ?? workspace.sessions).filter(
    (session) => Date.parse(session.starts_at) > Date.now(),
  );
  const canEdit = !event.expired && !busy;
  const candidates = eligible.map((grant) => ({
    profileId: grant.profile_id,
    posts: grant.posts,
  }));
  const campaign = availability.data?.campaign;
  const campaignClosed = Boolean(
    campaign &&
    (!campaign.open || Date.parse(campaign.closes_at) <= Date.now()) &&
    !availability.isError,
  );
  const rotation = previewAvailableRotation(
    future,
    draft.teams,
    draft.needs,
    candidates,
    availability.data?.responses ?? [],
  );
  const dirty =
    !workspace.revision ||
    JSON.stringify(draft) !== JSON.stringify(workspace.draft);
  const covered = rotation.filter((session) => session.team).length;
  const canPublish =
    canEdit &&
    !dirty &&
    campaignClosed &&
    !availability.isFetching &&
    !published.isError &&
    !published.isPending &&
    rotation.length > 0 &&
    covered === rotation.length;
  async function publish() {
    if (
      !canPublish ||
      !window.confirm(
        `Publier ${rotation.length} permanences dans Mes missions ? Le précédent planning futur sera remplacé.`,
      )
    )
      return;
    const replaceExchanges = Boolean(published.data?.has_confirmed_exchanges);
    if (
      replaceExchanges &&
      !window.confirm(
        "Des échanges validés seront remplacés par la rotation des équipes. Confirmez-vous ?",
      )
    )
      return;
    setBusy(true);
    setError("");
    setNotice("");
    try {
      const { data, error: publishError } = await supabase.rpc(
        "admin_publish_volunteer_team_plan",
        {
          target_club_id: clubId,
          target_event_id: event.id,
          expected_revision: workspace.revision,
          replace_exchanges: replaceExchanges,
          rotation: rotation.map((session) => ({
            starts_at: session.starts_at,
            ends_at: session.ends_at,
            team_id: session.team?.id,
          })),
        },
      );
      if (publishError) throw new Error(publishError.message);
      setNotice(`${Number(data)} permanences publiées dans Mes missions.`);
      await client.invalidateQueries({ queryKey: publishedKey });
      await client.invalidateQueries({ queryKey: ["volunteer-exchanges"] });
      await client.invalidateQueries({ queryKey: ["my-volunteer-missions"] });
    } catch (reason) {
      setError(
        reason instanceof Error ? reason.message : "Publication impossible.",
      );
      await availability.refetch();
    } finally {
      setBusy(false);
    }
  }
  const validFor = (id: string, role: string) =>
    eligible.some(
      (grant) =>
        grant.profile_id === id &&
        grant.posts.some((p) => norm(p) === norm(role)),
    );
  const updateTeam = (team: VolunteerTeam) =>
    setDraft((old) => ({
      ...old,
      teams: old.teams.map((item) => (item.id === team.id ? team : item)),
    }));
  function generate() {
    setError("");
    try {
      if (!campaignClosed || !availability.data)
        throw new Error(
          "Clôturez la saisie des disponibilités avant de générer les équipes.",
        );
      setDraft({
        ...draft,
        teams: completeAvailableTeams(
          draft,
          candidates,
          availability.data.sessions,
          availability.data.responses,
        ),
      });
    } catch (reason) {
      setError(
        reason instanceof Error ? reason.message : "Génération impossible.",
      );
    }
  }
  async function save() {
    if (busy) return;
    setBusy(true);
    setError("");
    try {
      const { error: saveError } = await supabase.rpc(
        "admin_save_volunteer_team_draft",
        {
          target_club_id: clubId,
          target_event_id: event.id,
          expected_revision: workspace.revision,
          draft,
        },
      );
      if (saveError) throw new Error(saveError.message);
      await client.invalidateQueries({
        queryKey: ["volunteer-planning", actorId, clubId, event.id, "teams"],
      });
    } catch (reason) {
      setError(
        reason instanceof Error ? reason.message : "Enregistrement impossible.",
      );
    } finally {
      setBusy(false);
    }
  }
  return (
    <>
      {availability.isPending ? (
        <p role="status">Chargement des disponibilités…</p>
      ) : availability.isError || !availability.data ? (
        <p role="alert">Campagne de disponibilités indisponible.</p>
      ) : (
        <AdminAvailabilityCampaign
          clubId={clubId}
          eventId={event.id}
          actorId={actorId}
          workspace={availability.data}
          names={names}
          expired={event.expired}
        />
      )}
      <h3>Composition des équipes</h3>
      <p>
        {workspace.sessions.length} permanences issues du calendrier publié.{" "}
        {future.length} à venir. Les horaires ne sont pas modifiables ici.
      </p>
      <p role="status">
        {manualCount} manuelles · {autoCount} automatiques ·{" "}
        {Math.max(0, draft.targetCount - draft.teams.length)} à construire
      </p>
      {error && <p role="alert">{error}</p>}
      {notice && <p role="status">{notice}</p>}
      <fieldset disabled={!canEdit}>
        <label>
          Nombre total d’équipes
          <input
            type="number"
            min={Math.max(1, manualCount)}
            max={100}
            value={draft.targetCount}
            onChange={(e) =>
              setDraft({ ...draft, targetCount: Number(e.target.value) })
            }
          />
        </label>
        <h3>Besoins par équipe</h3>
        {draft.needs.map((need) => (
          <div key={need.post} className="volunteer-roster-row">
            <label>
              {need.post}
              <input
                type="number"
                min={1}
                max={50}
                value={need.count}
                onChange={(e) =>
                  setDraft({
                    ...draft,
                    needs: draft.needs.map((n) =>
                      n.post === need.post
                        ? { ...n, count: Number(e.target.value) }
                        : n,
                    ),
                  })
                }
              />
            </label>
            <button
              type="button"
              className="button button--small button--ghost"
              disabled={draft.teams.some((team) =>
                team.members.some((m) => norm(m.post) === norm(need.post)),
              )}
              onClick={() =>
                setDraft({
                  ...draft,
                  needs: draft.needs.filter((n) => n.post !== need.post),
                })
              }
            >
              Retirer
            </button>
          </div>
        ))}
        <label>
          Poste à couvrir
          <input
            list="team-post-options"
            value={post}
            maxLength={60}
            onChange={(e) => setPost(e.target.value)}
          />
        </label>
        <datalist id="team-post-options">
          {posts.map((p) => (
            <option key={p} value={p} />
          ))}
        </datalist>
        <button
          type="button"
          className="button button--ghost"
          disabled={
            !post.trim() ||
            draft.needs.some((n) => norm(n.post) === norm(post)) ||
            draft.needs.length >= 20
          }
          onClick={() => {
            setDraft({
              ...draft,
              needs: [...draft.needs, { post: post.trim(), count: 1 }],
            });
            setPost("");
          }}
        >
          Ajouter le besoin
        </button>
        <button
          type="button"
          className="button button--ghost"
          disabled={draft.teams.length >= draft.targetCount}
          onClick={() =>
            setDraft({
              ...draft,
              teams: [
                ...draft.teams,
                {
                  id: crypto.randomUUID(),
                  name: `Équipe ${draft.teams.length + 1}`,
                  manual: true,
                  members: [],
                },
              ],
            })
          }
        >
          Créer une équipe manuellement
        </button>
        <button
          type="button"
          className="button button--primary"
          disabled={
            !campaignClosed ||
            !draft.needs.length ||
            draft.targetCount < manualCount ||
            draft.needs.some(
              (n) => !Number.isInteger(n.count) || n.count < 1 || n.count > 50,
            )
          }
          onClick={generate}
        >
          Compléter automatiquement les équipes
        </button>
      </fieldset>
      <div className="volunteer-grid">
        {draft.teams.map((team) => {
          const picked = choice[team.id];
          const missing = missingNeeds(team, draft.needs);
          const invalid = team.members.some(
            (member) => !validFor(member.profileId, member.post),
          );
          return (
            <article className="volunteer-card" key={team.id}>
              <h3>
                {team.name} ·{" "}
                {team.manual ? "Manuelle, conservée" : "Automatique"}
              </h3>
              <p
                className={
                  missing.length || invalid
                    ? "volunteer-missing"
                    : "volunteer-covered"
                }
              >
                {invalid ? "Habilitation à vérifier · " : ""}
                {missing.length
                  ? missing.map((n) => `${n.count} ${n.post}`).join(", ") +
                    " à couvrir"
                  : "Besoins couverts"}
              </p>
              <fieldset disabled={!canEdit}>
                {team.manual && (
                  <label>
                    Nom de l’équipe
                    <input
                      value={team.name}
                      maxLength={120}
                      onChange={(e) =>
                        updateTeam({ ...team, name: e.target.value })
                      }
                    />
                  </label>
                )}
                {team.members.map((member) => (
                  <div className="volunteer-roster-row" key={member.profileId}>
                    <span>
                      {names.get(member.profileId) ?? "Compte non habilité"} ·{" "}
                      {member.post}
                    </span>
                    {team.manual && (
                      <button
                        type="button"
                        className="button button--small button--ghost"
                        onClick={() =>
                          updateTeam({
                            ...team,
                            members: team.members.filter(
                              (m) => m.profileId !== member.profileId,
                            ),
                          })
                        }
                      >
                        Retirer
                      </button>
                    )}
                  </div>
                ))}
                {team.manual ? (
                  <>
                    <label>
                      Poste
                      <select
                        value={picked?.post ?? ""}
                        onChange={(e) =>
                          setChoice({
                            ...choice,
                            [team.id]: { post: e.target.value, profileId: "" },
                          })
                        }
                      >
                        <option value="">Sélectionner</option>
                        {draft.needs.map((need) => (
                          <option key={need.post} value={need.post}>
                            {need.post}
                          </option>
                        ))}
                      </select>
                    </label>
                    <label>
                      Bénévole
                      <select
                        value={picked?.profileId ?? ""}
                        onChange={(e) =>
                          setChoice({
                            ...choice,
                            [team.id]: {
                              post: picked?.post ?? "",
                              profileId: e.target.value,
                            },
                          })
                        }
                      >
                        <option value="">Sélectionner</option>
                        {[...names]
                          .filter(
                            ([id]) =>
                              !team.members.some((m) => m.profileId === id) &&
                              validFor(id, picked?.post ?? ""),
                          )
                          .map(([id, name]) => (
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
                        !picked?.profileId ||
                        !validFor(picked.profileId, picked.post) ||
                        team.members.some(
                          (m) => m.profileId === picked.profileId,
                        )
                      }
                      onClick={() => {
                        if (!picked) return;
                        updateTeam({
                          ...team,
                          members: [...team.members, picked],
                        });
                        setChoice({
                          ...choice,
                          [team.id]: { post: picked.post, profileId: "" },
                        });
                      }}
                    >
                      Ajouter
                    </button>
                  </>
                ) : (
                  <button
                    type="button"
                    className="button button--small button--ghost"
                    onClick={() => updateTeam({ ...team, manual: true })}
                  >
                    Conserver et modifier manuellement
                  </button>
                )}
                <button
                  type="button"
                  className="button button--small button--ghost"
                  onClick={() => {
                    if (window.confirm(`Supprimer ${team.name} ?`))
                      setDraft({
                        ...draft,
                        teams: draft.teams.filter((t) => t.id !== team.id),
                      });
                  }}
                >
                  Supprimer l’équipe
                </button>
              </fieldset>
            </article>
          );
        })}
      </div>
      <button
        type="button"
        className="button button--primary"
        disabled={
          !canEdit ||
          !draft.needs.length ||
          draft.teams.length > draft.targetCount
        }
        onClick={() => void save()}
      >
        {busy ? "Enregistrement…" : "Enregistrer le brouillon des équipes"}
      </button>
      <h3>Proposition de rotation</h3>
      {!campaignClosed && (
        <p>
          Clôturez la saisie pour générer une proposition sur les réponses
          confirmées.
        </p>
      )}
      <p>
        Cette proposition exclut les conflits sportifs détectés et les autres
        missions. Rien n’est envoyé dans Mes missions avant publication.
      </p>
      {!rotation.length && <p>Aucune permanence publiée à venir.</p>}
      {campaignClosed && (
        <p role="status">
          {covered}/{rotation.length} permanences couvertes.{" "}
          {dirty && "Enregistrez le brouillon avant publication."}
        </p>
      )}
      {campaignClosed &&
        rotation.map((session) => (
          <div className="volunteer-roster-row" key={session.starts_at}>
            <span>
              {formatMissionTime(session.starts_at)} —{" "}
              {formatMissionTime(session.ends_at)} · {session.match_count}{" "}
              partie(s)
            </span>
            <strong>
              {session.team?.name ?? "Aucune équipe complète disponible"}
            </strong>
          </div>
        ))}
      <button
        type="button"
        className="button button--primary"
        disabled={!canPublish}
        onClick={() => void publish()}
      >
        {published.data?.published_at
          ? "Republier le planning des bénévoles"
          : "Publier le planning des bénévoles"}
      </button>
      {published.isError && (
        <p role="alert">Impossible de vérifier le planning déjà publié.</p>
      )}
      {published.data?.published_at && (
        <VolunteerRefereeing
          actorId={actorId}
          clubId={clubId}
          eventId={event.id}
        />
      )}
      {published.data?.published_at && (
        <AdminVolunteerExchanges
          actorId={actorId}
          clubId={clubId}
          eventId={event.id}
        />
      )}
      {published.data?.published_at && (
        <section className="volunteer-card">
          <h3>Planning bénévole publié</h3>
          <p>
            Dernière publication :{" "}
            {formatMissionTime(published.data.published_at)}
          </p>
          {published.data.sessions.map((session) => (
            <div
              className="volunteer-roster-row"
              key={`${session.starts_at}:${session.ends_at}:${session.team_name}`}
            >
              <span>
                {formatMissionTime(session.starts_at)} —{" "}
                {formatMissionTime(session.ends_at)} · {session.team_name}
                <span className="volunteer-tags">
                  {session.members.map((member) => (
                    <span key={member.profile_id}>
                      {member.name} · {member.post}
                    </span>
                  ))}
                </span>
              </span>
              {session.needs_review && (
                <strong className="volunteer-missing">
                  À vérifier : conflit, horaire ou habilitation modifiée
                </strong>
              )}
            </div>
          ))}
        </section>
      )}
    </>
  );
}
