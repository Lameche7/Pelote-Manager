export type HelloAssoConnectionView =
  | { kind: "unavailable" }
  | { kind: "disconnected" }
  | { kind: "connecting" }
  | { kind: "connected"; compliance: "eligible" | "not_eligible" | "unknown" }
  | { kind: "reconnect" }
  | { kind: "error" };

const messages = {
  unavailable: "La connexion autonome de votre association est en préparation.",
  disconnected: "Connectez le compte HelloAsso de votre association.",
  connecting: "Terminez l’autorisation dans HelloAsso.",
  connected: "Votre association est connectée à HelloAsso.",
  reconnect: "Une nouvelle autorisation HelloAsso est nécessaire.",
  error: "Le statut de connexion est momentanément indisponible.",
};

export function HelloAssoConnectionPanel({
  view,
  onConnect,
}: {
  view: HelloAssoConnectionView;
  onConnect?: () => void;
}) {
  const canConnect =
    !!onConnect && (view.kind === "disconnected" || view.kind === "reconnect");
  return (
    <fieldset className="admin-payments__stripe-settings">
      <legend>HelloAsso — connexion partenaire</legend>
      <p role="status">{messages[view.kind]}</p>
      {view.kind === "connected" && (
        <p>
          {view.compliance === "eligible"
            ? "Association éligible aux encaissements. Activation distincte requise."
            : view.compliance === "not_eligible"
              ? "Association non éligible aux encaissements. Vérifiez votre dossier HelloAsso."
              : "Éligibilité aux encaissements à vérifier."}
        </p>
      )}
      <p>Les paiements déjà configurés restent inchangés.</p>
      <button
        type="button"
        className="button button--ghost"
        disabled={!canConnect}
        onClick={canConnect ? onConnect : undefined}
      >
        {view.kind === "unavailable"
          ? "Connecter mon compte HelloAsso (bientôt disponible)"
          : view.kind === "connecting"
            ? "Connexion en cours…"
            : view.kind === "connected"
              ? "Compte connecté"
              : view.kind === "reconnect"
                ? "Reconnecter mon compte HelloAsso"
                : "Connecter mon compte HelloAsso"}
      </button>
    </fieldset>
  );
}
