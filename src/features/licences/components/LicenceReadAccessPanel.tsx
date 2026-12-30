import { useState, type FormEvent } from "react";
import { useQuery } from "@tanstack/react-query";
import { useAuth } from "@/shared/hooks/useAuth";
import {
  licenceReadService,
  type LicenceReader,
} from "../services/licenceReadService";

export function LicenceReadAccessPanel({ clubId }: { clubId: string }) {
  const { user } = useAuth();
  const [email, setEmail] = useState("");
  const [candidate, setCandidate] = useState<LicenceReader | null>(null);
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState("");
  const [error, setError] = useState("");
  const readers = useQuery({
    queryKey: ["licence-readers", user?.id, clubId],
    queryFn: () => licenceReadService.listReaders(clubId),
    enabled: Boolean(user?.id),
    retry: false,
    gcTime: 0,
    staleTime: 0,
    refetchOnWindowFocus: "always",
  });

  async function findReader(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setBusy(true);
    setCandidate(null);
    setNotice("");
    setError("");
    try {
      const result = await licenceReadService.findReader(clubId, email);
      setCandidate(result);
      if (!result) setNotice("Aucun compte confirmé avec cette adresse.");
    } catch {
      setError("Impossible de rechercher ce compte.");
    } finally {
      setBusy(false);
    }
  }

  async function changeAccess(reader: LicenceReader, enabled: boolean) {
    if (
      !enabled &&
      !window.confirm(`Retirer l'accès de ${reader.name || reader.email} ?`)
    )
      return;
    setBusy(true);
    setNotice("");
    setError("");
    try {
      await licenceReadService.setReader(clubId, reader.profileId, enabled);
      setCandidate(null);
      setEmail("");
      setNotice(enabled ? "Accès de consultation accordé." : "Accès retiré.");
      await readers.refetch();
    } catch {
      setError("Impossible de modifier l'habilitation.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <section className="admin-licences__panel">
      <h2>Accès en lecture seule</h2>
      <p>
        Les personnes habilitées verront uniquement les listes des licences
        payées dans leur espace personnel. Aucun droit administratif ni accès
        aux documents ne sera attribué.
      </p>
      {readers.isPending || readers.isFetching ? (
        <p role="status">Chargement des habilitations…</p>
      ) : readers.isError ? (
        <p role="alert">Gestion des accès indisponible ou non autorisée.</p>
      ) : (
        <>
          <form onSubmit={(event) => void findReader(event)}>
            <label>
              Adresse e-mail exacte du compte Pilotoki
              <input
                type="email"
                value={email}
                onChange={(event) => {
                  setEmail(event.target.value);
                  setCandidate(null);
                }}
                disabled={busy}
                required
              />
            </label>
            <button disabled={busy}>Rechercher</button>
          </form>
          {candidate && (
            <article className="admin-licences__request">
              <strong>{candidate.name || candidate.email}</strong>
              <p>{candidate.email}</p>
              <button
                type="button"
                disabled={
                  busy ||
                  readers.data.some(
                    (reader) => reader.profileId === candidate.profileId,
                  )
                }
                onClick={() => void changeAccess(candidate, true)}
              >
                Autoriser la consultation
              </button>
            </article>
          )}
          <h3>Utilisateurs habilités ({readers.data.length})</h3>
          {readers.data.length === 0 && <p>Aucun utilisateur habilité.</p>}
          {readers.data.map((reader) => (
            <article
              key={reader.profileId}
              className="admin-licences__request"
            >
              <header>
                <div>
                  <strong>{reader.name || reader.email}</strong>
                  <p>{reader.email}</p>
                </div>
                <button
                  type="button"
                  className="secondary"
                  disabled={busy}
                  onClick={() => void changeAccess(reader, false)}
                >
                  Retirer l'accès
                </button>
              </header>
            </article>
          ))}
        </>
      )}
      {notice && <p role="status">{notice}</p>}
      {error && <p role="alert">{error}</p>}
    </section>
  );
}
