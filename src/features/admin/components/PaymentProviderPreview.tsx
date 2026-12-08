import { useState } from "react";

type Activity = "tournament" | "licence" | "reservation";
type Provider = "" | "stripe" | "helloasso";

export function PaymentProviderPreview({
  licencesEnabled,
  reservationsEnabled,
}: {
  licencesEnabled: boolean;
  reservationsEnabled: boolean;
}) {
  const [choices, setChoices] = useState<Record<Activity, Provider>>({
    tournament: "",
    licence: "",
    reservation: "",
  });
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
    <fieldset className="admin-payments__stripe-settings">
      <legend>Prestataire par activité — aperçu</legend>
      <p>
        Simulation de configuration uniquement. Aucun choix n’est enregistré et
        les paiements actuels ne sont pas modifiés. Le choix du prestataire sera
        indépendant pour chaque activité.
      </p>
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
        Activation indisponible : les préférences affichées ne sont pas
        enregistrées. Les réglages Stripe et HelloAsso existants restent
        applicables.
      </p>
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
