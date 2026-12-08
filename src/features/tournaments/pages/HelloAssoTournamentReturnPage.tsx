import { useEffect, useState } from "react";
import { Link, useSearchParams } from "react-router-dom";
import {
  helloassoPlayerPaymentService as service,
  type PlayerPaymentReturn,
} from "@/features/tournaments/services/helloassoPlayerPaymentService";
import { ROUTES } from "@/shared/config";

function ReturnStatus({ attemptId }: { attemptId: string }) {
  const [payment, setPayment] = useState<PlayerPaymentReturn | null>(null);
  const [error, setError] = useState(false);
  const [loading, setLoading] = useState(true);
  const [refresh, setRefresh] = useState(0);

  useEffect(() => {
    let active = true;
    let timer: number | undefined;
    let polls = 0;
    setLoading(true);
    setError(false);
    setPayment(null);
    async function check() {
      try {
        const result = await service.getReturn(attemptId);
        if (!active) return;
        setPayment(result);
        setError(false);
        setLoading(false);
        if (result.status === "pending_verification" && polls < 10) {
          polls += 1;
          timer = window.setTimeout(() => void check(), 3000);
        }
      } catch {
        if (!active) return;
        setError(true);
        setPayment(null);
        setLoading(false);
      }
    }
    void check();
    return () => {
      active = false;
      window.clearTimeout(timer);
    };
  }, [attemptId, refresh]);

  return (
    <section className="public-tournament-panel" aria-live="polite">
      <h1>Retour du paiement HelloAsso — test</h1>
      <p>Aucun règlement réel ni validation de votre inscription.</p>
      {loading && <p>Vérification du paiement…</p>}
      {error && (
        <p>Vérification indisponible. Connectez-vous puis réessayez.</p>
      )}
      {payment?.status === "confirmed" && <h2>Paiement de test confirmé</h2>}
      {payment?.status === "refunded" && <h2>Paiement de test remboursé</h2>}
      {payment?.status === "not_completed" && (
        <h2>Paiement de test non abouti</h2>
      )}
      {payment?.status === "pending_verification" && (
        <p>Confirmation en attente. Ne relancez pas le paiement.</p>
      )}
      <button
        type="button"
        disabled={loading}
        onClick={() => setRefresh((value) => value + 1)}
      >
        Actualiser le statut
      </button>
      {payment && (
        <Link to={`${ROUTES.tournaments}/${payment.tournamentId}`}>
          Retour à mon inscription
        </Link>
      )}
      {!payment && <Link to={ROUTES.tournaments}>Retour aux tournois</Link>}
    </section>
  );
}

export function HelloAssoTournamentReturnPage() {
  const [params] = useSearchParams();
  const attempt = params.get("attempt");
  if (!service.available || !attempt || params.getAll("attempt").length !== 1) {
    return (
      <section className="public-tournament-panel">
        <h1>Retour HelloAsso indisponible</h1>
        <Link to={ROUTES.tournaments}>Retour aux tournois</Link>
      </section>
    );
  }
  return <ReturnStatus key={attempt} attemptId={attempt} />;
}
