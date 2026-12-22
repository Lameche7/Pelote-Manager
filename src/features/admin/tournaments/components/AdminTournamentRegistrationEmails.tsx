import { useMemo, useRef, useState } from "react";
import {
  extractRegistrationEmails,
  type RegistrationEmailScope,
} from "@/features/admin/tournaments/domain/tournamentRegistrationEmails";
import type { AdminTournamentTeam } from "@/features/tournaments/types";

type Props = {
  teams: readonly AdminTournamentTeam[];
};

export function AdminTournamentRegistrationEmails({ teams }: Props) {
  const [scope, setScope] = useState<RegistrationEmailScope>("active");
  const [separator, setSeparator] = useState<", " | "; ">("; ");
  const [copiedText, setCopiedText] = useState("");
  const [copyError, setCopyError] = useState(false);
  const textareaRef = useRef<HTMLTextAreaElement>(null);
  const emails = useMemo(
    () => extractRegistrationEmails(teams, scope),
    [teams, scope],
  );
  const emailList = emails.join(separator);

  const resetCopy = () => {
    setCopiedText("");
    setCopyError(false);
  };

  const copyEmails = async () => {
    resetCopy();
    try {
      await navigator.clipboard.writeText(emailList);
      setCopiedText(emailList);
    } catch {
      textareaRef.current?.focus();
      textareaRef.current?.select();
      setCopyError(true);
    }
  };

  return (
    <details className="admin-card admin-tournament-teams__emails">
      <summary>Extraire les adresses e-mail</summary>
      <div className="admin-tournament-teams__email-content">
        <div className="admin-tournament-teams__email-options">
          <label>
            Inscriptions du tournoi sélectionné
            <select
              value={scope}
              onChange={(event) => {
                setScope(event.target.value as RegistrationEmailScope);
                resetCopy();
              }}
            >
              <option value="active">Inscrites + en attente</option>
              <option value="accepted">Inscrites uniquement</option>
              <option value="pending">En attente uniquement</option>
              <option value="all">
                Toutes (y compris refusées et retirées)
              </option>
            </select>
          </label>
          <label>
            Format de la liste
            <select
              value={separator}
              onChange={(event) => {
                setSeparator(event.target.value as ", " | "; ");
                resetCopy();
              }}
            >
              <option value="; ">Outlook (point-virgule)</option>
              <option value=", ">Gmail (virgule)</option>
            </select>
          </label>
        </div>
        <p>
          <strong>{emails.length} adresse(s) unique(s)</strong> — contacts des
          équipes et joueurs. Collez la liste dans le champ Cci (copie cachée)
          de votre messagerie.
        </p>
        <textarea
          ref={textareaRef}
          aria-label="Liste des adresses e-mail"
          value={emailList}
          placeholder="Aucune adresse e-mail disponible pour cette sélection."
          readOnly
          rows={4}
          spellCheck={false}
        />
        <div className="admin-tournament-teams__email-actions">
          <button
            className="admin-tournament-teams__primary"
            type="button"
            onClick={() => void copyEmails()}
            disabled={!emailList}
          >
            Copier les adresses
          </button>
          <span role="status">
            {copyError
              ? "Copie automatique indisponible : copiez la liste sélectionnée."
              : copiedText && copiedText === emailList
                ? "Adresses copiées."
                : ""}
          </span>
        </div>
      </div>
    </details>
  );
}
