import { useState } from "react";
import {
  matchContactPhones,
  matchContactSmsHref,
} from "@/features/reservations/domain/matchContactPhones";
import type { MatchContact } from "@/features/reservations/services/adminCalendarMatchContactsService";
import {
  loadAdminReschedulePendingContacts,
  type RescheduleContactGroup,
} from "../services/adminTournamentRescheduleContactsService";

export function AdminTournamentRescheduleContacts({
  requestId,
  tournamentId,
  clubId,
}: {
  requestId: string;
  tournamentId: string;
  clubId?: string;
}) {
  const [groups, setGroups] = useState<RescheduleContactGroup[] | null>(null);
  const [loading, setLoading] = useState(false);
  const [onlyWithoutPush, setOnlyWithoutPush] = useState(false);
  const [copied, setCopied] = useState("");
  const [error, setError] = useState("");

  const load = async () => {
    setLoading(true);
    setError("");
    setCopied("");
    setGroups(null);
    setOnlyWithoutPush(false);
    try {
      setGroups(
        await loadAdminReschedulePendingContacts(
          requestId,
          tournamentId,
          clubId,
        ),
      );
    } catch (cause) {
      setError(
        cause instanceof Error
          ? cause.message
          : "Impossible de récupérer les numéros.",
      );
    } finally {
      setLoading(false);
    }
  };

  const copy = async (contacts: MatchContact[], key: string) => {
    const phones = matchContactPhones(contacts);
    if (!phones.length) return;
    try {
      await navigator.clipboard.writeText(phones.join(", "));
      setCopied(key);
      setError("");
    } catch {
      setError(
        "Copie automatique indisponible : sélectionnez les numéros dans le champ ci-dessous.",
      );
    }
  };

  const displayedGroups = (groups ?? []).filter(
    ({ approval }) => !onlyWithoutPush || approval.pushActiveCount === 0,
  );
  const contacts = displayedGroups.flatMap((group) => group.contacts);
  const phones = matchContactPhones(contacts);
  const noPushCount = (groups ?? []).filter(
    ({ approval }) => approval.pushActiveCount === 0,
  ).length;

  return (
    <section
      className="admin-reschedules__contacts"
      aria-label="Relancer les équipes en attente"
    >
      <button type="button" disabled={loading} onClick={() => void load()}>
        {loading
          ? "Récupération des numéros…"
          : groups
            ? "Actualiser les numéros"
            : "Récupérer les numéros des équipes en attente"}
      </button>
      {error && <p role="alert">{error}</p>}
      {groups && groups.length === 0 && (
        <p role="status">
          Toutes les équipes ont répondu ou le report est clôturé.
        </p>
      )}
      {groups && groups.length > 0 && (
        <>
          <label className="admin-reschedules__contacts-filter">
            <input
              type="checkbox"
              checked={onlyWithoutPush}
              onChange={(event) => {
                setOnlyWithoutPush(event.target.checked);
                setCopied("");
              }}
            />
            Uniquement les équipes sans push actif ({noPushCount})
          </label>
          {displayedGroups.length === 0 && (
            <p>
              Aucune équipe sans push actif identifiée. Les statuts non vérifiés
              restent visibles sans ce filtre.
            </p>
          )}
          {displayedGroups.map(({ approval, contacts: teamContacts }) => (
            <div
              className="admin-reschedules__contact-team"
              key={approval.teamId}
            >
              <strong>{approval.teamLabel}</strong>
              <small>
                {approval.pushActiveCount === null
                  ? "Push non vérifiés"
                  : approval.pushActiveCount === 0
                    ? "Aucun push actif"
                    : `Push actif : ${approval.pushActiveCount} compte(s)`}
              </small>
              {teamContacts.length === 0 && <p>Coordonnées non disponibles.</p>}
              {teamContacts.map((contact, index) => (
                <p key={`${contact.name}-${index}`}>
                  {contact.name} :{" "}
                  {contact.phone ? (
                    <a href={`tel:${contact.phone.replace(/[^+0-9]/g, "")}`}>
                      {contact.phone}
                    </a>
                  ) : (
                    "Numéro non renseigné"
                  )}
                </p>
              ))}
              {matchContactPhones(teamContacts).length > 0 && (
                <button
                  type="button"
                  onClick={() => void copy(teamContacts, approval.teamId)}
                >
                  {copied === approval.teamId
                    ? "Numéros copiés"
                    : "Copier les numéros de cette équipe"}
                </button>
              )}
            </div>
          ))}
          {phones.length > 0 && (
            <>
              <div className="admin-reschedules__contact-actions">
                <button
                  type="button"
                  onClick={() => void copy(contacts, "all")}
                >
                  {copied === "all"
                    ? "Numéros copiés"
                    : `Copier les ${phones.length} numéro(s)`}
                </button>
                <a href={matchContactSmsHref(contacts)}>
                  Préparer un SMS collectif
                </a>
              </div>
              <textarea
                aria-label="Numéros à copier dans SMS ou WhatsApp"
                readOnly
                value={phones.join(", ")}
                rows={2}
                onFocus={(event) => event.target.select()}
              />
              <small>
                Collez les numéros dans votre messagerie ou WhatsApp. Vérifiez
                les destinataires avant l’envoi : certains téléphones ne
                reprennent que le premier numéro du SMS collectif.
              </small>
            </>
          )}
          {copied && (
            <small role="status">Numéros copiés dans le presse-papiers.</small>
          )}
        </>
      )}
    </section>
  );
}
