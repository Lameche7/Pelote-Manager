import { useEffect, useRef, useState } from "react";
import { Link } from "react-router-dom";
import { TournamentStripePayment } from "@/features/tournaments/components/TournamentStripePayment";
import {
  helloassoPlayerPaymentService as service,
  type PlayerPaymentRoute,
  type PlayerPaymentDispatch,
  type PlayerRecovery,
} from "@/features/tournaments/services/helloassoPlayerPaymentService";

function HelloAssoSandboxPayment({ teamId }: { teamId: string }) {
  const [route, setRoute] = useState<PlayerPaymentRoute | null>(null);
  const [refresh, setRefresh] = useState(0);
  const [busy, setBusy] = useState(false);
  const [uncertain, setUncertain] = useState(false);
  const [recovery, setRecovery] = useState<PlayerRecovery | null>(null);
  const [reviewError, setReviewError] = useState(false);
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

  async function reviewPayment() {
    if (
      !service.available ||
      inFlight.current ||
      (!uncertain &&
        !(route?.route === "helloasso" && route.action === "review"))
    ) {
      return;
    }
    inFlight.current = true;
    setBusy(true);
    setReviewError(false);
    setRecovery(null);
    try {
      const result = await service.review(teamId);
      if (mounted.current) setRecovery(result);
    } catch {
      if (mounted.current) setReviewError(true);
    } finally {
      inFlight.current = false;
      if (mounted.current) setBusy(false);
    }
  }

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
      {(uncertain ||
        (route?.route === "helloasso" && route.action === "review")) && (
        <button
          type="button"
          className="button button--ghost"
          disabled={busy}
          onClick={() => void reviewPayment()}
        >
          Vérifier mon paiement
        </button>
      )}
      {reviewError && (
        <p role="alert">
          Vérification indisponible. Ne relancez pas le paiement.
        </p>
      )}
      {recovery && (
        <div role="status">
          {recovery.status === "payment_review" && (
            <p>Un paiement nécessite une confirmation du serveur.</p>
          )}
          {recovery.status === "abandonment_review" && (
            <p>Abandon possible. Une confirmation définitive est nécessaire.</p>
          )}
          {recovery.status === "pending_verification" && (
            <p>Le paiement reste à vérifier.</p>
          )}
          <Link
            to={`/helloasso/tournament-return?attempt=${recovery.attemptId}`}
          >
            Consulter le statut du paiement
          </Link>
        </div>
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

function MixedTournamentPayment({
  teamId,
  onPaymentConfirmed,
}: {
  teamId: string;
  onPaymentConfirmed?: () => Promise<void>;
}) {
  const [route, setRoute] = useState<PlayerPaymentDispatch | null>(null);
  const [revision, setRevision] = useState(0);

  useEffect(() => {
    let active = true;
    void service
      .dispatch(teamId)
      .then((result) => {
        if (active) setRoute(result);
      })
      .catch(() => {
        if (active) setRoute({ route: "blocked" });
      });
    return () => {
      active = false;
    };
  }, [teamId, revision]);

  if (route?.route === "stripe") {
    return (
      <TournamentStripePayment
        teamId={teamId}
        onPaymentConfirmed={onPaymentConfirmed}
      />
    );
  }
  if (route?.route === "helloasso") {
    return <HelloAssoSandboxPayment teamId={teamId} />;
  }
  return (
    <section className="public-tournament-panel" aria-label="Règlement">
      <p role="status">
        {route === null
          ? "Vérification du moyen de paiement…"
          : "Paiement indisponible. Aucun nouveau paiement ne sera lancé."}
      </p>
      {route?.route === "blocked" && (
        <button
          type="button"
          className="button button--ghost"
          onClick={() => {
            setRoute(null);
            setRevision((value) => value + 1);
          }}
        >
          Vérifier la disponibilité
        </button>
      )}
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
  return (
    <MixedTournamentPayment
      key={teamId}
      teamId={teamId}
      onPaymentConfirmed={onPaymentConfirmed}
    />
  );
}
