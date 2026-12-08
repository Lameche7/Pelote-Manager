import { useEffect, useRef, useState } from "react";
import { helloassoActivityPreferencesService as service } from "@/features/admin/services/helloassoActivityPreferencesService";

type Activity = "tournament" | "licence" | "reservation";
type Provider = "" | "stripe" | "helloasso";

export function PaymentProviderPreview({
  clubId,
  licencesEnabled,
  reservationsEnabled,
}: {
  clubId: string;
  licencesEnabled: boolean;
  reservationsEnabled: boolean;
}) {
  const [choices, setChoices] = useState<Record<Activity, Provider>>({
    tournament: "",
    licence: "",
    reservation: "",
  });
  const [snapshot, setSnapshot] = useState<Awaited<
    ReturnType<typeof service.read>
  > | null>(null);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");
  const [saving, setSaving] = useState(false);
  const busy = useRef(false);
  const scope = useRef<object | null>(null);
  useEffect(() => {
    let active = true;
    const currentScope = {};
    scope.current = currentScope;
    busy.current = false;
    setSaving(false);
    setMessage("");
    setSnapshot(null);
    setError("");
    if (service.available) {
      void service
        .read(clubId)
        .then((value) => {
          if (active) setSnapshot(value);
        })
        .catch(() => {
          if (active) setError("Préférences enregistrées indisponibles.");
        });
    }
    return () => {
      active = false;
      if (scope.current === currentScope) scope.current = null;
    };
  }, [clubId]);
  const canSave =
    service.available &&
    snapshot?.environment === "sandbox" &&
    choices.tournament === "helloasso" &&
    choices.licence === "" &&
    choices.reservation === "" &&
    !saving;

  async function saveSandbox() {
    if (!canSave || busy.current || !scope.current) return;
    if (
      !window.confirm(
        "Enregistrer HelloAsso pour les tournois en environnement de test uniquement ?",
      )
    )
      return;
    const currentScope = scope.current;
    busy.current = true;
    setSaving(true);
    setError("");
    setMessage("");
    try {
      await service.setSandboxTournamentHelloAsso(clubId);
      const confirmed = await service.read(clubId);
      if (scope.current !== currentScope) return;
      if (
        confirmed.environment !== "sandbox" ||
        confirmed.preferences.tournament !== "helloasso"
      ) {
        throw new Error("Unconfirmed preference");
      }
      setSnapshot(confirmed);
      setMessage("Préférence de test enregistrée et vérifiée.");
    } catch {
      if (scope.current === currentScope) {
        setSnapshot(null);
        setError("Enregistrement non confirmé. Actualisez les paramètres.");
      }
    } finally {
      if (scope.current === currentScope) {
        busy.current = false;
        setSaving(false);
      }
    }
  }

  const activities: { key: Activity; label: string }[] = [
    { key: "tournament", label: "Tournois" },
    ...(licencesEnabled
      ? [{ key: "licence" as const, label: "Licences" }]
      : []),
    ...(reservationsEnabled
      ? [{ key: "reservation" as const, label: "Réservations" }]
      : []),
  ];

  return (
    <fieldset className="admin-payments__stripe-settings" disabled={saving}>
      <legend>Prestataire par activité — aperçu</legend>
      <p>
        Les choix simulés ne sont pas enregistrés automatiquement. Seule la
        configuration HelloAsso des tournois en test pourra être enregistrée.
        Les paiements réels restent inchangés.
      </p>
      {error && <p role="alert">{error}</p>}
      {message && <p role="status">{message}</p>}
      {snapshot && (
        <div>
          <p>
            Préférences enregistrées —{" "}
            {snapshot.environment === "sandbox" ? "test" : "production"}
          </p>
          {activities.map(({ key, label }) => (
            <p key={key}>
              {label} : {snapshot.preferences[key] ?? "Non configuré"}
            </p>
          ))}
        </div>
      )}
      {activities.map(({ key, label }) => (
        <label key={key}>
          {label}
          <select
            value={choices[key]}
            onChange={(event) => {
              const value = event.target.value;
              if (value === "" || value === "stripe" || value === "helloasso")
                setChoices((current) => ({ ...current, [key]: value }));
            }}
          >
            <option value="">Conserver le fonctionnement actuel</option>
            <option value="stripe">Stripe</option>
            <option value="helloasso">HelloAsso</option>
          </select>
          {choices[key] === "helloasso" && (
            <small>
              Connexion partenaire et validation requises. Aucun paiement
              HelloAsso supplémentaire ne sera activé depuis cet aperçu.
            </small>
          )}
          {choices[key] === "stripe" && key !== "tournament" && (
            <small>Raccordement Stripe à cette activité à développer.</small>
          )}
        </label>
      ))}
      <p role="status">
        {service.available && snapshot?.environment === "sandbox"
          ? "Seul HelloAsso pour les tournois peut être enregistré en test."
          : "Activation indisponible. Les réglages existants restent applicables."}
      </p>
      <button
        type="button"
        className="button button--primary"
        disabled={!canSave}
        onClick={() => void saveSandbox()}
      >
        {saving ? "Enregistrement…" : "Enregistrer HelloAsso en test"}
      </button>
      <button
        type="button"
        className="button button--secondary"
        onClick={() =>
          setChoices({ tournament: "", licence: "", reservation: "" })
        }
      >
        Réinitialiser la simulation
      </button>
    </fieldset>
  );
}
