import { useEffect, useState } from "react";
import {
  measureVideo,
  type CameraMetrics,
  type VideoSample,
} from "./liveCameraMetrics";

type Health = {
  reserved?: boolean;
  cameraReady?: boolean;
  relayRunning?: boolean;
  relayFailed?: boolean;
  youtubeBroadcast?: string;
  youtubeSignal?: string;
  youtubeHealth?: string;
};

type LocalHealth = {
  camera: string;
  microphone: string;
  network: string;
  metrics: CameraMetrics | null;
};

const emptyLocal: LocalHealth = {
  camera: "Non vérifiée",
  microphone: "Non vérifié",
  network: "Non vérifié",
  metrics: null,
};

function trackState(track: MediaStreamTrack | undefined) {
  if (!track) return "Absente";
  if (track.readyState !== "live") return "Arrêtée";
  return track.enabled && !track.muted ? "Active" : "Interrompue";
}

function pollVisible(task: () => Promise<void>, delay: number) {
  let stopped = false;
  let timer: number | undefined;
  const tick = async () => {
    if (stopped) return;
    try {
      if (document.visibilityState === "visible") await task();
    } finally {
      if (!stopped) timer = window.setTimeout(tick, delay);
    }
  };
  void tick();
  return () => {
    stopped = true;
    window.clearTimeout(timer);
  };
}

export function PilotokiLiveHealthPanel({
  videoId,
  expectedLive,
  streamRef,
  peerRef,
  read,
}: {
  videoId: string;
  expectedLive: boolean;
  streamRef: { current: MediaStream | null };
  peerRef: { current: RTCPeerConnection | null };
  read: (id: string, action: string) => Promise<Health>;
}) {
  const [local, setLocal] = useState<LocalHealth>(emptyLocal);
  const [ovh, setOvh] = useState<Health | null>(null);
  const [youtube, setYoutube] = useState<Health | null>(null);

  useEffect(() => {
    let cancelled = false;
    let previous: VideoSample | undefined;
    let previousPeer: RTCPeerConnection | null = null;
    const stop = pollVisible(async () => {
      const stream = streamRef.current;
      const peer = peerRef.current;
      let metrics: CameraMetrics | null = null;
      if (peer !== previousPeer) previous = undefined;
      previousPeer = peer;
      if (peer?.connectionState === "connected") {
        try {
          const stats = await peer.getStats();
          let sample: VideoSample | undefined;
          stats.forEach((value) => {
            if (
              value.type === "outbound-rtp" &&
              (value.kind ?? value.mediaType) === "video" &&
              typeof value.framesEncoded === "number" &&
              (!sample || value.framesEncoded > (sample.framesEncoded ?? 0))
            )
              sample = value as VideoSample;
          });
          if (sample) {
            metrics = measureVideo(sample, previous);
            previous = sample;
          } else previous = undefined;
        } catch {
          previous = undefined;
        }
      } else previous = undefined;
      if (
        !cancelled &&
        peerRef.current === peer &&
        streamRef.current === stream
      )
        setLocal({
          camera: trackState(stream?.getVideoTracks()[0]),
          microphone: trackState(stream?.getAudioTracks()[0]),
          network: !navigator.onLine
            ? "Hors ligne"
            : peer?.connectionState === "connected"
              ? "WebRTC connecté"
              : peer?.connectionState === "connecting"
                ? "Connexion en cours"
                : "WebRTC non connecté",
          metrics,
        });
    }, 3000);
    return () => {
      cancelled = true;
      stop();
    };
  }, [videoId, peerRef, streamRef]);

  useEffect(() => {
    let cancelled = false;
    setOvh(null);
    const stop = pollVisible(async () => {
      try {
        const state = await read(videoId, "mediamtx_status");
        if (!cancelled) setOvh(state);
      } catch {
        if (!cancelled) setOvh(null);
      }
    }, 10000);
    return () => {
      cancelled = true;
      stop();
    };
  }, [videoId, read]);

  useEffect(() => {
    let cancelled = false;
    setYoutube(null);
    const stop = pollVisible(async () => {
      try {
        const state = await read(videoId, "mediamtx_health");
        if (!cancelled) setYoutube(state);
      } catch {
        if (!cancelled) setYoutube(null);
      }
    }, 30000);
    return () => {
      cancelled = true;
      stop();
    };
  }, [videoId, read]);

  const signal = youtube?.youtubeSignal;
  const lifecycle = youtube?.youtubeBroadcast;
  const broadcasting = expectedLive || lifecycle === "live";
  const alert = ovh?.relayFailed
    ? "Relais FFmpeg arrêté. Vérifiez la caméra puis récupérez le relais."
    : broadcasting && ovh?.cameraReady === false
      ? "Le serveur OVH ne reçoit plus la caméra."
      : broadcasting && (signal === "inactive" || signal === "error")
        ? "YouTube ne reçoit pas de signal actif."
        : broadcasting && youtube?.youtubeHealth === "bad"
          ? "YouTube signale une qualité dégradée."
          : "";
  const metrics = local.metrics;
  const rows = [
    ["Caméra (piste locale)", local.camera],
    ["Microphone (piste locale)", local.microphone],
    ["Réseau", local.network],
    [
      "Serveur OVH",
      !ovh
        ? "État non vérifié"
        : !ovh.reserved
          ? "Non réservé"
          : ovh.cameraReady
            ? "Caméra reçue"
            : "En attente de caméra",
    ],
    [
      "Relais FFmpeg",
      !ovh
        ? "État non vérifié"
        : ovh.relayRunning
          ? "Processus actif"
          : ovh.relayFailed
            ? "Arrêté"
            : "En attente",
    ],
    [
      "Signal YouTube",
      signal === "active"
        ? "Reçu"
        : signal === "inactive" || signal === "error"
          ? "Interrompu"
          : signal === "ready"
            ? "En attente"
            : "Non vérifié",
    ],
    [
      "Qualité YouTube",
      youtube?.youtubeHealth === "good"
        ? "Bonne"
        : youtube?.youtubeHealth === "ok"
          ? "Acceptable"
          : youtube?.youtubeHealth === "bad"
            ? "Dégradée"
            : "Non vérifiée",
    ],
    [
      "Vidéo YouTube",
      lifecycle === "live"
        ? "En direct"
        : lifecycle === "complete"
          ? "Terminée"
          : lifecycle === "ready" || lifecycle === "testing"
            ? "En préparation"
            : "Non confirmée",
    ],
  ];

  return (
    <section
      aria-label="Surveillance de la diffusion"
      style={{
        border: "1px solid currentColor",
        borderRadius: 12,
        padding: 12,
      }}
    >
      <h2>État de la diffusion</h2>
      <dl>
        {rows.map(([name, value]) => (
          <div
            key={name}
            style={{
              display: "flex",
              justifyContent: "space-between",
              gap: 12,
            }}
          >
            <dt>{name}</dt>
            <dd>{value}</dd>
          </div>
        ))}
      </dl>
      {alert && <p role="alert">{alert}</p>}
      <p>
        <strong>Vidéo réellement envoyée par le téléphone</strong>
      </p>
      <p>
        {metrics?.width && metrics.height
          ? `${metrics.width} × ${metrics.height}`
          : "Résolution non mesurée"}
        {" · "}
        {metrics?.fps != null
          ? `${Math.round(metrics.fps)} i/s`
          : "FPS non mesurés"}
        {" · "}
        {metrics?.mbps != null
          ? `${metrics.mbps.toFixed(1)} Mb/s`
          : "Débit non mesuré"}
      </p>
      <small>
        Mesures téléphone toutes les 3 s, OVH toutes les 10 s et YouTube toutes
        les 30 s environ, lorsque la page est visible. Ces mesures ne
        garantissent pas la lecture chez les spectateurs.
      </small>
    </section>
  );
}
