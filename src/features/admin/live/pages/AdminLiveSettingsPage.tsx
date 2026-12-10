import { LiveBroadcastersPanel } from "@/features/admin/live/components/LiveBroadcastersPanel";
import { useEffect, useState, type FormEvent } from "react";
import { useSearchParams } from "react-router-dom";
import { supabase } from "@/infrastructure/supabase/client";
import {
  ExternalLink,
  RadioTower,
  Save,
  ShieldCheck,
  Video,
} from "lucide-react";
import {
  adminLiveSettingsService,
  type ClubLiveSettings,
  type LiveBroadcasterPolicy,
  type PreparedBroadcast,
  type ClubBroadcastSummary,
  type UpstreamConnectionStatus,
  type UpstreamStreamInfo,
} from "@/features/admin/live/services/adminLiveSettingsService";
import { PilotokiLiveCameraStudio } from "@/features/admin/live/components/PilotokiLiveCameraStudio";
import { PilotokiLiveLaunchAssistant } from "@/features/admin/live/components/PilotokiLiveLaunchAssistant";
import "./AdminLiveSettingsPage.css";

export function AdminLiveSettingsPage() {
  const [searchParams] = useSearchParams();
  const [settings, setSettings] = useState<ClubLiveSettings | null>(null);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [connecting, setConnecting] = useState(false);
  const [googleConfigured, setGoogleConfigured] = useState(false);
  const [preparing, setPreparing] = useState(false);
  const [broadcastTitle, setBroadcastTitle] = useState("");
  const [broadcastType, setBroadcastType] = useState<
    "tournoi" | "championnat" | "other"
  >("tournoi");
  const [broadcastStart, setBroadcastStart] = useState("");
  const [madeForKids, setMadeForKids] = useState<"" | "yes" | "no">("");
  const [consentConfirmed, setConsentConfirmed] = useState(false);
  const [prepared, setPrepared] = useState<PreparedBroadcast | null>(null);
  const [calendarMatchId, setCalendarMatchId] = useState<string | null>(null);
  const [calendarMatchError, setCalendarMatchError] = useState("");
  const [linkingVideoId, setLinkingVideoId] = useState<string | null>(null);
  const [linkedVideoIds, setLinkedVideoIds] = useState<string[]>([]);
  const [selectedLaunchVideoId, setSelectedLaunchVideoId] = useState<
    string | null
  >(null);
  const [linkMessage, setLinkMessage] = useState("");
  const [linkError, setLinkError] = useState("");
  const [broadcasts, setBroadcasts] = useState<ClubBroadcastSummary[]>([]);
  const [refreshingStatuses, setRefreshingStatuses] = useState(false);
  const [finishingLiveId, setFinishingLiveId] = useState<string | null>(null);
  const [statusMessage, setStatusMessage] = useState("");
  const [upstreamStatus, setUpstreamStatus] =
    useState<UpstreamConnectionStatus | null>(null);
  const [checkingUpstream, setCheckingUpstream] = useState(false);
  const [upstreamStreams, setUpstreamStreams] = useState<
    UpstreamStreamInfo[] | null
  >(null);
  const [listingUpstream, setListingUpstream] = useState(false);
  const [upstreamListMessage, setUpstreamListMessage] = useState("");
  const [upstreamError, setUpstreamError] = useState("");
  const [prepareError, setPrepareError] = useState("");
  const [googleExpired, setGoogleExpired] = useState(false);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");

  useEffect(() => {
    let active = true;
    adminLiveSettingsService
      .get()
      .then((loaded) => {
        if (active) setSettings(loaded);
      })
      .catch((reason: unknown) => {
        if (active)
          setError(
            reason instanceof Error
              ? reason.message
              : "Impossible de charger les paramètres Pilotoki Live.",
          );
      })
      .finally(() => {
        if (active) setLoading(false);
      });
    return () => {
      active = false;
    };
  }, []);

  useEffect(() => {
    let active = true;
    fetch("/api/live-google-configuration", { cache: "no-store" })
      .then(async (response) =>
        response.ok ? response.json() : { configured: false },
      )
      .then((result: { configured?: boolean }) => {
        if (active) setGoogleConfigured(result.configured === true);
      })
      .catch(() => {
        if (active) setGoogleConfigured(false);
      });
    return () => {
      active = false;
    };
  }, []);

  useEffect(() => {
    if (settings?.connectionStatus !== "connected") return;
    let active = true;
    let inFlight = false;
    const refresh = async () => {
      if (inFlight || document.visibilityState === "hidden") return;
      inFlight = true;
      try {
        const result =
          await adminLiveSettingsService.refreshBroadcastStatuses();
        if (active) setBroadcasts(result.videos);
      } catch {
        // Keep the last known catalogue if YouTube is temporarily unavailable.
      } finally {
        inFlight = false;
      }
    };
    void refresh();
    const interval = window.setInterval(() => void refresh(), 300_000);
    document.addEventListener("visibilitychange", refresh);
    return () => {
      active = false;
      window.clearInterval(interval);
      document.removeEventListener("visibilitychange", refresh);
    };
  }, [settings?.clubId, settings?.connectionStatus]);

  useEffect(() => {
    if (!settings?.clubId) return;
    // Query parameters only propose defaults; the user must still explicitly consent
    // and submit the regular authenticated YouTube preparation form.
    if (searchParams.get("liveClub") !== settings.clubId) return;
    const startsAt = searchParams.get("liveStart");
    const title = searchParams.get("liveTitle")?.trim() || "";
    const kind = searchParams.get("liveType");
    if (!startsAt || !title || title.length > 100) return;
    const start = new Date(startsAt);
    if (!Number.isFinite(start.getTime())) return;
    const date = [
      start.getFullYear(),
      String(start.getMonth() + 1).padStart(2, "0"),
      String(start.getDate()).padStart(2, "0"),
    ].join("-");
    const time = [
      String(start.getHours()).padStart(2, "0"),
      String(start.getMinutes()).padStart(2, "0"),
    ].join(":");
    setBroadcastTitle(title.length < 5 ? `Partie ${title}` : title);
    setBroadcastStart(`${date}T${time}`);
    if (kind === "tournoi" || kind === "championnat" || kind === "other")
      setBroadcastType(kind);
  }, [searchParams, settings?.clubId]);

  useEffect(() => {
    if (!settings?.clubId || searchParams.get("liveClub") !== settings.clubId)
      return;
    const resourceId = searchParams.get("liveResource");
    const startsAt = searchParams.get("liveStart");
    const endsAt = searchParams.get("liveEnd");
    if (!resourceId || !startsAt || !endsAt) return;
    let active = true;
    setCalendarMatchId(null);
    setCalendarMatchError("");
    void supabase
      .rpc("resolve_calendar_competition", {
        target_resource_id: resourceId,
        target_starts_at: startsAt,
        target_ends_at: endsAt,
      })
      .then(({ data, error }) => {
        if (!active) return;
        const match = data as { matchId?: string; kind?: string } | null;
        if (error || !match?.matchId) {
          setCalendarMatchError(
            "La rencontre a changé ou n'est plus identifiable dans le calendrier.",
          );
          return;
        }
        setCalendarMatchId(match.matchId);
        if (match.kind === "tournament") setBroadcastType("tournoi");
        else if (match.kind === "championship") setBroadcastType("championnat");
      });
    return () => {
      active = false;
    };
  }, [searchParams, settings?.clubId]);

  useEffect(() => {
    if (!calendarMatchId || !settings?.canConnectGoogle) return;
    const existing = broadcasts.find(
      (video) => video.sourceId === calendarMatchId,
    );
    if (!existing) return;
    setSelectedLaunchVideoId(existing.id);
    if (upstreamStreams === null) void listUpstreamStreams();
  }, [calendarMatchId, broadcasts, settings?.canConnectGoogle]);

  const googleCallback = new URLSearchParams(window.location.search).get(
    "live_google",
  );

  const connectGoogle = async () => {
    if (connecting) return;
    setConnecting(true);
    setError("");
    try {
      await adminLiveSettingsService.connectGoogle();
    } catch (reason: unknown) {
      setError(
        reason instanceof Error
          ? reason.message
          : "Connexion Google impossible.",
      );
      setConnecting(false);
    }
  };

  const change = (patch: Partial<ClubLiveSettings>) => {
    setSettings((current) => (current ? { ...current, ...patch } : current));
    setMessage("");
  };

  const save = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    if (!settings || saving) return;
    setError("");
    setMessage("");
    setSaving(true);
    try {
      const updated = await adminLiveSettingsService.save(settings);
      setSettings(updated);
      setMessage("Préférences Pilotoki Live enregistrées pour ce club.");
    } catch (reason: unknown) {
      setError(
        reason instanceof Error
          ? reason.message
          : "Impossible d'enregistrer la configuration Pilotoki Live.",
      );
    } finally {
      setSaving(false);
    }
  };

  const prepareBroadcast = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    if (preparing) return;
    setPrepareError("");
    setPrepared(null);
    if (!consentConfirmed) {
      setPrepareError(
        "Confirmez les autorisations de captation et de diffusion.",
      );
      return;
    }
    if (!broadcastStart || madeForKids === "") {
      setPrepareError("Complétez la date et la classification du public.");
      return;
    }
    const date = new Date(broadcastStart);
    if (Number.isNaN(date.getTime())) {
      setPrepareError("Date de diffusion invalide.");
      return;
    }
    setPreparing(true);
    try {
      if (searchParams.get("liveResource") && !calendarMatchId)
        throw new Error(
          "Impossible de vérifier cette partie dans le calendrier.",
        );
      // A match may already be underway when its broadcast is prepared.
      // YouTube requires a future scheduled timestamp even for an immediate live.
      const youtubeStart =
        calendarMatchId && date.getTime() < Date.now() + 120_000
          ? new Date(Date.now() + 180_000)
          : date;
      const created = await adminLiveSettingsService.prepareBroadcast({
        title: broadcastTitle,
        sourceType: broadcastType,
        sourceId: null,
        ...(calendarMatchId &&
        searchParams.get("liveResource") &&
        searchParams.get("liveEnd") &&
        searchParams.get("liveStart")
          ? {
              calendarSlot: {
                resourceId: searchParams.get("liveResource")!,
                startsAt: searchParams.get("liveStart")!,
                endsAt: searchParams.get("liveEnd")!,
              },
            }
          : {}),
        scheduledStartTime: youtubeStart.toISOString(),
        madeForKids: madeForKids === "yes",
        consentConfirmed: true,
      });
      setPrepared(created);
      setBroadcastTitle("");
      const items = await adminLiveSettingsService
        .listBroadcasts()
        .catch(() => null);
      if (items) {
        setBroadcasts(items);
        if (calendarMatchId) {
          const match = items.find(
            (video) => video.sourceId === calendarMatchId,
          );
          if (match) {
            setSelectedLaunchVideoId(match.id);
            if (settings?.canConnectGoogle) {
              try {
                await adminLiveSettingsService.linkYoutubeIngest(match.id);
                setLinkedVideoIds((ids) => [...new Set([...ids, match.id])]);
                try {
                  await adminLiveSettingsService.reuseUpstreamForVideo(
                    match.id,
                  );
                  setLinkMessage(
                    "Régie précédente réaffectée à cette partie, sans démarrer le direct.",
                  );
                } catch (reuseError) {
                  setLinkMessage(
                    reuseError instanceof Error
                      ? `Réaffectation automatique impossible : ${reuseError.message}`
                      : "Sélectionnez une régie compatible pour ce direct.",
                  );
                }
              } catch (reason) {
                setLinkError(
                  reason instanceof Error
                    ? reason.message
                    : "La liaison YouTube nécessite une vérification.",
                );
              }
              if (upstreamStreams === null) void listUpstreamStreams();
            }
          }
        }
      }
    } catch (reason: unknown) {
      const detail =
        reason instanceof Error
          ? reason.message
          : "Impossible de préparer le direct YouTube.";
      if (detail.includes("autorisation YouTube a expiré")) {
        setGoogleExpired(true);
      }
      setPrepareError(detail);
    } finally {
      setPreparing(false);
    }
  };

  const refreshYoutubeStatuses = async () => {
    if (refreshingStatuses) return;
    setRefreshingStatuses(true);
    setStatusMessage("");
    try {
      const result = await adminLiveSettingsService.refreshBroadcastStatuses();
      setBroadcasts(result.videos);
      setStatusMessage(
        result.syncWarning
          ? "YouTube n'a pas pu être interrogé. Les derniers états enregistrés restent affichés."
          : "Statuts YouTube actualisés. Les directs et replays publiés sont visibles sur Pilotoki.",
      );
    } catch (reason) {
      setStatusMessage(
        reason instanceof Error
          ? reason.message
          : "Impossible d'actualiser les directs.",
      );
    } finally {
      setRefreshingStatuses(false);
    }
  };

  const finishActiveLive = async (video: ClubBroadcastSummary) => {
    if (
      finishingLiveId !== null ||
      video.status !== "live" ||
      !settings?.canConnectGoogle
    )
      return;
    if (
      !window.confirm(
        `Terminer définitivement le direct YouTube « ${video.title} » ? Cette opération prépare son replay et ne peut pas être annulée.`,
      )
    )
      return;
    setFinishingLiveId(video.id);
    setStatusMessage("");
    try {
      await adminLiveSettingsService.finishLivekitYoutube(video.id);
      const result = await adminLiveSettingsService.refreshBroadcastStatuses();
      setBroadcasts(result.videos);
      setStatusMessage(
        result.syncWarning
          ? "YouTube a confirmé la clôture. La synchronisation du catalogue est momentanément indisponible."
          : "Direct YouTube terminé. La vidéothèque a été actualisée.",
      );
    } catch (reason) {
      setStatusMessage(
        reason instanceof Error
          ? reason.message
          : "Impossible de confirmer la fin du direct YouTube.",
      );
    } finally {
      setFinishingLiveId(null);
    }
  };

  const listUpstreamStreams = async () => {
    if (listingUpstream) return;
    setListingUpstream(true);
    setUpstreamListMessage("");
    try {
      const inventory = await adminLiveSettingsService.listUpstreamStreams();
      setUpstreamStreams(inventory.streams);
      if (!inventory.configured)
        setUpstreamListMessage("Clé Upstream en lecture seule absente.");
      else if (inventory.unavailable)
        setUpstreamListMessage("Impossible de lire les flux Upstream.");
      else if (!inventory.streams.length)
        setUpstreamListMessage("Aucun flux trouvé sur ce compte Upstream.");
    } catch (reason) {
      setUpstreamListMessage(
        reason instanceof Error
          ? reason.message
          : "Inventaire Upstream indisponible.",
      );
    } finally {
      setListingUpstream(false);
    }
  };

  const checkUpstream = async () => {
    if (checkingUpstream) return;
    setCheckingUpstream(true);
    setUpstreamError("");
    try {
      setUpstreamStatus(
        await adminLiveSettingsService.checkUpstreamConnection(),
      );
    } catch (reason) {
      setUpstreamError(
        reason instanceof Error
          ? reason.message
          : "Connexion Upstream indisponible.",
      );
    } finally {
      setCheckingUpstream(false);
    }
  };

  const linkIngest = async (videoId: string) => {
    if (linkingVideoId) return;
    setLinkingVideoId(videoId);
    setLinkError("");
    setLinkMessage("");
    try {
      const message = await adminLiveSettingsService.linkYoutubeIngest(videoId);
      setLinkedVideoIds((ids) => [...new Set([...ids, videoId])]);
      setLinkMessage(message);
    } catch (reason: unknown) {
      setLinkError(
        reason instanceof Error
          ? reason.message
          : "Impossible de préparer le flux vidéo.",
      );
    } finally {
      setLinkingVideoId(null);
    }
  };

  if (loading) {
    return (
      <section className="admin-page">Chargement de Pilotoki Live…</section>
    );
  }

  return (
    <section className="admin-page admin-live-settings">
      <header className="admin-page__header">
        <p className="admin-page__eyebrow">Paramètres du club</p>
        <h1>Pilotoki Live</h1>
        <p className="admin-page__lead">
          Préparez une partie, puis sélectionnez « Diffuser la partie ».
          Pilotoki connecte le téléphone et lance automatiquement YouTube sans
          passer par une régie extérieure.
        </p>
      </header>

      <div className="admin-live-settings__notice" role="status">
        <RadioTower aria-hidden="true" />
        <div>
          <strong>Diffusion mobile Pilotoki Live via LiveKit</strong>
          <p>
            {settings?.connectionStatus === "connected"
              ? "Directs depuis un téléphone : caméra, micro et flux YouTube sont préparés depuis le même bouton."
              : "La chaîne YouTube commune doit d'abord être autorisée par son responsable."}
          </p>
        </div>
      </div>

      {googleCallback === "connected" && (
        <p role="status" className="admin-live-settings__success">
          Autorisation Google enregistrée. La chaîne peut maintenant être reliée
          aux futures diffusions.
        </p>
      )}
      {googleCallback === "error" && (
        <p role="alert" className="admin-live-settings__error">
          Connexion Google non terminée. Vérifiez le compte choisi et les
          autorisations Google.
        </p>
      )}

      {error && (
        <p role="alert" className="admin-live-settings__error">
          {error}
        </p>
      )}
      {message && (
        <p role="status" className="admin-live-settings__success">
          {message}
        </p>
      )}

      {!settings ? (
        <p className="admin-card">
          Impossible de charger le paramétrage. Vérifiez vos droits
          administrateur sur le club sélectionné.
        </p>
      ) : (
        <form
          onSubmit={(event) => void save(event)}
          className="admin-live-settings__form"
        >
          <article className="admin-card">
            <h2>
              <Video aria-hidden="true" /> Chaîne YouTube Pilotoki
            </h2>
            <p className="admin-live-settings__hint">
              Une seule chaîne YouTube pour tous les clubs. Seule
              l'administration centrale peut gérer l'autorisation Google.
            </p>
            <p>
              <strong>{settings.youtubeChannelLabel || "Pilotoki"}</strong>
            </p>
            <p>
              Identifiant YouTube : <code>{settings.youtubeChannelId}</code>
            </p>
            {Boolean(settings.youtubeChannelId) && (
              <a
                href={`https://www.youtube.com/channel/${settings.youtubeChannelId}`}
                target="_blank"
                rel="noreferrer noopener"
              >
                Voir la chaîne sur YouTube <ExternalLink aria-hidden="true" />
              </a>
            )}
            <p className="admin-live-settings__hint">
              Le lien public n'autorise pas Pilotoki à gérer la chaîne. La
              connexion Google doit être validée une fois par son responsable.
              Aucun mot de passe ni clé YouTube ne doit être saisi ici.
            </p>
            <p role="status">
              <strong>Connexion Google :</strong>{" "}
              {googleExpired
                ? "Autorisation expirée"
                : settings.connectionStatus === "connected"
                  ? "Chaîne autorisée"
                  : "Autorisation nécessaire"}
            </p>
            {settings.canConnectGoogle && (
              <button
                type="button"
                disabled={
                  !googleConfigured ||
                  connecting ||
                  saving ||
                  !settings.youtubeChannelId
                }
                onClick={() => void connectGoogle()}
              >
                {connecting
                  ? "Ouverture de Google…"
                  : settings.connectionStatus === "connected" || googleExpired
                    ? "Reconnecter Google"
                    : "Connecter la chaîne avec Google"}
              </button>
            )}
            {!googleConfigured && (
              <p className="admin-live-settings__hint" role="status">
                Connexion Google non configurée côté serveur. Le bouton sera
                activé après l'ajout des identifiants Google OAuth dans Vercel.
              </p>
            )}
            <small>
              {settings.canConnectGoogle
                ? "Utilisez le compte Google qui gère la chaîne Pilotoki."
                : "La connexion Google est réservée à l'administration pilote. Les préférences de diffusion restent propres à votre club."}
            </small>
          </article>

          <article className="admin-card">
            <h2>
              <ShieldCheck aria-hidden="true" /> Règles prévues pour les directs
            </h2>
            <label>
              Qui pourra demander à diffuser une partie ?
              <select
                value={settings.broadcasterPolicy}
                onChange={(event) =>
                  change({
                    broadcasterPolicy: event.target
                      .value as LiveBroadcasterPolicy,
                  })
                }
              >
                <option value="admin_only">Administrateurs uniquement</option>
                <option value="participants">Participants à la partie</option>
                <option value="approval_required">
                  Participants avec validation de l'administrateur
                </option>
              </select>
            </label>
            <label className="admin-live-settings__checkbox">
              <input
                type="checkbox"
                checked={settings.allowReplays}
                onChange={(event) =>
                  change({ allowReplays: event.target.checked })
                }
              />
              Prévoir l'affichage des replays dans la vidéothèque
            </label>
            <p className="admin-live-settings__hint">
              Ce sont des préférences pour la future version. Elles n'accordent
              actuellement aucun droit de lancer un direct et ne remplacent pas
              les autorisations de captation et de diffusion des joueurs.
            </p>
          </article>

          <article className="admin-card">
            <h2>Étapes restantes</h2>
            <ol>
              <li>
                Validation des directs par YouTube Studio sur la chaîne
                Pilotoki.
              </li>
              <li>Autorisation Google de la chaîne (bouton ci-dessus).</li>
              <li>Passerelle sécurisée entre la caméra mobile et YouTube.</li>
              <li>Tests de consentement, modération, direct et replay.</li>
            </ol>
          </article>

          <button type="submit" disabled={saving}>
            <Save aria-hidden="true" />
            {saving ? "Enregistrement…" : "Enregistrer les préférences Live"}
          </button>
        </form>
      )}
      {settings?.canConnectGoogle && (
        <LiveBroadcastersPanel clubId={settings.clubId} />
      )}
      {settings?.connectionStatus === "connected" && (
        <section className="admin-card admin-live-settings__prepare">
          <h2>
            <RadioTower aria-hidden="true" /> Préparer un direct YouTube
          </h2>
          <p className="admin-live-settings__hint">
            Cette action crée une diffusion non répertoriée sur la chaîne
            Pilotoki et l'associe à votre club. Elle ne démarre pas la vidéo :
            la passerelle caméra reste à intégrer.
          </p>
          {searchParams.get("liveClub") === settings.clubId && (
            <p className="admin-live-settings__hint" role="status">
              Partie sélectionnée depuis le calendrier : vérifiez les
              informations, les autorisations et la date avant de créer le
              direct.
            </p>
          )}
          {calendarMatchId && (
            <p role="status">
              Rencontre reconnue depuis le calendrier. Le direct sera lié à
              cette partie et ne sera pas créé en double.
            </p>
          )}
          {calendarMatchError && <p role="alert">{calendarMatchError}</p>}
          {calendarMatchId &&
            broadcasts.some((video) => video.sourceId === calendarMatchId) && (
              <p role="status">
                Le direct de cette partie existe déjà. Sa régie est ouverte
                ci-dessous : utilisez « Diffuser cette partie ».
              </p>
            )}
          <form onSubmit={(event) => void prepareBroadcast(event)}>
            <label>
              Titre de la partie
              <input
                type="text"
                minLength={5}
                maxLength={100}
                required
                value={broadcastTitle}
                onChange={(event) => setBroadcastTitle(event.target.value)}
                placeholder="Finale 4e série — Équipe A / Équipe B"
              />
            </label>
            <label>
              Type de rencontre
              <select
                value={broadcastType}
                onChange={(event) =>
                  setBroadcastType(
                    event.target.value as "tournoi" | "championnat" | "other",
                  )
                }
              >
                <option value="tournoi">Tournoi</option>
                <option value="championnat">Championnat</option>
                <option value="other">Partie libre / autre</option>
              </select>
            </label>
            <label>
              Date et heure prévues
              <input
                type="datetime-local"
                required
                value={broadcastStart}
                onChange={(event) => setBroadcastStart(event.target.value)}
              />
            </label>
            <label>
              Ce contenu est-il spécifiquement destiné aux enfants ?
              <select
                value={madeForKids}
                required
                onChange={(event) =>
                  setMadeForKids(event.target.value as "" | "yes" | "no")
                }
              >
                <option value="">Choisir une réponse</option>
                <option value="no">Non</option>
                <option value="yes">Oui</option>
              </select>
            </label>
            <label className="admin-live-settings__checkbox">
              <input
                type="checkbox"
                checked={consentConfirmed}
                onChange={(event) => setConsentConfirmed(event.target.checked)}
                required
              />
              Je confirme disposer des autorisations nécessaires pour filmer et
              diffuser les participants.
            </label>
            {prepareError && (
              <p role="alert" className="admin-live-settings__error">
                {prepareError}
              </p>
            )}
            {googleExpired && settings.canConnectGoogle && (
              <button
                type="button"
                disabled={!googleConfigured || connecting || saving}
                onClick={() => void connectGoogle()}
              >
                {connecting ? "Ouverture de Google…" : "Reconnecter Google"}
              </button>
            )}
            {prepared && (
              <p role="status" className="admin-live-settings__success">
                Direct préparé sur YouTube :{" "}
                <a
                  href={prepared.youtubeUrl}
                  target="_blank"
                  rel="noopener noreferrer"
                >
                  {prepared.title} <ExternalLink aria-hidden="true" />
                </a>
                . La diffusion caméra n'est pas encore active.
              </p>
            )}
            <button
              type="submit"
              disabled={
                preparing ||
                !consentConfirmed ||
                madeForKids === "" ||
                (Boolean(searchParams.get("liveResource")) &&
                  !calendarMatchId) ||
                (Boolean(calendarMatchId) &&
                  broadcasts.some(
                    (video) => video.sourceId === calendarMatchId,
                  ))
              }
            >
              {preparing
                ? "Création sur YouTube…"
                : "Préparer le direct sur YouTube"}
            </button>
          </form>
          {broadcasts.length > 0 && (
            <div className="admin-live-settings__broadcasts">
              <h3>Directs préparés pour ce club</h3>
              <button
                type="button"
                disabled={refreshingStatuses}
                onClick={() => void refreshYoutubeStatuses()}
              >
                {refreshingStatuses
                  ? "Vérification YouTube…"
                  : "Actualiser les directs et replays"}
              </button>
              {statusMessage && <p role="status">{statusMessage}</p>}
              <p className="admin-live-settings__hint">
                La liaison RTMPS crée la destination de diffusion sur YouTube,
                sans transmettre la caméra. Cette opération sera possible après
                l'activation des directs sur la chaîne.
              </p>
              {linkError && (
                <p role="alert" className="admin-live-settings__error">
                  {linkError}
                </p>
              )}
              {linkMessage && (
                <p role="status" className="admin-live-settings__success">
                  {linkMessage}
                </p>
              )}
              <ul>
                {broadcasts.map((video) => (
                  <li key={video.id}>
                    <a
                      href={video.youtubeUrl}
                      target="_blank"
                      rel="noopener noreferrer"
                    >
                      {video.title} <ExternalLink aria-hidden="true" />
                    </a>
                    <small>
                      {video.status === "scheduled"
                        ? "En préparation — vidéo non démarrée"
                        : video.status === "live"
                          ? "En direct"
                          : video.status === "replay"
                            ? "Replay"
                            : "Masquée"}
                    </small>
                    {video.status === "scheduled" && (
                      <a
                        href={`/live/camera?videoId=${encodeURIComponent(video.id)}&launch=1`}
                        rel="noopener noreferrer"
                      >
                        Diffuser la partie
                      </a>
                    )}
                    <button
                      type="button"
                      aria-expanded={selectedLaunchVideoId === video.id}
                      onClick={() => {
                        setSelectedLaunchVideoId((current) =>
                          current === video.id ? null : video.id,
                        );
                        if (
                          settings.canConnectGoogle &&
                          upstreamStreams === null
                        )
                          void listUpstreamStreams();
                      }}
                    >
                      {selectedLaunchVideoId === video.id
                        ? "Masquer les options avancées"
                        : "Options avancées (ancienne régie)"}
                    </button>
                    {video.status === "live" && settings.canConnectGoogle && (
                      <button
                        type="button"
                        disabled={finishingLiveId !== null}
                        onClick={() => void finishActiveLive(video)}
                      >
                        {finishingLiveId === video.id
                          ? "Clôture YouTube…"
                          : "Terminer le direct YouTube"}
                      </button>
                    )}
                    {selectedLaunchVideoId === video.id && (
                      <PilotokiLiveLaunchAssistant
                        broadcast={video}
                        onFinished={() => void refreshYoutubeStatuses()}
                        canAssociate={settings.canConnectGoogle}
                        streams={
                          settings.canConnectGoogle
                            ? (upstreamStreams ?? [])
                            : []
                        }
                      />
                    )}
                    {video.status === "scheduled" &&
                      selectedLaunchVideoId === video.id && (
                        <button
                          type="button"
                          disabled={
                            linkingVideoId !== null ||
                            linkedVideoIds.includes(video.id)
                          }
                          onClick={() => void linkIngest(video.id)}
                        >
                          {linkingVideoId === video.id
                            ? "Liaison YouTube…"
                            : linkedVideoIds.includes(video.id)
                              ? "Flux YouTube lié"
                              : "Lier manuellement le flux YouTube"}
                        </button>
                      )}
                  </li>
                ))}
              </ul>
            </div>
          )}
        </section>
      )}
      {settings?.connectionStatus === "connected" && (
        <section className="admin-card admin-live-settings__upstream">
          <h2>Connexion Upstream</h2>
          <p className="admin-live-settings__hint">
            Vérifiez ici que Pilotoki peut contacter votre compte Upstream. La
            clé API est conservée uniquement sur le serveur Vercel et aucune
            commande de démarrage ou d'arrêt n'est envoyée.
          </p>
          <button
            type="button"
            disabled={checkingUpstream}
            onClick={() => void checkUpstream()}
          >
            {checkingUpstream
              ? "Vérification…"
              : "Tester la connexion Upstream"}
          </button>
          {upstreamStatus && (
            <p role="status">
              {!upstreamStatus.configured
                ? "Clé API non configurée sur Vercel (UPSTREAM_API_TOKEN)."
                : upstreamStatus.connected
                  ? "Connexion Upstream validée."
                  : "Clé configurée, mais Upstream ne répond pas ou refuse l'accès."}
            </p>
          )}
          {upstreamError && <p role="alert">{upstreamError}</p>}
          {settings.canConnectGoogle && (
            <>
              <button
                type="button"
                disabled={listingUpstream}
                onClick={() => void listUpstreamStreams()}
              >
                {listingUpstream
                  ? "Recherche…"
                  : "Voir les flux de mon compte Upstream"}
              </button>
              {upstreamListMessage && (
                <p role="status">{upstreamListMessage}</p>
              )}
              {upstreamStreams && upstreamStreams.length > 0 && (
                <ul>
                  {upstreamStreams.map((stream) => (
                    <li key={stream.id}>
                      <strong>{stream.name}</strong> — {stream.status} (
                      {stream.type})
                    </li>
                  ))}
                </ul>
              )}
              <p className="admin-live-settings__hint">
                Inventaire en lecture seule, réservé à l'administration pilote.
                Les commandes de démarrage et d'arrêt resteront désactivées tant
                qu'un flux n'est pas explicitement associé au bon club et à sa
                diffusion YouTube.
              </p>
            </>
          )}

          <p className="admin-live-settings__hint">
            Pour connecter le compte : créez une clé API dédiée en lecture seule
            dans Upstream → Profile → API Keys, puis ajoutez-la aux variables de
            production Vercel sous le nom UPSTREAM_API_TOKEN. Ne saisissez
            jamais cette clé dans Pilotoki ni dans une conversation.
          </p>
        </section>
      )}
      {settings?.connectionStatus === "connected" && (
        <PilotokiLiveCameraStudio />
      )}
    </section>
  );
}
