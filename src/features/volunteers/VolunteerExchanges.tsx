import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/infrastructure/supabase/client";
import { formatMissionTime } from "./volunteerPlanningService";

type Slot = { post: string; starts_at: string; ends_at: string };
type Option = {
  profile_id: string;
  name: string;
  shift_id: string | null;
  post: string | null;
  starts_at: string | null;
  ends_at: string | null;
};
type Exchange = {
  id: string;
  requester_id: string;
  requester_name: string;
  recipient_id: string;
  recipient_name: string;
  event_title: string;
  status:
    | "pending_recipient"
    | "pending_admin"
    | "declined"
    | "cancelled"
    | "approved"
    | "stale";
  source: Slot;
  target: Slot | null;
};

const labels: Record<Exchange["status"], string> = {
  pending_recipient: "En attente du bénévole",
  pending_admin: "En attente de l’administrateur",
  declined: "Refusé",
  cancelled: "Annulé",
  approved: "Validé",
  stale: "Périmé (planning ou disponibilité modifiés)",
};

function list<T>(data: unknown): T[] {
  if (!Array.isArray(data)) throw new Error("Demandes indisponibles.");
  return data as T[];
}

function SlotDetails({ slot }: { slot: Slot }) {
  return (
    <span>
      {slot.post} · {formatMissionTime(slot.starts_at)} —{" "}
      {formatMissionTime(slot.ends_at)}
    </span>
  );
}

function ExchangeDetails({ item }: { item: Exchange }) {
  return (
    <>
      <h4>
        {item.target ? "Échange" : "Remplacement"} · {item.event_title}
      </h4>
      <p>
        {item.requester_name} → {item.recipient_name} :{" "}
        <SlotDetails slot={item.source} />
      </p>
      {item.target && (
        <p>
          {item.recipient_name} → {item.requester_name} :{" "}
          <SlotDetails slot={item.target} />
        </p>
      )}
      <p>
        <strong>{labels[item.status]}</strong>
      </p>
    </>
  );
}

function useExchangeAction() {
  const client = useQueryClient();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  async function run(
    action: () => PromiseLike<{ error: { message: string } | null }>,
  ) {
    if (busy) return false;
    setBusy(true);
    setError("");
    try {
      const result = await action();
      if (result.error) throw new Error(result.error.message);
      await Promise.all([
        client.invalidateQueries({ queryKey: ["volunteer-exchanges"] }),
        client.invalidateQueries({ queryKey: ["my-volunteer-missions"] }),
        client.invalidateQueries({ queryKey: ["volunteer-planning"] }),
      ]);
      return true;
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : "Action impossible.");
      return false;
    } finally {
      setBusy(false);
    }
  }
  return { busy, error, run };
}

export function VolunteerExchangeRequest({
  actorId,
  sourceId,
}: {
  actorId: string;
  sourceId: string;
}) {
  const [open, setOpen] = useState(false);
  const [selected, setSelected] = useState("");
  const [sent, setSent] = useState(false);
  const { busy, error, run } = useExchangeAction();
  const options = useQuery({
    queryKey: ["volunteer-exchanges", actorId, sourceId, "options"],
    enabled: open,
    retry: false,
    queryFn: async () => {
      const { data, error: queryError } = await supabase.rpc(
        "my_volunteer_exchange_options",
        { source_id: sourceId },
      );
      if (queryError) throw new Error(queryError.message);
      return list<Option>(data);
    },
  });
  const keyOf = (item: Option) =>
    `${item.profile_id}:${item.shift_id ?? "replacement"}`;
  const choice = options.data?.find((item) => keyOf(item) === selected);
  async function propose() {
    if (!choice || options.isFetching) return;
    if (
      await run(() =>
        supabase.rpc("request_volunteer_exchange", {
          source_id: sourceId,
          recipient: choice.profile_id,
          target_id: choice.shift_id,
        }),
      )
    ) {
      setOpen(false);
      setSelected("");
      setSent(true);
    }
  }
  return (
    <>
      <button
        type="button"
        className="button"
        disabled={busy}
        onClick={() => {
          setOpen(!open);
          setSent(false);
        }}
      >
        {open ? "Fermer" : "Proposer un échange ou remplacement"}
      </button>
      {sent && (
        <p role="status">Proposition envoyée. Votre mission reste inchangée.</p>
      )}
      {open && (
        <div>
          <p>
            Seuls les bénévoles habilités, disponibles et sans conflit sont
            proposés.
          </p>
          {options.isFetching && (
            <p role="status">Recherche des possibilités…</p>
          )}
          {options.isError && (
            <p role="alert">Impossible de vérifier les possibilités.</p>
          )}
          {!options.isFetching && !options.isError && !options.data?.length && (
            <p>Aucune possibilité compatible.</p>
          )}
          {!!options.data?.length && (
            <>
              <label>
                Bénévole et mission proposée
                <select
                  value={selected}
                  disabled={busy || options.isFetching}
                  onChange={(e) => setSelected(e.target.value)}
                >
                  <option value="">Choisir</option>
                  {options.data.map((item) => (
                    <option key={keyOf(item)} value={keyOf(item)}>
                      {item.name} ·{" "}
                      {item.shift_id && item.starts_at
                        ? `Échange : ${item.post} le ${formatMissionTime(item.starts_at)}`
                        : "Remplacement sans échange"}
                    </option>
                  ))}
                </select>
              </label>
              <button
                type="button"
                className="button button--primary"
                disabled={!choice || busy || options.isFetching}
                onClick={() => void propose()}
              >
                Envoyer la proposition
              </button>
            </>
          )}
          {error && <p role="alert">{error}</p>}
        </div>
      )}
    </>
  );
}

export function MyVolunteerExchanges({ actorId }: { actorId: string }) {
  const { busy, error, run } = useExchangeAction();
  const query = useQuery({
    queryKey: ["volunteer-exchanges", actorId, "mine"],
    retry: false,
    refetchOnWindowFocus: true,
    queryFn: async () => {
      const { data, error: queryError } = await supabase.rpc(
        "my_volunteer_exchanges",
      );
      if (queryError) throw new Error(queryError.message);
      return list<Exchange>(data);
    },
  });
  return (
    <section className="volunteer-card">
      <h2>Mes échanges de missions</h2>
      {query.isPending && <p role="status">Chargement…</p>}
      {query.isError && <p role="alert">Demandes indisponibles.</p>}
      {error && <p role="alert">{error}</p>}
      {query.data?.length === 0 && <p>Aucune proposition.</p>}
      {query.data?.map((item) => (
        <article className="volunteer-card" key={item.id}>
          <ExchangeDetails item={item} />
          {item.recipient_id === actorId &&
            item.status === "pending_recipient" && (
              <div className="volunteer-tags">
                <button
                  type="button"
                  className="button button--primary"
                  disabled={busy}
                  onClick={() =>
                    void run(() =>
                      supabase.rpc("reply_volunteer_exchange", {
                        request_id: item.id,
                        accept: true,
                      }),
                    )
                  }
                >
                  Accepter
                </button>
                <button
                  type="button"
                  className="button"
                  disabled={busy}
                  onClick={() =>
                    void run(() =>
                      supabase.rpc("reply_volunteer_exchange", {
                        request_id: item.id,
                        accept: false,
                      }),
                    )
                  }
                >
                  Refuser
                </button>
              </div>
            )}
          {item.requester_id === actorId &&
            ["pending_recipient", "pending_admin", "stale"].includes(
              item.status,
            ) && (
              <button
                type="button"
                className="button"
                disabled={busy}
                onClick={() =>
                  void run(() =>
                    supabase.rpc("cancel_volunteer_exchange", {
                      request_id: item.id,
                    }),
                  )
                }
              >
                Annuler la demande
              </button>
            )}
        </article>
      ))}
    </section>
  );
}

export function AdminVolunteerExchanges({
  actorId,
  clubId,
  eventId,
}: {
  actorId: string;
  clubId: string;
  eventId: string;
}) {
  const { busy, error, run } = useExchangeAction();
  const query = useQuery({
    queryKey: ["volunteer-exchanges", actorId, clubId, eventId],
    retry: false,
    refetchOnWindowFocus: true,
    queryFn: async () => {
      const { data, error: queryError } = await supabase.rpc(
        "admin_volunteer_exchanges",
        { target_club_id: clubId, target_event_id: eventId },
      );
      if (queryError) throw new Error(queryError.message);
      return list<Exchange>(data);
    },
  });
  return (
    <section className="volunteer-card">
      <h3>Échanges et remplacements</h3>
      <p>
        Le planning n’est modifié qu’après l’accord du bénévole sollicité et
        votre validation.
      </p>
      {query.isPending && <p role="status">Chargement…</p>}
      {query.isError && <p role="alert">Demandes indisponibles.</p>}
      {error && <p role="alert">{error}</p>}
      {query.data?.length === 0 && <p>Aucune proposition.</p>}
      {query.data?.map((item) => (
        <article className="volunteer-card" key={item.id}>
          <ExchangeDetails item={item} />
          {item.status === "pending_admin" && (
            <div className="volunteer-tags">
              <button
                type="button"
                className="button button--primary"
                disabled={busy}
                onClick={() => {
                  if (
                    window.confirm(
                      "Valider et modifier les missions publiées ?",
                    )
                  )
                    void run(() =>
                      supabase.rpc("admin_decide_volunteer_exchange", {
                        target_club_id: clubId,
                        request_id: item.id,
                        approve: true,
                      }),
                    );
                }}
              >
                Valider
              </button>
              <button
                type="button"
                className="button"
                disabled={busy}
                onClick={() =>
                  void run(() =>
                    supabase.rpc("admin_decide_volunteer_exchange", {
                      target_club_id: clubId,
                      request_id: item.id,
                      approve: false,
                    }),
                  )
                }
              >
                Refuser
              </button>
            </div>
          )}
        </article>
      ))}
    </section>
  );
}
