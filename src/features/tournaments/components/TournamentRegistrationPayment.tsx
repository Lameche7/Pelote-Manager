import { useEffect, useRef, useState } from "react";
import { TournamentStripePayment } from "@/features/tournaments/components/TournamentStripePayment";
import {
  helloassoPlayerPaymentService as service,
  type PlayerPaymentRoute,
} from "@/features/tournaments/services/helloassoPlayerPaymentService";

function HelloAssoSandboxPayment({ teamId }: { teamId: string }) {
  const [route, setRoute] = useState<PlayerPaymentRoute | null>(null);
  const [refresh, setRefresh] = useState(0);
  const [busy, setBusy] = useState(false);
  const [uncertain, setUncertain] = useState(false);
  const inFlight = useRef(false);
  const mounted = useRef(false);

  useEffect(() => {
    mounted.current = true;
    return () => {
      mounted.current = false;
    };
  }, []);

  useEffect(() => {
    let active = true;
    setRoute(null);
    void service
      .resolve(teamId)
      .then((result) => {
        if (active) setRoute(result);
      })
      .catch(() => {
        if (active) setRoute({ route: "blocked" });
      });
    return () => {
      active = false;
    };
  }, [teamId, refresh]);

  async function checkout() {
    if (
      !service.available ||
      route?.route !== "helloasso" ||
      route.action !== "start" ||
      uncertain ||
      inFlight.current
    ) {
      return;
    }
    inFlight.current = true;
    setBusy(true);
    try {
      // Recheck the route immediately before requesting a new checkout.
      const current = await service.resolve(teamId);
      if (!mounted.current) return;
      if (current.route !== "helloasso" || current.action !== "start") {
        setRoute(current);
        return;
      }
      const result = await service.checkout(teamId);
      if (!mounted.current) return;
      if (result.status === "redirect") {
        window.location.assign(result.redirectUrl);
        return;
      }
      setRoute({ route: "helloasso", action: "review" });
      setUncertain(true);
    } catch {
      if (mounted.current) setUncertain(true);
    } finally {
      inFlight.current = false;
      if (mounted.current) setBusy(false);
    }
  }

  return (
    <section className="public-tournament-panel" aria-label="Règlement test">
      <h3>Règlement de votre inscription — test HelloAsso</h3>
      <p>Environnement de test uniquement. Aucun règlement réel.</p>
      {route === null && <p role="status">Vérification du paiement…</p>}
      {route?.route === "blocked" && (
        <p role="status">Paiement HelloAsso indisponible.</p>
      )}
      {(uncertain ||
        (route?.route === "helloasso" && route.action === "review")) && (
        <p role="status">
          Une tentative nécessite une vérification. Ne relancez pas le paiement
          avant confirmation.
        </p>
      )}
      {route?.route === "helloasso" &&
        route.action === "start" &&
        !uncertain && (
          <button
            type="button"
            className="button button--primary"
            disabled={busy}
            onClick={() => void checkout()}
          >
            {busy ? "Ouverture du paiement…" : "Régler via HelloAsso (test)"}
          </button>
        )}
      <button
        type="button"
        className="button button--ghost"
        disabled={busy}
        onClick={() => setRefresh((value) => value + 1)}
      >
        Vérifier la disponibilité
      </button>
    </section>
  );
}

export function TournamentRegistrationPayment({
  teamId,
  onPaymentConfirmed,
}: {
  teamId: string;
  onPaymentConfirmed?: () => Promise<void>;
}) {
  // Do not enable this switch globally: a club-scoped rollout is required.
  // Existing real payment behavior is unchanged while the partner is disabled.
  if (!service.available) {
    return (
      <TournamentStripePayment
        key={teamId}
        teamId={teamId}
        onPaymentConfirmed={onPaymentConfirmed}
      />
    );
  }
  return <HelloAssoSandboxPayment key={teamId} teamId={teamId} />;
}
