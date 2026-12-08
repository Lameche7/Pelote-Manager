import { useEffect, useRef, useState } from "react";
import {
  HELLOASSO_PENDING_KEY,
  parseHelloAssoCallback,
} from "@/features/admin/services/helloassoCallback";
import { helloassoConnectionService } from "@/features/admin/services/helloassoConnectionService";

export function HelloAssoConnectReturnPage() {
  const started = useRef(false);
  const [message, setMessage] = useState(
    "Vérification de la connexion HelloAsso…",
  );
  const [returnPath, setReturnPath] = useState("/");
  useEffect(() => {
    if (started.current) return;
    started.current = true;
    const search = window.location.search;
    window.history.replaceState(null, "", window.location.pathname);
    async function complete() {
      try {
        const raw = sessionStorage.getItem(HELLOASSO_PENDING_KEY);
        sessionStorage.removeItem(HELLOASSO_PENDING_KEY);
        const pending = parseHelloAssoCallback(search, raw, Date.now());
        if (!pending || !helloassoConnectionService.available) {
          throw new Error("Authorization unavailable");
        }
        const saved = JSON.parse(raw ?? "{}");
        if (
          typeof saved.returnPath === "string" &&
          saved.returnPath.startsWith("/") &&
          !saved.returnPath.startsWith("//") &&
          !saved.returnPath.includes("\\") &&
          new URL(saved.returnPath, window.location.origin).origin ===
            window.location.origin
        ) {
          setReturnPath(saved.returnPath);
        }
        const result = await helloassoConnectionService.finish(
          pending.clubId,
          pending.state,
          pending.code,
        );
        setMessage(
          result.compliance === "eligible"
            ? "Compte HelloAsso connecté. L’activation des paiements reste distincte."
            : "Compte HelloAsso connecté. L’éligibilité aux encaissements reste à vérifier.",
        );
      } catch {
        setMessage(
          "Connexion HelloAsso non confirmée. Revenez aux paramètres du club pour recommencer.",
        );
      }
    }
    void complete();
  }, []);
  return (
    <main>
      <h1>Connexion HelloAsso</h1>
      <p role="status">{message}</p>
      <a href={returnPath}>Retour à Pilotoki</a>
    </main>
  );
}
