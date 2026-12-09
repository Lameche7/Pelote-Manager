"""Generate single-event configuration locally; never commit the runtime folder."""
import base64
import getpass
import hashlib
import json
import os
from pathlib import Path
import re
import secrets

ROOT = Path(__file__).resolve().parent
os.umask(0o077)


def write_secret(path, content):
    with path.open("x", encoding="utf-8") as file:
        file.write(content)


def main():
    runtime = ROOT / "runtime"
    if runtime.exists():
        raise SystemExit("Runtime already exists. Stop the pilot before replacing it.")
    host = input("Public DNS name (e.g. live.example.org): ").strip().lower()
    if not re.fullmatch(r"[a-z0-9](?:[a-z0-9-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)+", host):
        raise SystemExit("Invalid DNS hostname.")
    key = getpass.getpass("YouTube Studio stream key (hidden): ").strip()
    if not re.fullmatch(r"[A-Za-z0-9_-]{10,128}", key):
        raise SystemExit("Invalid stream key format.")
    password = secrets.token_urlsafe(24)
    digest = base64.b64encode(hashlib.sha256(password.encode()).digest()).decode()
    runtime.mkdir(mode=0o700)
    (ROOT / "recordings").mkdir(mode=0o700, exist_ok=True)
    config = f"""logLevel: info
authMethod: internal
authInternalUsers:
  - user: camera
    pass: {json.dumps("sha256:" + digest)}
    permissions:
      - action: publish
        path: pilot
  - user: any
    ips: ["127.0.0.1", "::1"]
    permissions:
      - action: read
        path: pilot
api: false
metrics: false
pprof: false
playback: false
rtsp: true
rtspAddress: 127.0.0.1:8554
rtspTransports: [tcp]
rtmp: false
hls: false
srt: false
webrtc: true
webrtcAddress: :8889
webrtcLocalUDPAddress: :8189
webrtcLocalTCPAddress: :8189
webrtcIPsFromInterfaces: false
webrtcAdditionalHosts: [{json.dumps(host)}]
webrtcAllowOrigins: [{json.dumps("https://" + host)}]
paths:
  pilot:
    source: publisher
    overridePublisher: false
    record: true
    recordPath: /recordings/%path/%Y-%m-%d_%H-%M-%S-%f
    recordFormat: fmp4
    recordDeleteAfter: 48h
    runOnAvailable: /bin/sh /opt/pilotoki/forward.sh
    runOnAvailableRestart: false
"""
    write_secret(runtime / "mediamtx.yml", config)
    write_secret(runtime / "youtube.key", key + "\n")
    write_secret(runtime / "domain.env", "MEDIA_HOST=" + host + "\n")
    print("Private camera address: https://" + host + "/pilot/publish")
    print("Camera username: camera")
    print("Temporary password (store privately): " + password)
    print("Start only after checking the exact YouTube event and consent.")


if __name__ == "__main__":
    main()
