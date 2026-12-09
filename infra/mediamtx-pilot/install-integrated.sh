#!/usr/bin/env bash
# Run only on the OVH test server, after the manual broadcast has ended.
set -Eeuo pipefail
cd "$(dirname "$0")"
umask 077
OLD="$HOME/pilotoki-media"
NEW="$(pwd)"
if [[ "$NEW" == "$OLD" || ! -f "$OLD/compose.yaml" ]]; then
  echo "Use a separate directory; original manual configuration required."
  exit 1
fi
old() { sudo docker compose --project-directory "$OLD" -f "$OLD/compose.yaml" "$@"; }
new() { sudo docker compose -p pilotoki-media-next -f "$NEW/integrated.compose.yaml" "$@"; }
printf '%s\n' "No YouTube broadcast or camera test may be running."
read -r -p "Type INSTALL to confirm the manual pilot is idle: " answer
[[ "$answer" == INSTALL ]] || exit 1
sudo -v
mkdir -p runtime
if [[ ! -s runtime/control_token ]]; then
  openssl rand -hex 32 > runtime/control_token
fi
chmod 700 runtime
sudo chown 0:0 runtime/control_token
sudo chmod 600 runtime/control_token
new config --quiet
new build controller
# Validate the actual server config before taking down the working fallback.
sudo docker run --rm -v "$NEW/integrated.mediamtx.yml:/mediamtx.yml:ro" bluenviron/mediamtx:1.22.1-ffmpeg --validate-conf=/mediamtx.yml
# No secrets or real YouTube output are used during the deployment smoke check.
rollback() {
  trap - ERR
  echo "Integrated launch failed. Restoring manual pilot."
  new down || true
  old up -d
}
old down
trap rollback ERR
new up -d
ready=0
for attempt in $(seq 1 30); do
  code=$(curl -sS --max-time 5 -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' --data '{}' https://media.pelotemanager.fr/control || true)
  if [[ "$code" == "403" ]]; then
    ready=1
    break
  fi
  sleep 2
done
if [[ "$ready" != 1 ]]; then
  rollback
  exit 1
fi
trap - ERR
new ps
echo "Integrated relay responding over HTTPS; unauthorized control refused."
echo "Control token stored in runtime/control_token (root-owned). Never paste it into chat."
echo "Manual fallback remains at ~/pilotoki-media (stopped)."
echo "To roll back: stop the integrated project, then start the original project."
