# Pilotoki Live — isolated MediaMTX pilot

**Not production-ready.** One phone, one explicitly prepared YouTube event at a time. No changes to Pilotoki or Supabase. No LiveKit usage. The browser camera is the built-in MediaMTX HTTPS publisher; this is not yet the integrated Pilotoki camera UI.

## Prerequisites

- A Linux VPS with public IP, Docker Engine and Compose v2, Python 3, and a DNS A record such as media.pelotemanager.fr pointing to the VPS.
- Allow TCP 80/443 and TCP/UDP 8189 at the cloud and host firewall; restrict SSH to trusted access. Do not expose RTSP, control API or playback. HTTPS must be trusted by the phone. Docker-published ports must also be restricted at the cloud firewall.
- A YouTube live event prepared on the existing Pilotoki channel, initially **unlisted**, with the correct stream key copied privately from YouTube Studio. Confirm filming and publication permissions, especially for youth finals.
- A test on the actual phone, mobile network and venue Wi-Fi. 720p30, 4 Mbit/s target, with sound; check available CPU and bandwidth. This is a conservative test profile, not a capacity guarantee.

## Start

From this directory on the VPS:

```sh
python3 configure.py
docker compose pull
docker compose config --quiet
docker compose up -d
docker compose ps
```

Open the private camera URL printed by the script on the phone and enter the generated temporary camera credentials. Select the rear camera, landscape orientation, microphone and 720p30 where offered. Keep the phone powered, the screen awake and the browser in the foreground. Start the publisher only after confirming the bound YouTube event. The relay starts when the media path becomes available. **Check the exact YouTube event's ingest preview and public/unlisted playback before declaring a live successful.** Pilotoki may synchronize the event through its existing YouTube catalogue after it really becomes live; this needs a real end-to-end test.

## End and repeat

Finish the exact event in YouTube Studio, stop the camera, and stop the pilot (`docker compose down`). Verify that YouTube completes the video and the replay appears in Pilotoki. Retain the private recordings only as needed and with the required permissions (automatic expiration 48h while the server is running; review files manually after shutdown). They may require remuxing.

For a new event, while stopped, remove or securely archive the private runtime directory outside the repository, then run configure.py again with the **new event's** key. Do not share the stream key or camera password in chat, git, screenshots, command history or public URLs. Revoke temporary credentials by stopping the container and regenerating the configuration. The server does not auto-retry a failed relay. If it fails, verify YouTube status before restarting.

## Acceptance checklist before Saturday

- HTTPS certificate works on Samsung Chrome; rear camera and sound accepted.
- Unauthenticated publishing is refused; another publisher cannot replace the first.
- At least 45–60 minutes of unlisted continuous video on the actual network, with acceptable ball visibility, no encoding backlog or overheating.
- YouTube ingest and independent spectator playback verified, then completion, replay and Pilotoki catalogue checked.
- Second distinct match tested without reuse of previous event credentials.
- Loss of Wi-Fi/mobile data and camera stop tested; private backup checked. No automatic public launch on an unverified event.

The final integrated multiclub implementation will need per-match short-lived publish authorization, server-only destination control, health monitoring and explicit finish/reconnect handling. Do not expose this single-path pilot as a permanent club service.

References: https://mediamtx.org/docs/publish/web-browsers ; https://mediamtx.org/docs/features/authentication ; https://mediamtx.org/docs/features/hooks ; https://mediamtx.org/docs/forward/ffmpeg ; https://support.google.com/youtube/answer/2853702 .

## Integrated relay: Full HD quality

The original 720p30 / 4 Mbps profile remains the default. The integrated
controller selects one allowlisted profile using the server-only
`PILOTOKI_VIDEO_QUALITY` environment variable. The browser requests the
matching capture settings (ideal, not guaranteed) after receiving its
authorized reservation; older controllers keep the 720p30 default.
The screen reports negotiated capture dimensions/FPS, not measured network
quality. A 60 FPS output does not create genuine new frames if capture is 30 FPS.

| Profile | Output H.264 bitrate | Browser bitrate ceiling |
| ------- | -------------------: | ----------------------: |
| 720p30  |               4 Mbps |                  4 Mbps |
| 1080p30 |              14 Mbps |                 10 Mbps |
| 1080p60 |              17 Mbps |                 12 Mbps |

Before enabling Full HD, test server CPU headroom on an idle relay, using
synthetic video and no YouTube credentials:

```sh
sudo docker compose -p pilotoki-media-next -f integrated.compose.yaml exec -T controller \
  ffmpeg -hide_banner -f lavfi -i testsrc2=size=1920x1080:rate=60 \
  -t 20 -c:v libx264 -preset veryfast -pix_fmt yuv420p \
  -b:v 17000k -maxrate 17000k -bufsize 34000k -g 120 \
  -keyint_min 120 -sc_threshold 0 -f null -
```

Check speed comfortably above 1x (aim for at least 1.5x in this synthetic
test); it is only a preliminary CPU benchmark, not an end-to-end guarantee.
Test real capture with sound and motion for at least 15–20 minutes, including
the phone's sustained upload, heat and dropped frames. Allow ample network
headroom over the target upload ceiling. The 1080p60 encoder may duplicate
frames when the source provides fewer than 60 FPS.

**Only while no live or reserved session exists**, update the integrated
directory from the reviewed release (preserve runtime/control_token and all
private configuration). Set or update the single `PILOTOKI_VIDEO_QUALITY`
entry in the integrated directory's existing Compose `.env` file to
`1080p60`, then recreate only the controller:

```sh
sudo docker compose -p pilotoki-media-next -f integrated.compose.yaml config --quiet
sudo docker compose -p pilotoki-media-next -f integrated.compose.yaml up -d --no-deps --build controller
```

Deploy the matching web app first or alongside the controller. An older web
app would still request 720p30 capture. To revert, change the same setting to
`1080p30` or `720p30` and recreate only the idle controller. Never restart
during a broadcast. This change does not add automatic reconnection.
