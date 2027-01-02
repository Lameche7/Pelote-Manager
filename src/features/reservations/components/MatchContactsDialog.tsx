import { useEffect, useId, useRef, useState } from "react";
import type { CalendarSlot } from "../domain/calendar";
import {
  matchContactPhones,
  matchContactSmsHref,
} from "../domain/matchContactPhones";
import {
  loadAdminCalendarMatchContacts,
  type MatchContact,
} from "../services/adminCalendarMatchContactsService";
import "./MatchContactsDialog.css";

/** One contact dialog for both reservation and tournament-planning calendars. */
export function MatchContactsDialog({
  slot,
  clubId,
  onClose,
}: {
  slot: CalendarSlot;
  clubId?: string;
  onClose: () => void;
}) {
  const dialogRef = useRef<HTMLDialogElement>(null);
  const titleId = useId();
  const [matchContacts, setMatchContacts] = useState<MatchContact[] | null>(
    null,
  );
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState("");
  const [copyError, setCopyError] = useState("");
  const [copied, setCopied] = useState(false);
  const [attempt, setAttempt] = useState(0);

  // The dialog opens immediately, before the network response. Native modality
  // keeps it visible above the occupied-slot panel and restores opener focus.
  useEffect(() => {
    const dialog = dialogRef.current;
    if (!dialog) return;
    if (!dialog.open) dialog.showModal();
    return () => {
      if (dialog.open) dialog.close();
    };
  }, []);

  useEffect(() => {
    let active = true;
    setLoading(true);
    setMatchContacts(null);
    setLoadError("");
    setCopied(false);
    setCopyError("");
    void loadAdminCalendarMatchContacts(slot, clubId)
      .then((contacts) => {
        if (active) setMatchContacts(contacts);
      })
      .catch((cause: unknown) => {
        if (active)
          setLoadError(
            cause instanceof Error
              ? cause.message
              : "Coordonnées indisponibles.",
          );
      })
      .finally(() => {
        if (active) setLoading(false);
      });
    return () => {
      active = false;
    };
  }, [slot, clubId, attempt]);

  const dismiss = () => {
    dialogRef.current?.close();
    onClose();
  };

  const phones = matchContactPhones(matchContacts ?? []);
  const copyMatchPhones = async () => {
    if (!phones.length) return;
    try {
      await navigator.clipboard.writeText(phones.join(", "));
      setCopied(true);
      setCopyError("");
    } catch {
      setCopied(false);
      setCopyError(
        "Copie automatique indisponible : sélectionnez les numéros dans le champ ci-dessous.",
      );
    }
  };

  return (
    <dialog
      className="match-contacts-dialog"
      ref={dialogRef}
      aria-labelledby={titleId}
      onCancel={(event) => {
        event.preventDefault();
        dismiss();
      }}
    >
      <div className="match-contacts-dialog__header">
        <h2 id={titleId}>Contacter les joueurs</h2>
        <button
          type="button"
          className="match-contacts-dialog__close"
          aria-label="Fermer les contacts"
          onClick={dismiss}
        >
          ×
        </button>
      </div>
      {slot.bookedByName && (
        <p className="match-contacts-dialog__match">{slot.bookedByName}</p>
      )}
      <div className="match-contacts-dialog__body" aria-busy={loading}>
        {loading && (
          <p role="status" className="match-contacts-dialog__loading">
            Chargement des coordonnées…
          </p>
        )}
        {loadError && (
          <>
            <p role="alert">{loadError}</p>
            <button
              type="button"
              className="match-contacts-dialog__action"
              onClick={() => setAttempt((value) => value + 1)}
            >
              Réessayer
            </button>
          </>
        )}
        {matchContacts && (
          <>
            {matchContacts.length === 0 ? (
              <p role="status">Aucun joueur identifié.</p>
            ) : (
              <ul className="match-contacts-dialog__players">
                {matchContacts.map((contact, index) => (
                  <li key={`${contact.team}-${contact.name}-${index}`}>
                    <strong>{contact.name}</strong>
                    {contact.phone ? (
                      <a href={`tel:${contact.phone.replace(/[^+0-9]/g, "")}`}>
                        {contact.phone}
                      </a>
                    ) : (
                      <span>Numéro non renseigné</span>
                    )}
                  </li>
                ))}
              </ul>
            )}
            {phones.length > 0 && (
              <>
                <div className="match-contacts-dialog__actions">
                  <button
                    type="button"
                    className="match-contacts-dialog__action"
                    onClick={() => void copyMatchPhones()}
                  >
                    {copied ? "Numéros copiés" : "Copier tous les numéros"}
                  </button>
                  <a
                    className="match-contacts-dialog__action match-contacts-dialog__action--secondary"
                    href={matchContactSmsHref(matchContacts)}
                  >
                    Préparer un SMS collectif
                  </a>
                </div>
                {copied && (
                  <p role="status">Numéros copiés dans le presse-papiers.</p>
                )}
                {copyError && <p role="alert">{copyError}</p>}
                <textarea
                  readOnly
                  aria-label="Numéros à copier"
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
          </>
        )}
      </div>
    </dialog>
  );
}
