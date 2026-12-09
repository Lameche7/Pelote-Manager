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
