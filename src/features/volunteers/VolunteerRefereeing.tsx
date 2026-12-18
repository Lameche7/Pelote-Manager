import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/infrastructure/supabase/client";
import { formatMissionTime } from "./volunteerPlanningService";

type Status =
  | "proposed"
  | "created"
  | "existing"
  | "uncovered"
  | "ambiguous"
  | "finished"
  | "changed";
type Plan = {
  enabled: boolean;
  created: number;
  linked: number;
  rows: {
    match_id: string;
    resource_id: string;
    resource_name: string | null;
    starts_at: string;
    ends_at: string;
    status: Status;
    referee_name: string | null;
  }[];
};
const labels: Record<Status, string> = {
  proposed: "À affecter",
  created: "Affecté",
  existing: "Déjà couvert",
  uncovered: "Aucun arbitre compatible",
  ambiguous: "Créneau à vérifier",
  finished: "Résultat enregistré",
  changed: "Créneau modifié",
};

export function VolunteerRefereeing({
  actorId,
  clubId,
  eventId,
}: {
  actorId: string;
  clubId: string;
  eventId: string;
}) {
  const client = useQueryClient();
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState("");
  const [error, setError] = useState("");
  const queryKey = [
    "volunteer-planning",
    actorId,
    clubId,
    eventId,
    "refereeing",
  ];
  async function getPlan(applyPlan: boolean): Promise<Plan> {
    const { data, error: rpcError } = await supabase.rpc(
      "admin_volunteer_referee_plan",
      {
        target_club_id: clubId,
        target_event_id: eventId,
        apply_plan: applyPlan,
      },
    );
    if (rpcError) throw new Error(rpcError.message);
    if (!data || !Array.isArray(data.rows))
      throw new Error("Arbitrages indisponibles.");
    return data;
  }
  const plan = useQuery({
    queryKey,
    queryFn: () => getPlan(false),
    enabled: open,
    retry: false,
    refetchOnWindowFocus: true,
  });
  const proposed =
    plan.data?.rows.filter((r) => r.status === "proposed").length ?? 0;
  const existing =
    plan.data?.rows.filter((r) => r.status === "existing").length ?? 0;
  const gaps =
    plan.data?.rows.filter(
      (r) =>
        r.status === "uncovered" ||
        r.status === "ambiguous" ||
        r.status === "changed",
    ).length ?? 0;
  async function save(release: boolean) {
    if (busy || plan.isFetching) return;
    if (
      !window.confirm(
        release
          ? "Retirer uniquement les arbitrages futurs générés ici et non modifiés manuellement ?"
          : "Affecter les arbitres compatibles aux créneaux libres, sans remplacer les arbitres actuels ?",
      )
    )
      return;
    setBusy(true);
    setError("");
    setNotice("");
    try {
      if (release) {
        const { data, error: rpcError } = await supabase.rpc(
          "admin_release_volunteer_referees",
          { target_club_id: clubId, target_event_id: eventId },
        );
        if (rpcError) throw new Error(rpcError.message);
        setNotice(`${Number(data)} arbitrage(s) généré(s) retiré(s).`);
      } else {
        const result = await getPlan(true);
        setNotice(`${result.created} arbitrage(s) officiel(s) ajouté(s).`);
      }
      await Promise.all([
        client.invalidateQueries({ queryKey: ["volunteer-planning"] }),
        client.invalidateQueries({ queryKey: ["my-volunteer-missions"] }),
        client.invalidateQueries({ queryKey: ["volunteer-exchanges"] }),
      ]);
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : "Action impossible.");
    } finally {
      setBusy(false);
    }
  }
  return (
    <section className="volunteer-card">
      <h3>Arbitrage officiel du tournoi</h3>
      <p>
        Répartir les parties entre les bénévoles du poste « Arbitrage ». Les
        arbitres déjà désignés sont conservés.
      </p>
      <button
        type="button"
        className="button"
        onClick={() => setOpen(!open)}
        disabled={busy}
      >
        {open ? "Masquer les arbitrages" : "Prévisualiser les arbitrages"}
      </button>
      {open && (
        <>
          {plan.isFetching && (
            <p role="status">Vérification des créneaux et des arbitres…</p>
          )}
          {plan.isError && <p role="alert">{plan.error.message}</p>}
          {notice && <p role="status">{notice}</p>}
          {error && <p role="alert">{error}</p>}
          {plan.data && !plan.isError && (
            <>
              {!plan.data.enabled ? (
                <p>L’arbitrage officiel n’est pas activé pour ce tournoi.</p>
              ) : (
                <>
                  <p role="status">
                    {existing} déjà couvert(s) · {proposed} proposition(s) ·{" "}
                    {gaps} à traiter
                  </p>
                  {plan.data.rows.map((row) => (
                    <div
                      className="volunteer-roster-row"
                      key={`${row.match_id}:${row.resource_id}:${row.starts_at}`}
                    >
                      <span>
                        {row.resource_name ?? "Installation"} ·{" "}
                        {formatMissionTime(row.starts_at)} —{" "}
                        {formatMissionTime(row.ends_at)}
                      </span>
                      <strong>
                        {row.referee_name ? `${row.referee_name} · ` : ""}
                        {labels[row.status]}
                      </strong>
                    </div>
                  ))}
                  <button
                    type="button"
                    className="button button--primary"
                    disabled={busy || plan.isFetching || proposed === 0}
                    onClick={() => void save(false)}
                  >
                    Affecter les arbitrages proposés
                  </button>
                </>
              )}
              {plan.data.linked > 0 && (
                <>
                  <p>
                    {plan.data.linked} arbitrage(s) futur(s) généré(s) ici.
                    Retirez-les avant de republier les équipes ou de remplacer
                    un bénévole concerné. Les arbitrages manuels seront
                    conservés.
                  </p>
                  <button
                    type="button"
                    className="button"
                    disabled={busy || plan.isFetching}
                    onClick={() => void save(true)}
                  >
                    Retirer les arbitrages générés
                  </button>
                </>
              )}
            </>
          )}
        </>
      )}
    </section>
  );
}
