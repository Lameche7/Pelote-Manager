import { useRef, useState, type FormEvent } from "react";
import {
  helloassoTournamentRefundService as service,
  type HelloAssoRefundScope,
} from "@/features/admin/tournaments/services/helloassoTournamentRefundService";

export function AdminHelloAssoRefundPreparationForm({
  scope,
  disabled,
  onClose,
}: {
  scope: HelloAssoRefundScope;
  disabled: boolean;
  onClose: () => void;
}) {
  const [confirmed, setConfirmed] = useState(false);
  const [busy, setBusy] = useState(false);
  const [status, setStatus] = useState<
    "idle" | "prepared" | "pending" | "reconcile" | "uncertain"
  >("idle");
  const [refundId, setRefundId] = useState<string | null>(null);
  const [submissionConfirmed, setSubmissionConfirmed] = useState(false);
  const inFlight = useRef(false);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (
      !service.available ||
      disabled ||
      !confirmed ||
      status !== "idle" ||
      inFlight.current
    ) {
      return;
    }
    inFlight.current = true;
    setBusy(true);
    try {
      const result = await service.prepare(scope);
      setRefundId(result.refundId);
      setStatus(result.status);
    } catch {
      setStatus("uncertain");
    } finally {
      inFlight.current = false;
      setBusy(false);
    }
  }

  async function transmit() {
    if (
      !service.available ||
      !service.submissionAvailable ||
      disabled ||
      !submissionConfirmed ||
      status !== "prepared" ||
      !refundId ||
      inFlight.current
    ) {
      return;
    }
    inFlight.current = true;
    setBusy(true);
    try {
      setStatus(await service.submit(scope.clubId, refundId));
    } catch {
      setStatus("uncertain");
    } finally {
      inFlight.current = false;
      setBusy(false);
    }
  }

  return (
    <form onSubmit={submit}>
      <strong>Préparer un remboursement HelloAsso — test</strong>
      <p>
        Le montant intégral du paiement d’origine est déterminé par le serveur.
        Cette demande ne déclenche aucun transfert et ne retire pas l’équipe du
        tournoi.
      </p>
      {!service.available && (
        <p role="status">Service partenaire indisponible.</p>
      )}
      <label>
        <input
          type="checkbox"
          checked={confirmed}
          disabled={busy || disabled || !service.available || status !== "idle"}
          onChange={(event) => setConfirmed(event.target.checked)}
        />
        Je confirme la préparation du remboursement intégral en test.
      </label>
      <button
        type="submit"
        disabled={
          busy ||
          disabled ||
          !service.available ||
          !confirmed ||
          status !== "idle"
        }
      >
        {busy ? "Préparation…" : "Préparer la demande"}
      </button>
      {status === "prepared" && (
        <>
          <p role="status">Demande préparée. Aucun remboursement effectué.</p>
          {service.submissionAvailable ? (
            <>
              <label>
                <input
                  type="checkbox"
                  checked={submissionConfirmed}
                  disabled={busy || disabled}
                  onChange={(event) =>
                    setSubmissionConfirmed(event.target.checked)
                  }
                />
                Je confirme la transmission du remboursement intégral en test.
              </label>
              <button
                type="button"
                disabled={busy || disabled || !submissionConfirmed}
                onClick={() => void transmit()}
              >
                {busy ? "Transmission…" : "Transmettre à HelloAsso"}
              </button>
            </>
          ) : (
            <p>
              Transmission désactivée en attente de validation du partenaire.
            </p>
          )}
        </>
      )}
      {status === "pending" && (
        <p role="status">
          Demande transmise. Remboursement en attente de confirmation.
        </p>
      )}
      {status === "reconcile" && (
        <p role="status">Demande existante : vérification nécessaire.</p>
      )}
      {status === "uncertain" && (
        <p role="alert">
          Demande non confirmée. Ne créez pas de nouvelle demande avant
          vérification.
        </p>
      )}
      <button type="button" disabled={busy} onClick={onClose}>
        Fermer
      </button>
    </form>
  );
}
