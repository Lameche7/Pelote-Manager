import { useEffect, useState, type FormEvent } from "react";
import {
  clubPaymentPolicyService,
  type ClubPaymentPolicy,
} from "@/features/admin/services/clubPaymentPolicyService";
import { TournamentStripePolicyPanel } from "@/features/admin/components/TournamentStripePolicyPanel";
import "./AdminPaymentsPage.css";

function paymentSettingsError(cause: unknown, fallback: string): string {
  if (typeof cause !== "object" || cause === null) return fallback;
  if ("code" in cause && cause.code === "42501")
    return "Vous ne disposez pas des droits nécessaires pour ce club.";
  if ("message" in cause && typeof cause.message === "string") {
    if (cause.message.includes("paiement immédiat des tournois"))
      return "Activez d’abord les paiements Stripe réels du club (ou HelloAsso) avant d’imposer le paiement en ligne des tournois.";
    if (cause.message.includes("paiement immédiat des licences"))
      return "Activez HelloAsso pour imposer le paiement en ligne des licences.";
    if (cause.message === "Paramètres de paiement invalides")
      return "Vérifiez les modes de paiement et le délai de réservation.";
    if (cause instanceof Error) return cause.message;
  }
  return fallback;
}

export function AdminPaymentSettingsPage({
  scopedClubId,
}: {
  scopedClubId?: string;
} = {}) {
  const [policy, setPolicy] = useState<ClubPaymentPolicy | null>(null);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");

  useEffect(() => {
    let active = true;
    setPolicy(null);
    setError("");
    setMessage("");
    void clubPaymentPolicyService
      .get(scopedClubId)
      .then((value) => {
        if (active) setPolicy(value);
      })
      .catch((e: unknown) => {
        if (active) setError(paymentSettingsError(e, "Chargement impossible."));
      });
    return () => {
      active = false;
    };
  }, [scopedClubId]);

  function patch(value: Partial<ClubPaymentPolicy>) {
    setPolicy((current) => (current ? { ...current, ...value } : current));
    setMessage("");
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!policy) return;
    setSaving(true);
    setError("");
    setMessage("");
    try {
      await clubPaymentPolicyService.save(policy, scopedClubId);
      setMessage(
        "Préférences enregistrées. Les flux de paiement existants restent inchangés tant que leur raccordement n'est pas activé.",
      );
    } catch (e) {
      setError(
        paymentSettingsError(
          e,
          "Enregistrement impossible. Réessayez après avoir actualisé les paramètres.",
        ),
      );
    } finally {
      setSaving(false);
    }
  }

  if (!policy)
    return (
      <section className="admin-payments">
        <h1>Paramètres de paiement</h1>
        <p role="status">{error || "Chargement…"}</p>
      </section>
    );

  return (
    <section className="admin-payments">
      <header>
        <p className="admin-payments__eyebrow">Administration · Paramètres</p>
        <h1>Paiements du club</h1>
        <p>
          Configurez les moyens de paiement et les conditions de validation des
          licences et des inscriptions aux tournois.
        </p>
      </header>
      {error && (
        <p
          role="alert"
          className="admin-payments__alert admin-payments__alert--error"
        >
          {error}
        </p>
      )}
      {message && (
        <p role="status" className="admin-payments__alert">
          {message}
        </p>
      )}
      {scopedClubId && (
        <TournamentStripePolicyPanel key={scopedClubId} clubId={scopedClubId} />
      )}
      <form
        onSubmit={(event) => void submit(event)}
        className="admin-payments__settings"
      >
        <fieldset disabled={saving}>
          <legend>Autres moyens de paiement</legend>
          <p>Activez uniquement les moyens proposés par votre club.</p>
          <label>
            <input
              type="checkbox"
              checked={policy.helloassoEnabled}
              onChange={(e) => patch({ helloassoEnabled: e.target.checked })}
            />{" "}
            HelloAsso (connexion propre au club nécessaire)
          </label>
          <label>
            <input
              type="checkbox"
              checked={policy.cashEnabled}
              onChange={(e) => patch({ cashEnabled: e.target.checked })}
            />{" "}
            Espèces
          </label>
          <label>
            <input
              type="checkbox"
              checked={policy.chequeEnabled}
              onChange={(e) => patch({ chequeEnabled: e.target.checked })}
            />{" "}
            Chèque
          </label>
          <label>
            <input
              type="checkbox"
              checked={policy.bankTransferEnabled}
              onChange={(e) => patch({ bankTransferEnabled: e.target.checked })}
            />{" "}
            Virement
          </label>
        </fieldset>
        <fieldset disabled={saving}>
          <legend>Licences</legend>
          <label>
            Validation de la demande
            <select
              value={policy.licenceConfirmation}
              onChange={(e) =>
                patch({
                  licenceConfirmation: e.target
                    .value as ClubPaymentPolicy["licenceConfirmation"],
                })
              }
            >
              <option value="deferred">Paiement différé autorisé</option>
              <option value="payment_required">
                Paiement en ligne obligatoire
              </option>
            </select>
          </label>
        </fieldset>
        <fieldset disabled={saving}>
          <legend>Inscriptions aux tournois</legend>
          <p>
            Pour imposer le paiement en ligne, activez au préalable Stripe
            réel pour ce club ou HelloAsso.
          </p>
          <label>
            Confirmation de l'inscription
            <select
              value={policy.tournamentConfirmation}
              onChange={(e) =>
                patch({
                  tournamentConfirmation: e.target
                    .value as ClubPaymentPolicy["tournamentConfirmation"],
                })
              }
            >
              <option value="deferred">
                Inscription possible avant règlement
              </option>
              <option value="payment_required">
                Paiement en ligne obligatoire
              </option>
            </select>
          </label>
          <label>
            <input
              type="checkbox"
              checked={policy.tournamentHoldPlace}
              onChange={(e) => patch({ tournamentHoldPlace: e.target.checked })}
            />{" "}
            Réserver provisoirement la place en attente de paiement
          </label>
          {policy.tournamentHoldPlace && (
            <label>
              Délai maximal de réservation (heures)
              <input
                type="number"
                min={1}
                max={720}
                required
                value={policy.tournamentHoldHours}
                onChange={(e) =>
                  patch({ tournamentHoldHours: Number(e.target.value) })
                }
              />
            </label>
          )}
        </fieldset>
        <p>
          HelloAsso nécessite un raccordement propre au club. Les réglages Stripe
          des tournois sont enregistrés séparément.
        </p>
        <button
          className="button button--primary"
          type="submit"
          disabled={saving}
        >
          {saving ? "Enregistrement…" : "Enregistrer les préférences"}
        </button>
      </form>
    </section>
  );
}
