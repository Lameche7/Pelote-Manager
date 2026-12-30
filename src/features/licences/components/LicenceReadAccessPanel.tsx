import { useEffect, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useAuth } from "@/shared/hooks/useAuth";
import {
  licenceReadService,
  type LicenceReader,
} from "../services/licenceReadService";

export function LicenceReadAccessPanel({ clubId }: { clubId: string }) {
  const { user } = useAuth();
  const [search, setSearch] = useState("");
  const [debouncedSearch, setDebouncedSearch] = useState("");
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

  useEffect(() => {
    const timer = window.setTimeout(
      () => setDebouncedSearch(search.trim()),
      250,
    );
    return () => window.clearTimeout(timer);
  }, [search]);

  const searchReady =
    debouncedSearch.length >= 2 && debouncedSearch === search.trim();
  const lookup = useQuery({
    queryKey: ["licence-reader-search", user?.id, clubId, debouncedSearch],
    queryFn: () => licenceReadService.searchReaders(clubId, debouncedSearch),
    enabled: Boolean(user?.id && searchReady && readers.isSuccess),
    retry: false,
    gcTime: 0,
    staleTime: 0,
    refetchOnWindowFocus: false,
  });
  const matches =
    searchReady && !lookup.isError && !lookup.isFetching
      ? (lookup.data ?? [])
      : [];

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
      setSearch("");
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
        Les personnes habilitées verront uniquement le tableau de suivi des
        licences dans leur espace personnel. Aucun droit administratif ni accès
        aux documents ne sera attribué.
      </p>
      {readers.isPending || readers.isFetching ? (
        <p role="status">Chargement des habilitations…</p>
      ) : readers.isError ? (
        <p role="alert">Gestion des accès indisponible ou non autorisée.</p>
      ) : (
        <>
          <label>
            Rechercher un utilisateur
            <input
              type="search"
              placeholder="Nom ou prénom"
              value={search}
              onChange={(event) => {
                setSearch(event.target.value);
                setCandidate(null);
                setNotice("");
                setError("");
              }}
              disabled={busy}
            />
          </label>
          <small>
            Les comptes liés au club sont recherchés par nom ou prénom. Pour un
            compte extérieur au club, vous pouvez saisir son e-mail exact.
          </small>
          {search.trim().length >= 2 &&
            (!searchReady || lookup.isFetching ? (
              <p role="status">Recherche…</p>
            ) : lookup.isError ? (
              <p role="alert">Recherche indisponible.</p>
            ) : matches.length === 0 ? (
              <p>Aucun utilisateur trouvé.</p>
            ) : (
              <div className="admin-licences__panel">
                {matches.map((reader) => (
                  <button
                    key={reader.profileId}
                    type="button"
                    className={
                      candidate?.profileId === reader.profileId
                        ? "active"
                        : "secondary"
                    }
                    aria-pressed={candidate?.profileId === reader.profileId}
                    onClick={() => setCandidate(reader)}
                    disabled={busy}
                  >
                    {reader.name || reader.email} · {reader.email}
                  </button>
                ))}
                {matches.length === 25 && (
                  <small>
                    Précisez votre recherche pour voir d'autres comptes.
                  </small>
                )}
              </div>
            ))}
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
            <article key={reader.profileId} className="admin-licences__request">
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
