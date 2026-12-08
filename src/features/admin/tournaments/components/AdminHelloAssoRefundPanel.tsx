import { useEffect, useState } from "react";
import { AdminHelloAssoRefundPreparationForm } from "@/features/admin/tournaments/components/AdminHelloAssoRefundPreparationForm";
import {
  helloassoTournamentRefundService as service,
  type HelloAssoRefundSource,
  type HelloAssoRefundHistory,
} from "@/features/admin/tournaments/services/helloassoTournamentRefundService";

const historyLabels: Record<HelloAssoRefundHistory["status"], string> = {
  requested: "Demande préparée",
  submitting: "Transmission en cours",
  pending: "En attente de confirmation",
  uncertain: "Vérification nécessaire",
  succeeded: "Remboursement confirmé",
  failed: "Remboursement échoué",
};

const euros = (cents: number) =>
  new Intl.NumberFormat("fr-FR", {
    style: "currency",
    currency: "EUR",
  }).format(cents / 100);

export function AdminHelloAssoRefundPanel({
  clubId,
  tournamentId,
  teamId,
  disabled,
  onClose,
}: {
  clubId: string;
  tournamentId: string;
  teamId: string;
  disabled: boolean;
  onClose: () => void;
}) {
  const [sources, setSources] = useState<HelloAssoRefundSource[] | null>(null);
  const [error, setError] = useState(false);
  const [history, setHistory] = useState<HelloAssoRefundHistory[] | null>(null);
  const [refresh, setRefresh] = useState(0);
  const [selected, setSelected] = useState<HelloAssoRefundSource | null>(null);

  useEffect(() => {
    let active = true;
    if (!service.available) return;
    const scope = { clubId, tournamentId, teamId };
    void Promise.all([service.list(scope), service.history(scope)])
      .then(([result, records]) => {
        if (active) {
          setSources(result);
          setHistory(records);
        }
      })
      .catch(() => {
        if (active) setError(true);
      });
    return () => {
      active = false;
    };
  }, [clubId, tournamentId, teamId, refresh]);

  function reload() {
    setSources(null);
    setHistory(null);
    setError(false);
    setRefresh((value) => value + 1);
  }

  if (!service.available) return null;
  if (selected) {
    return (
      <AdminHelloAssoRefundPreparationForm
        scope={{
          clubId,
          tournamentId,
          teamId,
          attemptId: selected.attemptId,
        }}
        disabled={disabled}
        onClose={() => {
          setSelected(null);
          reload();
        }}
      />
    );
  }
  return (
    <div>
      <strong>Remboursement HelloAsso — test uniquement</strong>
      {error && <p role="alert">Historique ou paiements indisponibles.</p>}
      {!error && sources === null && <p role="status">Vérification…</p>}
      {sources?.length === 0 && <p>Aucun paiement de test remboursable.</p>}
      {history && history.length > 0 && (
        <div>
          <strong>Historique des demandes</strong>
          {history.map((entry) => (
            <p key={entry.refundId}>
              {euros(entry.amountCents)} — {historyLabels[entry.status]}
            </p>
          ))}
        </div>
      )}
      <button
        type="button"
        disabled={!error && (history === null || sources === null)}
        onClick={reload}
      >
        Actualiser le statut enregistré
      </button>
      {!error &&
        history !== null &&
        sources
          ?.filter(
            (source) =>
              !history.some((entry) => entry.attemptId === source.attemptId),
          )
          .map((source) => (
            <button
              key={source.attemptId}
              type="button"
              disabled={disabled}
              onClick={() => setSelected(source)}
            >
              Préparer le remboursement de {euros(source.amountCents)}
            </button>
          ))}
      <button type="button" onClick={onClose}>
        Fermer
      </button>
    </div>
  );
}
