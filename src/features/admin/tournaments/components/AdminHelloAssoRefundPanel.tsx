import { useEffect, useState } from "react";
import { AdminHelloAssoRefundPreparationForm } from "@/features/admin/tournaments/components/AdminHelloAssoRefundPreparationForm";
import {
  helloassoTournamentRefundService as service,
  type HelloAssoRefundSource,
} from "@/features/admin/tournaments/services/helloassoTournamentRefundService";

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
  const [selected, setSelected] = useState<HelloAssoRefundSource | null>(null);

  useEffect(() => {
    let active = true;
    if (!service.available) return;
    void service
      .list({ clubId, tournamentId, teamId })
      .then((result) => {
        if (active) setSources(result);
      })
      .catch(() => {
        if (active) setError(true);
      });
    return () => {
      active = false;
    };
  }, [clubId, tournamentId, teamId]);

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
        onClose={onClose}
      />
    );
  }
  return (
    <div>
      <strong>Remboursement HelloAsso — test uniquement</strong>
      {error && <p role="alert">Paiements remboursables indisponibles.</p>}
      {!error && sources === null && <p role="status">Vérification…</p>}
      {sources?.length === 0 && <p>Aucun paiement de test remboursable.</p>}
      {sources?.map((source) => (
        <button
          key={source.attemptId}
          type="button"
          disabled={disabled}
          onClick={() => setSelected(source)}
        >
          Préparer le remboursement de{" "}
          {new Intl.NumberFormat("fr-FR", {
            style: "currency",
            currency: "EUR",
          }).format(source.amountCents / 100)}
        </button>
      ))}
      <button type="button" onClick={onClose}>
        Fermer
      </button>
    </div>
  );
}
