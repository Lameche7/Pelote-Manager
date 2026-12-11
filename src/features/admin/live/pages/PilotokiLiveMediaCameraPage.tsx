import { useEffect, useRef, useState } from "react";
import { Link, useSearchParams } from "react-router-dom";
import { supabase } from "@/infrastructure/supabase/client";
import { useLiveWakeLock } from "./useLiveWakeLock";
import { PilotokiLiveHealthPanel } from "./PilotokiLiveHealthPanel";

const ID =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const ORIGIN = "https://media.pelotemanager.fr";

const QUALITY = {
  "720p30": { width: 1280, height: 720, fps: 30, bitrate: 4_000_000 },
  "1080p30": { width: 1920, height: 1080, fps: 30, bitrate: 10_000_000 },
  "1080p60": { width: 1920, height: 1080, fps: 60, bitrate: 12_000_000 },
} as const;

type Relay = {
  quality?: keyof typeof QUALITY;
  rotationSupported?: boolean;
  reconnectSupported?: boolean;
  recoverySupported?: boolean;
  rotation?: number;
  broadcastLive?: boolean;
  youtubeBroadcast?: string;
  youtubeSignal?: string;
  youtubeHealth?: string;
  reserved?: boolean;
  cameraReady?: boolean;
  relayRunning?: boolean;
  relayFailed?: boolean;
  cameraToken?: string;
  whipUrl?: string;
  status?: string;
  completed?: boolean;
  error?: string;
};

async function command(
  videoId: string,
  action?: string,
  rotation?: number,
): Promise<Relay> {
  const { data } = await supabase.auth.getSession();
  const token = data.session?.access_token;
  if (!token) throw new Error("Reconnectez-vous à Pilotoki.");
  const response = await fetch("/api/live-youtube-ingest", {
    method: "POST",
    headers: {
      authorization: `Bearer ${token}`,
      "content-type": "application/json",
    },
    body: JSON.stringify({ videoId, action, confirmed: true, rotation }),
    cache: "no-store",
    signal: AbortSignal.timeout(25000),
  });
  const result = (await response.json()) as Relay;
  if (!response.ok)
    throw new Error(result.error ?? "Commande vidéo non confirmée.");
  return result;
}

const wait = (ms: number) =>
  new Promise<void>((resolve) => window.setTimeout(resolve, ms));

function gatherIce(peer: RTCPeerConnection): Promise<void> {
  return new Promise((resolve, reject) => {
    if (peer.iceGatheringState === "complete") {
      resolve();
      return;
    }
    const timer = window.setTimeout(() => {
      peer.removeEventListener("icegatheringstatechange", changed);
      reject(new Error("Collecte des adresses réseau incomplète."));
    }, 12000);
    function changed() {
      if (peer.iceGatheringState !== "complete") return;
      window.clearTimeout(timer);
      peer.removeEventListener("icegatheringstatechange", changed);
      resolve();
    }
    peer.addEventListener("icegatheringstatechange", changed);
  });
}

export function PilotokiLiveMediaCameraPage() {
  const [params] = useSearchParams();
  const videoId = params.get("videoId") ?? "";
  const preview = useRef<HTMLVideoElement>(null);
  const local = useRef<MediaStream | null>(null);
  const connection = useRef<RTCPeerConnection | null>(null);
  const active = useRef(true);
  const lock = useRef(false);
  const autoAllowed = useRef<string | null>(null);
  const autoAttempts = useRef(0);
  const failureSince = useRef(0);
  const reconnectRef = useRef<(() => Promise<void>) | null>(null);
  const [busy, setBusy] = useState(false);
  const [consent, setConsent] = useState(false);
  const [phase, setPhase] = useState<
    "idle" | "camera" | "feeding" | "live" | "done" | "uncertain"
  >("idle");
  const [message, setMessage] = useState("");
  const [error, setError] = useState("");
  const [capture, setCapture] = useState("");
  const [rotation, setRotation] = useState(0);
  const [rotationSupported, setRotationSupported] = useState(false);
  const [reconnectSupported, setReconnectSupported] = useState(false);
  const [recoverySupported, setRecoverySupported] = useState(false);
  const [orientationConfirmed, setOrientationConfirmed] = useState(false);
  const [dimensions, setDimensions] = useState({ width: 0, height: 0 });
  const wakeEnabled =
    ID.test(videoId) && phase !== "done" && (busy || phase !== "idle");
  const wakeStatus = useLiveWakeLock(wakeEnabled);
  const sideways = rotation === 90 || rotation === 270;
  const landscape =
    dimensions.width > 0 &&
    dimensions.height > 0 &&
    (sideways
      ? dimensions.height > dimensions.width
      : dimensions.width > dimensions.height);

  const updatePreviewDimensions = () => {
    const element = preview.current;
    if (!element) return;
    setDimensions({ width: element.videoWidth, height: element.videoHeight });
    setOrientationConfirmed(false);
  };

  const closeCamera = () => {
    connection.current?.close();
    connection.current = null;
    local.current?.getTracks().forEach((track) => track.stop());
    local.current = null;
    setCapture("");
    setDimensions({ width: 0, height: 0 });
    setOrientationConfirmed(false);
    if (preview.current) preview.current.srcObject = null;
  };

  useEffect(() => {
    active.current = true;
    return () => {
      active.current = false;
      autoAllowed.current = null;
      closeCamera();
    };
  }, []);

  useEffect(() => {
    if (!ID.test(videoId)) return;
    let cancelled = false;
    void command(videoId, "mediamtx_status")
      .then((result) => {
        if (!cancelled && result.reserved) {
          setReconnectSupported(result.reconnectSupported === true);
          setRecoverySupported(result.recoverySupported === true);
          setPhase("uncertain");
          setMessage(
            "Une régie est déjà réservée. Vérifiez le direct avant toute nouvelle captation.",
          );
        }
      })
      .catch(() => {
        // The start action still verifies the gateway and permissions.
      });
    return () => {
      cancelled = true;
    };
  }, [videoId]);

  const perform = async (operation: () => Promise<void>) => {
    if (lock.current) return;
    lock.current = true;
    setBusy(true);
    setError("");
    try {
      await operation();
    } catch (reason) {
      if (active.current)
        setError(
          reason instanceof Error ? reason.message : "Commande non confirmée.",
        );
    } finally {
      lock.current = false;
      if (active.current) setBusy(false);
    }
  };

  const connectCamera = async (access: Relay) => {
    const expected = new RegExp(
      "^" +
        ORIGIN.replaceAll(".", "\\.") +
        "/pilotoki-" +
        videoId +
        "-[a-f0-9]{16}/whip$",
    );
    if (
      typeof access.whipUrl !== "string" ||
      !expected.test(access.whipUrl) ||
      !/^[A-Za-z0-9_-]{43}$/.test(access.cameraToken ?? "")
    )
      throw new Error("Autorisation caméra invalide.");
    setRotation(access.rotation ?? 0);
    setReconnectSupported(access.reconnectSupported === true);
    setRecoverySupported(access.recoverySupported === true);
    setRotationSupported(access.rotationSupported === true);
    setOrientationConfirmed(false);
    const profile = QUALITY[access.quality ?? "720p30"] ?? QUALITY["720p30"];
    setMessage("Connexion de la caméra et du microphone…");
    const stream = await navigator.mediaDevices.getUserMedia({
      video: {
        facingMode: { ideal: "environment" },
        width: { ideal: profile.width, max: profile.width },
        height: { ideal: profile.height, max: profile.height },
        frameRate: { ideal: profile.fps, max: profile.fps },
      },
      audio: { echoCancellation: false, noiseSuppression: false },
    });
    if (!active.current) {
      stream.getTracks().forEach((track) => track.stop());
      return;
    }
    local.current = stream;
    if (preview.current) preview.current.srcObject = stream;
    const video = stream.getVideoTracks()[0];
    const audio = stream.getAudioTracks()[0];
    if (!video || !audio)
      throw new Error("La caméra et le microphone sont nécessaires.");
    const settings = video.getSettings();
    if ("contentHint" in video) video.contentHint = "motion";
    setCapture(
      `Capture négociée : ${settings.width ?? "?"} × ${settings.height ?? "?"} · ${settings.frameRate ? Math.round(settings.frameRate) : "?"} i/s. Objectif sortie : ${profile.height}p${profile.fps}.`,
    );
    if (
      !access.rotationSupported &&
      settings.width &&
      settings.height &&
      settings.height > settings.width
    )
      throw new Error("Placez le téléphone en paysage puis recommencez.");
    // Discover a public-facing candidate on mobile networks behind NAT.
    const peer = new RTCPeerConnection({
      iceServers: [{ urls: "stun:stun.l.google.com:19302" }],
      bundlePolicy: "max-bundle",
    });
    connection.current = peer;
    const vt = peer.addTransceiver(video, {
      direction: "sendonly",
      streams: [stream],
      sendEncodings: [
        { maxBitrate: profile.bitrate, maxFramerate: profile.fps },
      ],
    });
    const codecs = RTCRtpSender.getCapabilities("video")?.codecs ?? [];
    const h264 = codecs.filter(
      (codec) => codec.mimeType.toLowerCase() === "video/h264",
    );
    if (h264.length) vt.setCodecPreferences(h264);
    peer.addTransceiver(audio, {
      direction: "sendonly",
      streams: [stream],
    });
    peer.onconnectionstatechange = () => {
      if (
        active.current &&
        connection.current === peer &&
        ["failed", "disconnected"].includes(peer.connectionState)
      )
        setError(
          "Connexion caméra interrompue. Vérifiez le réseau et la régie.",
        );
    };
    await peer.setLocalDescription(await peer.createOffer());
    await gatherIce(peer);
    if (!active.current) return;
    const response = await fetch(access.whipUrl, {
      method: "POST",
      headers: {
        authorization: `Bearer ${access.cameraToken}`,
        "content-type": "application/sdp",
      },
      body: peer.localDescription?.sdp,
      redirect: "error",
      signal: AbortSignal.timeout(15000),
    });
    if (response.status !== 201)
      throw new Error("MediaMTX a refusé la caméra.");
    await peer.setRemoteDescription({
      type: "answer",
      sdp: await response.text(),
    });
    for (let attempt = 0; attempt < 20; attempt++) {
      if (!active.current) return;
      const state = await command(videoId, "mediamtx_status");
      if (state.cameraReady) {
        if (
          state.relayFailed ||
          (access.broadcastLive && !state.relayRunning)
        ) {
          setPhase("uncertain");
          setMessage(
            "Caméra reçue. Le relais YouTube doit être récupéré séparément.",
          );
        } else if (state.relayRunning) {
          setPhase(access.broadcastLive ? "live" : "feeding");
          setMessage("Caméra reconnectée. Vérifiez le rendu sur YouTube.");
        } else {
          setPhase("camera");
          setMessage(
            "Caméra reçue par le serveur. Aucun envoi vers YouTube pour l'instant.",
          );
        }
        return;
      }
      if (peer.connectionState === "failed") break;
      await wait(1000);
    }
    throw new Error(
      "Connexion vidéo non confirmée (ICE : " +
        peer.iceConnectionState +
        "). Vérifiez le réseau puis recommencez.",
    );
  };

  const reconnect = (automatic = false) =>
    perform(async () => {
      if (!reconnectSupported || !ID.test(videoId)) return;
      if (
        !automatic &&
        !window.confirm(
          "Reconnecter la caméra sans terminer le direct YouTube ? Confirmez les autorisations de captation et de diffusion.",
        )
      )
        return;
      if (!window.isSecureContext || !navigator.mediaDevices?.getUserMedia)
        throw new Error("Caméra indisponible : ouvrez Pilotoki en HTTPS.");
      if (automatic && autoAllowed.current !== videoId) return;
      const peer = connection.current;
      if (
        peer &&
        ["new", "connecting", "connected"].includes(peer.connectionState)
      )
        throw new Error("La caméra est encore connectée ou en connexion.");
      // Obtain an authorized replacement before touching the local capture.
      // Refused requests must leave the current peer and tracks untouched.
      const access = await command(videoId, "mediamtx_reconnect");
      if (!active.current) return;
      setPhase("uncertain");
      closeCamera();
      autoAllowed.current = videoId;
      if (!automatic) autoAttempts.current = 0;
      setMessage("Reconnexion de la caméra en cours…");
      try {
        await connectCamera(access);
      } catch (reason) {
        closeCamera();
        throw reason;
      }
    });

  useEffect(() => {
    reconnectRef.current = () => reconnect(true);
  });

  useEffect(() => {
    if (!reconnectSupported || !ID.test(videoId)) return;
    const timer = window.setInterval(() => {
      if (autoAllowed.current !== videoId || lock.current || !navigator.onLine)
        return;
      const peer = connection.current;
      if (peer?.connectionState === "connected") {
        failureSince.current = 0;
        return;
      }
      if (
        peer &&
        !["failed", "disconnected", "closed"].includes(peer.connectionState)
      )
        return;
      if (!failureSince.current) failureSince.current = Date.now();
      if (Date.now() - failureSince.current < 12000) return;
      if (autoAttempts.current >= 4) {
        setError(
          "Reconnexion automatique interrompue après quatre essais. Utilisez la reconnexion manuelle.",
        );
        return;
      }
      autoAttempts.current += 1;
      failureSince.current = Date.now();
      void reconnectRef.current?.();
    }, 3000);
    return () => window.clearInterval(timer);
  }, [reconnectSupported, videoId]);

  const recoverRelay = () =>
    perform(async () => {
      if (!recoverySupported || !ID.test(videoId)) return;
      if (
        !window.confirm(
          "Relancer le relais de cette rencontre sans créer un autre direct YouTube ?",
        )
      )
        return;
      if (local.current && !landscape)
        throw new Error("Vérifiez que la caméra est en paysage.");
      const state = await command(videoId, "mediamtx_status");
      if (!state.relayFailed || !state.cameraReady)
        throw new Error("Le relais doit être en panne et la caméra prête.");
      const result = await command(videoId, "mediamtx_recover");
      if (!result.relayRunning)
        throw new Error("Redémarrage du relais non confirmé.");
      setPhase(result.broadcastLive ? "live" : "feeding");
      setMessage("Relais redémarré. Vérifiez la réception sur YouTube.");
    });

  const start = () =>
    perform(async () => {
      if (!consent || phase !== "idle" || !ID.test(videoId)) return;
      let reserved = false;
      try {
        if (!window.isSecureContext || !navigator.mediaDevices?.getUserMedia)
          throw new Error("Caméra indisponible : ouvrez Pilotoki en HTTPS.");
        setMessage("Préparation du flux YouTube…");
        const prepared = await command(videoId, "mediamtx_prepare");
        if (prepared.status !== "configured")
          throw new Error("Flux YouTube non confirmé.");
        const access = await command(videoId, "mediamtx_reserve");
        reserved = true;
        if (!active.current) return;
        await connectCamera(access);
        if (!active.current) return;
        autoAllowed.current = videoId;
        autoAttempts.current = 0;
        failureSince.current = 0;
      } catch (reason) {
        autoAllowed.current = null;
        closeCamera();
        if (reserved && active.current) {
          try {
            // No publish command was issued. The API still checks YouTube and
            // exact ownership before releasing any reservation.
            await command(videoId, "mediamtx_abort");
            setPhase("idle");
            setMessage(
              "Caméra non connectée. Régie libérée pour un nouvel essai.",
            );
          } catch {
            setPhase("uncertain");
          }
        }
        throw reason;
      }
    });

  const publish = () =>
    perform(async () => {
      if (phase === "camera") {
        if (!landscape || !orientationConfirmed)
          throw new Error(
            "Vérifiez le cadrage paysage avant de lancer le direct.",
          );
        setPhase("uncertain");
        const result = await command(videoId, "mediamtx_start", rotation);
        if (!result.relayRunning)
          throw new Error("Relais YouTube non confirmé.");
        setPhase("feeding");
      }
      setMessage("Vérification de la réception par YouTube…");
      for (let attempt = 0; attempt < 10; attempt++) {
        if (!active.current) return;
        try {
          const result = await command(videoId, "mediamtx_publish");
          if (result.status === "live") {
            setPhase("live");
            setMessage("DIRECT YOUTUBE EN COURS");
            return;
          }
        } catch (reason) {
          if (
            !(reason instanceof Error) ||
            !reason.message.includes("n'a pas encore reçu")
          )
            throw reason;
        }
        await wait(3500);
      }
      throw new Error(
        "YouTube ne confirme pas encore le direct. Vérifiez son état.",
      );
    });

  const finish = () =>
    perform(async () => {
      if (
        !window.confirm(
          "Terminer définitivement ce direct YouTube ? Cette action ne permet pas de reprendre le même direct.",
        )
      )
        return;
      autoAllowed.current = null;
      const result = await command(videoId, "mediamtx_finish");
      if (!result.completed) throw new Error("Fin du direct non confirmée.");
      closeCamera();
      setPhase("done");
      setMessage("Direct terminé. Le replay sera synchronisé par Pilotoki.");
    });

  const abort = () =>
    perform(async () => {
      autoAllowed.current = null;
      await command(videoId, "mediamtx_abort");
      closeCamera();
      setPhase("idle");
      setMessage("Réservation libérée.");
    });

  return (
    <main className="admin-page" style={{ maxWidth: 700, margin: "0 auto" }}>
      <h1>Caméra Pilotoki Live</h1>
      <p>Gardez le téléphone en paysage, alimenté et le navigateur ouvert.</p>
      {!ID.test(videoId) ? (
        <p role="alert">Sélectionnez une partie préparée.</p>
      ) : (
        <>
          <p role="status" style={{ fontWeight: 700 }}>
            {phase === "live"
              ? "Direct lancé — réception à vérifier ci-dessous"
              : phase === "feeding"
                ? "Connexion à YouTube en cours"
                : phase === "camera"
                  ? "Caméra connectée — vérifiez le cadrage"
                  : phase === "uncertain"
                    ? "État à vérifier — régie réservée ou incertaine"
                    : phase === "done"
                      ? "Direct terminé"
                      : "Prêt à connecter la caméra"}
          </p>
          <div
            style={{
              width: "100%",
              aspectRatio: "16 / 9",
              position: "relative",
              overflow: "hidden",
              background: "#111",
              borderRadius: 12,
            }}
          >
            <video
              ref={preview}
              autoPlay
              playsInline
              muted
              aria-label="Aperçu local de la caméra"
              onLoadedMetadata={updatePreviewDimensions}
              onResize={updatePreviewDimensions}
              style={{
                position: "absolute",
                top: "50%",
                left: "50%",
                width: sideways ? "56.25%" : "100%",
                height: sideways ? "177.7778%" : "100%",
                objectFit: "contain",
                transform: `translate(-50%, -50%) rotate(${rotation}deg)`,
              }}
            />
          </div>
          {capture && <p role="status">{capture}</p>}
          {wakeEnabled && (
            <p role="status">
              {wakeStatus === "active"
                ? "Maintien de l’écran allumé : actif."
                : "Maintien de l’écran non garanti : gardez le navigateur ouvert et désactivez la veille automatique du téléphone."}
            </p>
          )}
          {phase === "camera" && (
            <section aria-label="Vérification de l'orientation">
              <p>
                Vérifiez que le terrain et les joueurs sont à l'endroit dans
                l'aperçu local. Cet aperçu ne confirme pas encore le rendu
                YouTube.
              </p>
              {rotationSupported && (
                <div style={{ display: "flex", flexWrap: "wrap", gap: 8 }}>
                  {[
                    [0, "Original"],
                    [90, "Pivoter à droite"],
                    [270, "Pivoter à gauche"],
                    [180, "Retourner"],
                  ].map(([angle, label]) => (
                    <button
                      key={angle}
                      type="button"
                      disabled={busy}
                      aria-pressed={rotation === angle}
                      onClick={() => {
                        setRotation(Number(angle));
                        setOrientationConfirmed(false);
                      }}
                    >
                      {label}
                    </button>
                  ))}
                </div>
              )}
              {!landscape && (
                <p role="alert">
                  Le format de l'image n'est pas encore en paysage. Orientez le
                  téléphone ou corrigez l'image si elle est tournée.
                </p>
              )}
              <label>
                <input
                  type="checkbox"
                  checked={orientationConfirmed}
                  disabled={busy || !landscape}
                  onChange={(event) =>
                    setOrientationConfirmed(event.target.checked)
                  }
                />
                L'image est à l'endroit et en paysage.
              </label>
            </section>
          )}
          {phase === "idle" && (
            <>
              <label>
                <input
                  type="checkbox"
                  checked={consent}
                  onChange={(event) => setConsent(event.target.checked)}
                />
                Je confirme les autorisations de captation et de diffusion.
              </label>
              <button
                type="button"
                disabled={busy || !consent}
                onClick={() => void start()}
              >
                Connecter la caméra
              </button>
            </>
          )}
          {(phase === "camera" || phase === "feeding") && (
            <button
              type="button"
              disabled={
                busy ||
                (phase === "camera" && (!landscape || !orientationConfirmed))
              }
              onClick={() => void publish()}
            >
              {phase === "camera"
                ? "Lancer le direct YouTube"
                : "Vérifier le direct YouTube"}
            </button>
          )}
          {reconnectSupported &&
            ["camera", "live", "feeding", "uncertain"].includes(phase) && (
              <button
                type="button"
                disabled={busy}
                onClick={() => void reconnect()}
              >
                Reconnecter la caméra (sans terminer le direct)
              </button>
            )}
          {recoverySupported &&
            ["live", "feeding", "uncertain"].includes(phase) && (
              <button
                type="button"
                disabled={busy}
                onClick={() => void recoverRelay()}
              >
                Récupérer le relais YouTube
              </button>
            )}
          {busy && <p role="status">Commande en cours…</p>}
          {message && <p role="status">{message}</p>}
          {error && <p role="alert">{error}</p>}
          {phase !== "idle" && phase !== "done" && (
            <PilotokiLiveHealthPanel
              key={videoId}
              videoId={videoId}
              expectedLive={phase === "live" || phase === "feeding"}
              streamRef={local}
              peerRef={connection}
              read={command}
            />
          )}
          {["camera", "live", "feeding", "uncertain"].includes(phase) && (
            <section
              aria-label="Arrêt de la diffusion"
              style={{ borderTop: "1px solid currentColor", marginTop: 16 }}
            >
              <h2>Fin de la diffusion</h2>
              <p>
                Ne terminez le direct que lorsque la partie est finie. Pour
                une coupure réseau, utilisez les commandes de récupération.
              </p>
              {["live", "feeding", "uncertain"].includes(phase) && (
                <button
                  type="button"
                  disabled={busy}
                  onClick={() => void finish()}
                  style={{ border: "2px solid #b91c1c", borderRadius: 8 }}
                >
                  Terminer définitivement le direct
                </button>
              )}
              {["camera", "uncertain", "feeding"].includes(phase) && (
                <button
                  type="button"
                  disabled={busy}
                  onClick={() => void abort()}
                >
                  Libérer la régie hors direct
                </button>
              )}
            </section>
          )}
        </>
      )}
      <p>
        <Link
          to="/admin/parametres/live"
          onClick={(event) => {
            if (
              (busy || (phase !== "idle" && phase !== "done")) &&
              !window.confirm(
                "Quitter la page peut interrompre la caméra. Le direct YouTube ne sera pas terminé automatiquement. Quitter quand même ?",
              )
            )
              event.preventDefault();
          }}
        >
          Retour à Pilotoki Live
        </Link>
      </p>
    </main>
  );
}
