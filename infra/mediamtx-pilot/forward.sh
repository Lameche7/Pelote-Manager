#!/bin/sh
# YouTube ingest secret is mounted locally, never passed to the browser.
set -eu
[ "${MTX_PATH:-}" = pilot ] || exit 1
IFS= read -r key < /run/secrets/youtube_key
case "$key" in
  ''|*[!A-Za-z0-9_-]*) exit 1 ;;
esac
# Keep provider URLs out of logs. No automatic retry to a possibly wrong event.
echo "Pilotoki pilot: starting YouTube relay"
exec ffmpeg -hide_banner -nostdin -loglevel quiet \
  -rtsp_transport tcp -i rtsp://127.0.0.1:8554/pilot \
  -map 0:v:0 -map '0:a:0?' \
  -vf 'scale=1280:720:force_original_aspect_ratio=decrease,pad=1280:720:(ow-iw)/2:(oh-ih)/2,setsar=1' \
  -r 30 -c:v libx264 -preset veryfast -pix_fmt yuv420p \
  -b:v 4000k -maxrate 4000k -bufsize 8000k -g 60 -keyint_min 60 -sc_threshold 0 \
  -c:a aac -b:a 128k -ar 48000 -ac 2 \
  -f flv -tls_verify 1 "rtmps://a.rtmps.youtube.com:443/live2/$key"
