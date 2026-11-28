import { useEffect, useState } from "react";
import { supabase } from "@/infrastructure/supabase/client";

type AudienceSettings = {
  audience: "external" | "internal";
  network_notification: boolean;
  can_manage_network: boolean;
  editable: boolean;
  opening_sent: boolean;
};

export function TournamentAudiencePanel({
  tournamentId,
}: {
  tournamentId: string;
}) {
  const [settings, setSettings] = useState<AudienceSettings | null>(null);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");

  useEffect(() => {
    let active = true;
    void (async () => {
      const { data, error: loadError } = await supabase.rpc(
        "admin_get_tournament_audience",
        { target_tournament_id: tournamentId },
      );
      if (!active) return;
      if (loadError || !data) {
        setError("Impossible de charger le type de tournoi.");
        return;
      }
      setSettings(data as AudienceSettings);
    })();
    return () => {
      active = false;
    };
  }, [tournamentId]);

  const save = async () => {
    if (!settings || !settings.editable) return;
    setSaving(true);
    setError("");
    setMessage("");
    try {
      const { error: saveError } = await supabase.rpc(
        "admin_set_tournament_audience",
        {
          target_tournament_id: tournamentId,
          target_audience: settings.audience,
          target_network_notification: settings.can_manage_network
            ? settings.network_notification
            : null,
        },
      );
      if (saveError) throw saveError;
      setMessage("Paramètres de communication enregistrés.");
    } catch {
      setError("Impossible d’enregistrer le type de tournoi.");
    } finally {
      setSaving(false);
    }
  };

  return (
    <section className="admin-card" style={{ padding: 16 }}>
      <h3>Type de tournoi et communication</h3>
      {settings && (
        <>
          <label>
            Type de tournoi
            <select
              value={settings.audience}
              disabled={!settings.editable || saving}
              onChange={(event) =>
                setSettings({
                  ...settings,
                  audience: event.target.value as "internal" | "external",
                })
              }
            >
              <option value="external">Tournoi externe</option>
              <option value="internal">Tournoi interne</option>
            </select>
          </label>
          {settings.audience === "external" &&
            settings.can_manage_network && (
              <label>
                <input
                  type="checkbox"
                  checked={settings.network_notification}
                  disabled={!settings.editable || saving}
                  onChange={(event) =>
                    setSettings({
                      ...settings,
                      network_notification: event.target.checked,
                    })
                  }
                />
                Notifier tout le réseau Pilotoki
              </label>
            )}
          <p>
            {settings.audience === "external" && settings.network_notification
              ? "Audience : tous les comptes Pilotoki."
              : "Audience : licenciés du club organisateur."}
          </p>
          <p>
            {settings.opening_sent
              ? "Notification d’ouverture déjà publiée."
              : "Notification d’ouverture non publiée."}
          </p>
          {settings.editable && (
            <button type="button" disabled={saving} onClick={() => void save()}>
              Enregistrer le type de tournoi
            </button>
          )}
        </>
      )}
      {error && <p role="alert">{error}</p>}
      {message && <p role="status">{message}</p>}
    </section>
  );
}
