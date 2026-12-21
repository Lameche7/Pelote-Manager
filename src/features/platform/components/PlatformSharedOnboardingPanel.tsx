import { useCallback, useEffect, useState } from "react";
import {
  CLUB_MODULES,
  FULL_CLUB_MODULES,
  TOURNAMENT_CLUB_MODULES,
  parseClubModules,
  type ClubModules,
} from "@/features/admin/config/clubModules";
import { requirePlatformSupabase } from "@/infrastructure/platform/platformClient";
import type { PlatformClub } from "../services/platformRegistryService";

const labels = [
  "Tournois",
  "Planning global des tournois",
  "Inscriptions en ligne",
  "Arbitrage des tournois",
  "Paiements",
  "Communications et notifications",
  "Réservations classiques",
  "Championnats",
  "Gestion des licences",
  "Mode TV",
  "Pilotoki Live",
  "Gestion des bénévoles",
];

const emptyProfile = () =>
  Object.fromEntries(CLUB_MODULES.map((key) => [key, false])) as ClubModules;

export type SharedOnboardingInspection = {
  eligible: boolean;
  enabled: boolean;
  firstAdminReady: boolean | null;
  accessState: {
    paused: boolean;
    revision: number;
    state: "confirmed" | "pending" | "mismatch";
  } | null;
  onboarding: {
    modules: ClubModules;
    phase: "prepared" | "first_admin_pending" | "ready";
    business_club_id: string | null;
  } | null;
};

function parseInspection(value: unknown): SharedOnboardingInspection {
  const state = value as SharedOnboardingInspection | null;
  if (
    !state ||
    typeof state.eligible !== "boolean" ||
    typeof state.enabled !== "boolean" ||
    (state.firstAdminReady !== null &&
      typeof state.firstAdminReady !== "boolean")
  ) {
    throw new Error("État invalide.");
  }
  if (
    state.onboarding &&
    (!parseClubModules(state.onboarding.modules) ||
      typeof state.onboarding.modules.volunteers !== "boolean" ||
      !["prepared", "first_admin_pending", "ready"].includes(
        state.onboarding.phase,
      ))
  )
    throw new Error("Configuration invalide.");
  if (
    state.accessState !== null &&
    (!state.accessState ||
      typeof state.accessState.paused !== "boolean" ||
      !Number.isSafeInteger(state.accessState.revision) ||
      state.accessState.revision < 0 ||
      !["confirmed", "pending", "mismatch"].includes(state.accessState.state))
  )
    throw new Error("État d’accès invalide.");
  return state;
}

export function PlatformSharedOnboardingPanel({
  club,
  onInspection,
  onChanged,
}: {
  club: PlatformClub;
  onInspection: (clubId: string, value: SharedOnboardingInspection) => void;
  onChanged: () => Promise<void>;
}) {
  const [inspection, setInspection] =
    useState<SharedOnboardingInspection | null>(null);
  const [profile, setProfile] = useState<ClubModules>(emptyProfile);
  const [confirmed, setConfirmed] = useState(false);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");
  const refresh = useCallback(async () => {
    const { data, error } = await requirePlatformSupabase().functions.invoke(
      "platform-shared-onboarding",
      { method: "POST", body: { action: "inspect", clubId: club.id } },
    );
    if (error) throw error;
    return parseInspection(data);
  }, [club.id]);

  useEffect(() => {
    let current = true;
    void refresh()
      .then((state) => {
        if (!current) return;
        setInspection(state);
        if (state.onboarding) setProfile(state.onboarding.modules);
        onInspection(club.id, state);
      })
      .catch(() => {
        if (current) setMessage("Intégration partagée indisponible.");
      });
    return () => {
      current = false;
    };
  }, [refresh, onInspection, club.id]);

  const changeProfile = (next: ClubModules) => {
    setProfile(next);
    setConfirmed(false);
  };
  const submit = async () => {
    if (
      !inspection?.enabled ||
      !confirmed ||
      busy ||
      !CLUB_MODULES.some((key) => profile[key])
    )
      return;
    setBusy(true);
    setMessage("");
    try {
      const { error } = await requirePlatformSupabase().functions.invoke(
        "platform-shared-onboarding",
        {
          method: "POST",
          body: {
            action: "provision",
            clubId: club.id,
            modules: profile,
            confirm: true,
          },
        },
      );
      if (error) throw error;
      setMessage("Intégration enregistrée. Vérification du résultat…");
    } catch {
      setMessage(
        "Intégration non confirmée. Réessayez avec la même configuration après vérification.",
      );
    } finally {
      setConfirmed(false);
      try {
        const state = await refresh();
        setInspection(state);
        if (state.onboarding) setProfile(state.onboarding.modules);
        onInspection(club.id, state);
        await onChanged();
      } catch {
        setMessage("État non confirmé. Actualisez avant de réessayer.");
      }
      setBusy(false);
    }
  };

  if (inspection && !inspection.eligible && !inspection.onboarding) return null;
  const phase = inspection?.onboarding?.phase;
  return (
    <section
      className="platform-provisioning"
      aria-label="Intégration multiclub sur mesure"
    >
      <strong>Intégration multiclub sur mesure</strong>
      {!inspection ? (
        <p role="status">{message || "Vérification de la demande…"}</p>
      ) : (
        <>
          <p>
            Infrastructure commune à Lourdes et Morlaàs. Aucun projet ni
            abonnement supplémentaire créé.
          </p>
          {phase === "ready" ? (
            <>
              {inspection.firstAdminReady ? (
                <>
                  <p>
                    Environnement créé, premier administrateur rattaché.
                    Abonnement non facturé par cette opération.
                  </p>
                  <a href={`/?club=${encodeURIComponent(club.slug)}`}>
                    Ouvrir l’espace du club
                  </a>
                </>
              ) : (
                <p role="alert">
                  Le premier administrateur n’a plus les droits attendus.
                  Vérifiez son rattachement avant de poursuivre. Aucun droit
                  n’est restauré automatiquement.
                </p>
              )}
              {inspection.accessState?.state === "pending" && (
                <p role="status">
                  Transition d’accès en attente de confirmation des deux bases.
                </p>
              )}
              {inspection.accessState?.state === "mismatch" && (
                <p role="alert">
                  États d’accès divergents. Une vérification manuelle est
                  requise.
                </p>
              )}
              {inspection.accessState?.state === "confirmed" &&
                inspection.accessState.paused && (
                  <p role="status">
                    Pause métier confirmée. Suspension commerciale non activée.
                  </p>
                )}
              <p>
                Les modules peuvent ensuite être modifiés dans l’administration
                métier sécurisée. Avant ouverture au public, configurez les
                installations, la saison, les horaires et les tarifs du club.
                Les paiements en ligne et le Mode TV ne sont pas activés
                automatiquement. Les connexions HelloAsso et Live des nouveaux
                clubs restent indisponibles jusqu’à leur intégration spécifique.
              </p>
            </>
          ) : (
            <>
              {!inspection.enabled && (
                <p role="status">Création désactivée côté serveur.</p>
              )}
              {phase === "first_admin_pending" && (
                <p>
                  Club créé. Le compte du premier administrateur doit être
                  confirmé ou vérifié avant rattachement.
                </p>
              )}
              {phase === "prepared" && (
                <p>Configuration réservée. Reprendre avec les mêmes modules.</p>
              )}
              <p>
                La formule commerciale ne sélectionne aucun module
                automatiquement.
              </p>
              {!phase && (
                <div className="platform-club__actions">
                  <button
                    type="button"
                    disabled={busy}
                    onClick={() => changeProfile({ ...FULL_CLUB_MODULES })}
                  >
                    Tout sélectionner
                  </button>
                  <button
                    type="button"
                    disabled={busy}
                    onClick={() =>
                      changeProfile({ ...TOURNAMENT_CLUB_MODULES })
                    }
                  >
                    Base tournois
                  </button>
                  <button
                    type="button"
                    disabled={busy}
                    onClick={() => changeProfile(emptyProfile())}
                  >
                    Tout désélectionner
                  </button>
                </div>
              )}
              {CLUB_MODULES.map((key, index) => (
                <label
                  key={key}
                  style={{
                    display: "flex",
                    gap: "0.75rem",
                    alignItems: "center",
                  }}
                >
                  <input
                    type="checkbox"
                    checked={profile[key]}
                    disabled={busy || Boolean(phase)}
                    onChange={(event) =>
                      changeProfile({ ...profile, [key]: event.target.checked })
                    }
                  />
                  {labels[index]}
                </label>
              ))}
              <label
                style={{
                  display: "flex",
                  gap: "0.75rem",
                  alignItems: "center",
                }}
              >
                <input
                  type="checkbox"
                  checked={confirmed}
                  disabled={busy || !inspection.enabled}
                  onChange={(event) => setConfirmed(event.target.checked)}
                />
                Je valide ces modules et le rattachement au contact confirmé du
                club.
              </label>
              <button
                className="button button--primary"
                type="button"
                disabled={
                  !inspection.enabled ||
                  busy ||
                  !confirmed ||
                  !CLUB_MODULES.some((key) => profile[key])
                }
                onClick={() => void submit()}
              >
                {busy
                  ? "Intégration en cours…"
                  : phase
                    ? "Reprendre l’intégration"
                    : "Créer l’environnement du club"}
              </button>
            </>
          )}
          {message && <p role="status">{message}</p>}
        </>
      )}
    </section>
  );
}
