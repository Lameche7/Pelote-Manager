import { useEffect, useState } from "react";
import {
  liveBroadcasterService,
  type LiveBroadcaster,
} from "@/features/admin/live/services/liveBroadcasterService";

export function LiveBroadcastersPanel({ clubId }: { clubId: string }) {
  const [members, setMembers] = useState<LiveBroadcaster[]>([]);
  const [profileId, setProfileId] = useState("");
  const [startsOn, setStartsOn] = useState("");
  const [expiresOn, setExpiresOn] = useState("");
  const [search, setSearch] = useState("");
  const [busy, setBusy] = useState(false);
  const [loaded, setLoaded] = useState(false);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");
  useEffect(() => {
    let active = true;
    setLoaded(false);
    setMembers([]);
    setProfileId("");
    setError("");
    void liveBroadcasterService
      .list(clubId)
      .then((rows) => {
        if (active) {
          setMembers(rows);
          setLoaded(true);
        }
      })
      .catch(() => {
        if (active) setError("Impossible de charger les diffuseurs autorisés.");
      });
    return () => {
      active = false;
    };
  }, [clubId]);
  const change = async (id: string, enabled: boolean) => {
    if (!id || busy) return;
    if (
      !enabled &&
      !window.confirm(
        "Retirer cette autorisation de diffusion ? Un direct déjà lancé devra être terminé par un administrateur.",
      )
    )
      return;
    setBusy(true);
    setError("");
    setMessage("");
    try {
      const startsAt = startsOn ? new Date(startsOn + "T00:00:00") : new Date();
      const expiresAt = expiresOn ? new Date(expiresOn + "T00:00:00") : null;
      if (expiresAt) expiresAt.setDate(expiresAt.getDate() + 1);
      if (enabled && expiresAt && expiresAt <= startsAt)
        throw new Error("La fin de validité doit être postérieure au début.");
      await liveBroadcasterService.set(
        clubId,
        id,
        enabled,
        enabled ? startsAt.toISOString() : new Date().toISOString(),
        enabled ? (expiresAt?.toISOString() ?? null) : null,
      );
      setMembers(await liveBroadcasterService.list(clubId));
      setMessage(
        enabled ? "Autorisation enregistrée." : "Autorisation retirée.",
      );
      setProfileId("");
    } catch (reason) {
      setError(
        reason instanceof Error
          ? reason.message
          : "Autorisation non enregistrée.",
      );
    } finally {
      setBusy(false);
    }
  };
  return (
    <section className="admin-card admin-live-settings__prepare">
      <h2>Gestion des diffuseurs</h2>
      <p>
        Autorisez un licencié à diffuser les parties du club depuis le
        calendrier, avec son propre compte. Aucun accès aux paramètres du club
        ni à la connexion Google.
      </p>
      <p>
        Les dates sont exprimées dans l'heure locale de votre appareil. La date
        de fin est incluse.
      </p>
      <label>
        Rechercher un licencié
        <input
          value={search}
          onChange={(event) => setSearch(event.target.value)}
        />
      </label>
      <label>
        Licencié
        <select
          value={profileId}
          onChange={(event) => setProfileId(event.target.value)}
          disabled={busy || !loaded}
        >
          <option value="">Choisir un compte</option>
          {members
            .filter(
              (member) =>
                member.eligible &&
                member.name
                  .toLocaleLowerCase()
                  .includes(search.toLocaleLowerCase()),
            )
            .map((member) => (
              <option key={member.profile_id} value={member.profile_id}>
                {member.name}
              </option>
            ))}
        </select>
      </label>
      <label>
        Début (facultatif, immédiat par défaut)
        <input
          type="date"
          value={startsOn}
          onChange={(event) => setStartsOn(event.target.value)}
        />
      </label>
      <label>
        Fin (facultatif, autorisation permanente par défaut)
        <input
          type="date"
          value={expiresOn}
          onChange={(event) => setExpiresOn(event.target.value)}
        />
      </label>
      <button
        type="button"
        disabled={busy || !profileId || !loaded}
        onClick={() => void change(profileId, true)}
      >
        Autoriser la diffusion
      </button>
      {members
        .filter((member) => member.granted)
        .map((member) => (
          <div key={member.profile_id}>
            <strong>{member.name}</strong>
            {" — "}
            {!member.eligible
              ? "Compte non éligible"
              : member.expires_at && Date.parse(member.expires_at) <= Date.now()
                ? "Expirée"
                : member.starts_at && Date.parse(member.starts_at) > Date.now()
                  ? "À venir"
                  : "Active"}
            {member.expires_at
              ? ` · jusqu'au ${new Date(Date.parse(member.expires_at) - 1).toLocaleDateString("fr-FR")}`
              : " · permanente"}
            <button
              type="button"
              disabled={busy}
              onClick={() => void change(member.profile_id, false)}
            >
              Révoquer
            </button>
          </div>
        ))}
      {message && <p role="status">{message}</p>}
      {error && <p role="alert">{error}</p>}
    </section>
  );
}
