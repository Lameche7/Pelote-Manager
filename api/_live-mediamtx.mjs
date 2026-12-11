// Server-only bridge to the isolated, explicitly enabled OVH media relay.
import { LiveAuthError, required } from "./_live-google-shared.mjs";
import { auditMediaAction } from "./_live-media-audit.mjs";
import { getClubVideo } from "./_live-youtube-ingest.mjs";
import {
  googleAccessToken,
  synchronizeClubVideos,
  verifiedLiveBroadcaster,
} from "./_live-youtube-broadcast.mjs";
import {
  decryptYoutubeIngest,
  loadYoutubeIngest,
} from "./_live-upstream-destination.mjs";
import {
  completeVerifiedYoutubeLive,
  publishVerifiedYoutubeLive,
} from "./_live-youtube-publish.mjs";

const ORIGIN = "https://media.pelotemanager.fr";
export const mediaActions = [
  "mediamtx_reserve",
  "mediamtx_status",
  "mediamtx_health",
  "mediamtx_reconnect",
  "mediamtx_start",
  "mediamtx_recover",
  "mediamtx_publish",
  "mediamtx_finish",
  "mediamtx_abort",
];

export async function mediaControl(
  env,
  action,
  clubId,
  videoId,
  extra = {},
  fetchImpl = fetch,
) {
  const token = required(env, "PILOTOKI_MEDIA_CONTROL_TOKEN");
  if (env.PILOTOKI_MEDIA_ENABLED !== "true" || token.length < 48)
    throw new LiveAuthError(503, "Passerelle MediaMTX non activée.");
  let response;
  try {
    response = await fetchImpl(ORIGIN + "/control", {
      method: "POST",
      headers: {
        authorization: `Bearer ${token}`,
        "content-type": "application/json",
      },
      body: JSON.stringify({ action, clubId, videoId, ...extra }),
      redirect: "error",
      cache: "no-store",
      signal: AbortSignal.timeout(12000),
    });
  } catch {
    throw new LiveAuthError(
      503,
      "Passerelle vidéo indisponible : vérifiez son état.",
    );
  }
  if (!response.ok)
    throw new LiveAuthError(
      response.status === 409 ? 409 : 503,
      response.status === 409
        ? "Passerelle occupée, caméra non prête ou régie à vérifier."
        : "La passerelle vidéo a refusé la commande.",
    );
  const data = await response.json();
  if (
    typeof data?.reserved !== "boolean" ||
    typeof data.cameraReady !== "boolean" ||
    typeof data.relayRunning !== "boolean" ||
    typeof data.relayFailed !== "boolean"
  )
    throw new LiveAuthError(503, "Réponse de la passerelle invalide.");
  const result = {
    reserved: data.reserved,
    cameraReady: data.cameraReady,
    relayRunning: data.relayRunning,
    relayFailed: data.relayFailed,
    rotationSupported: data.rotationSupported === true,
    reconnectSupported: data.reconnectSupported === true,
    recoverySupported: data.recoverySupported === true,
    rotation: [0, 90, 180, 270].includes(data.rotation) ? data.rotation : 0,
  };
  if (action === "reserve" || action === "reconnect") {
    if (
      !new RegExp(`^pilotoki-${videoId}-[a-f0-9]{16}$`).test(data.path ?? "") ||
      !/^[A-Za-z0-9_-]{43}$/.test(data.cameraToken ?? "")
    )
      throw new LiveAuthError(503, "Autorisation caméra invalide.");
    return {
      ...result,
      quality: ["720p30", "1080p30", "1080p60"].includes(data.quality)
        ? data.quality
        : "720p30",
      cameraToken: data.cameraToken,
      whipUrl: ORIGIN + "/" + data.path + "/whip",
    };
  }
  return result;
}

// Read-only provider telemetry. Return only known states; never raw provider
// error bodies, OAuth credentials, ingest addresses or stream identifiers.
export async function inspectYoutubeMediaHealth(
  token,
  videoId,
  streamId,
  fetchImpl = fetch,
) {
  const unknown = {
    youtubeBroadcast: "unknown",
    youtubeSignal: "unknown",
    youtubeHealth: "unknown",
  };
  const read = async (resource, id, part) => {
    const reply = await fetchImpl(
      "https://www.googleapis.com/youtube/v3/" +
        resource +
        "?" +
        new URLSearchParams({ part, id }),
      {
        headers: { authorization: `Bearer ${token}` },
        cache: "no-store",
        signal: AbortSignal.timeout(8000),
      },
    );
    if (!reply.ok) return null;
    const data = await reply.json();
    return data?.items?.length === 1 && data.items[0]?.id === id
      ? data.items[0]
      : null;
  };
  try {
    const broadcast = await read(
      "liveBroadcasts",
      videoId,
      "status,contentDetails",
    );
    if (broadcast?.contentDetails?.boundStreamId !== streamId) return unknown;
    const lifecycle = broadcast.status?.lifeCycleStatus;
    const youtubeBroadcast = [
      "created",
      "ready",
      "testing",
      "liveStarting",
      "live",
      "complete",
      "revoked",
    ].includes(lifecycle)
      ? lifecycle
      : "unknown";
    try {
      const stream = await read("liveStreams", streamId, "status");
      const signal = stream?.status?.streamStatus;
      const health = stream?.status?.healthStatus?.status;
      return {
        youtubeBroadcast,
        youtubeSignal: ["active", "inactive", "ready", "error"].includes(signal)
          ? signal
          : "unknown",
        youtubeHealth: ["good", "ok", "bad", "noData"].includes(health)
          ? health
          : "unknown",
      };
    } catch {
      return { ...unknown, youtubeBroadcast };
    }
  } catch {
    return unknown;
  }
}

export async function handleMediaAction(request, env, fetchImpl = fetch) {
  if (env.PILOTOKI_MEDIA_ENABLED !== "true")
    throw new LiveAuthError(503, "Passerelle MediaMTX non activée.");
  const { clubId, channelId, canConnectGoogle, delegated, userId } =
    await verifiedLiveBroadcaster(request, env, fetchImpl);
  if (
    (!canConnectGoogle && !delegated) ||
    env.PILOTOKI_MEDIA_PILOT_CLUB_ID !== clubId
  )
    throw new LiveAuthError(403, "Passerelle réservée au club pilote.");
  const action = request.body?.action;
  if (!mediaActions.includes(action))
    throw new LiveAuthError(400, "Commande vidéo inconnue.");
  if (
    !["mediamtx_status", "mediamtx_health"].includes(action) &&
    request.body?.confirmed !== true
  )
    throw new LiveAuthError(400, "Confirmation explicite requise.");
  const video = await getClubVideo(
    env,
    clubId,
    request.body?.videoId,
    fetchImpl,
    true,
  );
  if (delegated && !video.source_id)
    throw new LiveAuthError(
      403,
      "Seules les parties du calendrier sont autorisées.",
    );
  return auditMediaAction(
    { action, clubId, videoId: video.id, userId, delegated },
    () =>
      executeMediaAction(request, env, fetchImpl, {
        action,
        clubId,
        channelId,
        video,
      }),
  );
}

async function executeMediaAction(
  request,
  env,
  fetchImpl,
  { action, clubId, channelId, video },
) {
  const control = (command, extra = {}) =>
    mediaControl(env, command, clubId, video.id, extra, fetchImpl);
  if (action === "mediamtx_status") return control("status");
  if (action === "mediamtx_health") {
    const unknown = {
      youtubeBroadcast: "unknown",
      youtubeSignal: "unknown",
      youtubeHealth: "unknown",
    };
    // Report OVH unavailability independently, never mistake it for a
    // stopped camera or relay. Avoid provider calls without a reservation.
    const state = await control("status");
    if (!state.reserved) return { ...state, ...unknown };
    try {
      const ingest = await loadYoutubeIngest(env, video.id, fetchImpl);
      const token = await googleAccessToken(env, channelId, fetchImpl);
      return {
        ...state,
        ...(await inspectYoutubeMediaHealth(
          token,
          video.youtube_video_id,
          ingest.youtube_stream_id,
          fetchImpl,
        )),
      };
    } catch {
      return { ...state, ...unknown };
    }
  }
  if (action === "mediamtx_reserve") {
    if (video.status !== "scheduled")
      throw new LiveAuthError(409, "Ce direct est déjà en cours.");
    await loadYoutubeIngest(env, video.id, fetchImpl);
    return control("reserve");
  }
  const state = await control("status");
  if (!state.reserved)
    throw new LiveAuthError(
      409,
      "Cette rencontre ne possède pas la passerelle.",
    );
  const ingest = await loadYoutubeIngest(env, video.id, fetchImpl);
  if (action === "mediamtx_reconnect") {
    if (!state.reconnectSupported || state.cameraReady)
      throw new LiveAuthError(
        409,
        "La régie ne permet pas la reconnexion ou une caméra est encore active.",
      );
    const token = await googleAccessToken(env, channelId, fetchImpl);
    const reply = await fetchImpl(
      "https://www.googleapis.com/youtube/v3/liveBroadcasts?" +
        new URLSearchParams({
          part: "status,contentDetails",
          id: video.youtube_video_id,
        }),
      {
        headers: { authorization: `Bearer ${token}` },
        cache: "no-store",
        signal: AbortSignal.timeout(12000),
      },
    );
    const data = reply.ok ? await reply.json() : null;
    const item = data?.items?.length === 1 ? data.items[0] : null;
    if (
      item?.id !== video.youtube_video_id ||
      item?.contentDetails?.boundStreamId !== ingest.youtube_stream_id ||
      !["ready", "testing", "live"].includes(item?.status?.lifeCycleStatus)
    )
      throw new LiveAuthError(409, "Direct YouTube non récupérable.");
    return {
      ...(await control("reconnect")),
      broadcastLive: item.status.lifeCycleStatus === "live",
    };
  }
  if (action === "mediamtx_start" || action === "mediamtx_recover") {
    const recovering = action === "mediamtx_recover";
    const rotation = recovering
      ? state.rotation
      : (request.body?.rotation ?? 0);
    if (recovering && (!state.recoverySupported || !state.relayFailed))
      throw new LiveAuthError(409, "Aucun relais en panne à récupérer.");
    if (![0, 90, 180, 270].includes(rotation))
      throw new LiveAuthError(400, "Orientation caméra invalide.");
    if (rotation !== 0 && !state.rotationSupported)
      throw new LiveAuthError(
        409,
        "La régie ne prend pas en charge la rotation.",
      );
    if ((!recovering && video.status !== "scheduled") || !state.cameraReady)
      throw new LiveAuthError(409, "Caméra non prête ou direct déjà publié.");
    // Refuse to send any media if the exact stream binding changed, or is active
    // elsewhere. YouTube auto-start may be enabled: this command is explicit.
    const token = await googleAccessToken(env, channelId, fetchImpl);
    const query = new URLSearchParams({
      part: "status,contentDetails",
      id: video.youtube_video_id,
    });
    const reply = await fetchImpl(
      "https://www.googleapis.com/youtube/v3/liveBroadcasts?" + query,
      {
        headers: { authorization: `Bearer ${token}` },
        cache: "no-store",
        signal: AbortSignal.timeout(12000),
      },
    );
    const data = reply.ok ? await reply.json() : null;
    const item = data?.items?.length === 1 ? data.items[0] : null;
    const allowedStates = recovering
      ? ["ready", "testing", "live"]
      : ["ready", "testing"];
    if (
      item?.id !== video.youtube_video_id ||
      item?.contentDetails?.boundStreamId !== ingest.youtube_stream_id ||
      !allowedStates.includes(item?.status?.lifeCycleStatus) ||
      !["public", "unlisted"].includes(item?.status?.privacyStatus)
    )
      throw new LiveAuthError(409, "Liaison YouTube non vérifiable.");
    if (!state.relayRunning) {
      const stream = await fetchImpl(
        "https://www.googleapis.com/youtube/v3/liveStreams?" +
          new URLSearchParams({ part: "status", id: ingest.youtube_stream_id }),
        {
          headers: { authorization: `Bearer ${token}` },
          cache: "no-store",
          signal: AbortSignal.timeout(12000),
        },
      );
      const value = stream.ok ? await stream.json() : null;
      const exact = value?.items?.length === 1 ? value.items[0] : null;
      if (
        exact?.id !== ingest.youtube_stream_id ||
        !["ready", "inactive"].includes(exact?.status?.streamStatus)
      )
        throw new LiveAuthError(
          409,
          "Flux YouTube déjà actif ou non vérifiable.",
        );
    }
    const result = await control(recovering ? "recover" : "start", {
      destination: decryptYoutubeIngest(env, ingest),
      rotation,
    });
    return recovering
      ? { ...result, broadcastLive: item.status.lifeCycleStatus === "live" }
      : result;
  }
  const token = await googleAccessToken(env, channelId, fetchImpl);
  if (action === "mediamtx_abort") {
    const reply = await fetchImpl(
      "https://www.googleapis.com/youtube/v3/liveBroadcasts?" +
        new URLSearchParams({
          part: "status,contentDetails",
          id: video.youtube_video_id,
        }),
      {
        headers: { authorization: `Bearer ${token}` },
        cache: "no-store",
        signal: AbortSignal.timeout(12000),
      },
    );
    const data = reply.ok ? await reply.json() : null;
    const item = data?.items?.length === 1 ? data.items[0] : null;
    if (
      item?.id !== video.youtube_video_id ||
      item?.contentDetails?.boundStreamId !== ingest.youtube_stream_id ||
      !["ready", "testing", "complete"].includes(
        item?.status?.lifeCycleStatus,
      ) ||
      state.relayRunning
    )
      throw new LiveAuthError(
        409,
        "Vérifiez ou terminez d'abord le direct YouTube.",
      );
    return control("release");
  }
  if (action === "mediamtx_publish") {
    if (!state.relayRunning)
      throw new LiveAuthError(409, "Le relais vidéo n'est pas actif.");
    const result = await publishVerifiedYoutubeLive(
      token,
      video.youtube_video_id,
      ingest.youtube_stream_id,
      fetchImpl,
    );
    try {
      await synchronizeClubVideos(env, clubId, channelId, fetchImpl);
    } catch {
      /* catalogue later */
    }
    return result;
  }
  await completeVerifiedYoutubeLive(
    token,
    video.youtube_video_id,
    ingest.youtube_stream_id,
    fetchImpl,
  );
  await control("release");
  try {
    await synchronizeClubVideos(env, clubId, channelId, fetchImpl);
  } catch {
    /* catalogue later */
  }
  return { completed: true };
}
