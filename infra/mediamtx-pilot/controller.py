"""Single-camera Pilotoki relay. Private control plane, no shell execution."""
import hmac
import hashlib
import json
import os
import re
import secrets
import subprocess
import threading
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

UUID = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
DEST = re.compile(r"rtmps://[ab]\.rtmps\.youtube\.com(?::443)?/live2/[A-Za-z0-9_-]{1,200}")
MAX_DURATION = 4 * 60 * 60
VIDEO_PROFILES = {
    "720p30": (1280, 720, 30, 4000),
    "1080p30": (1920, 1080, 30, 14000),
    "1080p60": (1920, 1080, 60, 17000),
}
ROTATION_FILTERS = {0: "", 90: "transpose=clock,", 180: "hflip,vflip,", 270: "transpose=cclock,"}
VIDEO_QUALITY = os.environ.get("PILOTOKI_VIDEO_QUALITY", "720p30")
if VIDEO_QUALITY not in VIDEO_PROFILES:
    raise ValueError("Invalid PILOTOKI_VIDEO_QUALITY")
CONTROL_TOKEN = Path("/run/secrets/control_token").read_text().strip() if __name__ == "__main__" else ""
LOCK = threading.RLock()
SESSION = None


def equal(left, right):
    return isinstance(left, str) and isinstance(right, str) and hmac.compare_digest(left, right)


def path_for(video):
    if not isinstance(video, str) or not UUID.fullmatch(video):
        raise ValueError("invalid video")
    return "pilotoki-" + video


def expired(session, now):
    return now >= session["deadline"]


def authorize(data, session, now):
    if not session or expired(session, now):
        return False
    if data.get("path") != session["path"]:
        return False
    if data.get("action") == "read":
        return data.get("protocol") == "rtsp" and data.get("ip") in ("127.0.0.1", "::1")
    if data.get("action") != "publish" or data.get("protocol") != "webrtc":
        return False
    token = data.get("token") or data.get("password")
    if not equal(token, session["token"]):
        return False
    return True


def ffmpeg_args(path, destination, quality=None, rotation=0):
    if type(rotation) is not int or rotation not in ROTATION_FILTERS:
        raise ValueError("invalid camera rotation")
    width, height, fps, bitrate = VIDEO_PROFILES[quality or VIDEO_QUALITY]
    if not re.fullmatch(r"pilotoki-" + UUID.pattern + r"-[a-f0-9]{16}", path) or not DEST.fullmatch(destination):
        raise ValueError("invalid relay target")
    return [
        "ffmpeg", "-hide_banner", "-nostdin", "-loglevel", "quiet",
        "-rtsp_transport", "tcp", "-i", "rtsp://127.0.0.1:8554/" + path,
        "-t", str(MAX_DURATION), "-map", "0:v:0", "-map", "0:a:0",
        "-vf", f"{ROTATION_FILTERS[rotation]}scale={width}:{height}:force_original_aspect_ratio=decrease,pad={width}:{height}:(ow-iw)/2:(oh-ih)/2,setsar=1,fps={fps}",
        "-c:v", "libx264", "-preset", "veryfast", "-pix_fmt", "yuv420p",
        "-b:v", f"{bitrate}k", "-maxrate", f"{bitrate}k", "-bufsize", f"{2 * bitrate}k",
        "-g", str(2 * fps), "-keyint_min", str(2 * fps), "-sc_threshold", "0",
        "-c:a", "aac", "-b:a", "128k", "-ar", "48000", "-ac", "2",
        "-f", "flv", "-tls_verify", "1", destination,
    ]


def read_path(path):
    try:
        with urllib.request.urlopen("http://127.0.0.1:9997/v3/paths/get/" + path, timeout=3) as reply:
            return json.load(reply)
    except urllib.error.HTTPError as error:
        if error.code == 404:
            return {}
        raise


def camera_ready(path):
    try:
        data = read_path(path)
        return data.get("online") is True and data.get("available") is True
    except (OSError, ValueError):
        return False


def disconnect_camera(path):
    # The control API is bound to the shared container loopback only.
    data = read_path(path)
    source = data.get("source") or {}
    if source.get("type") == "webRTCSession":
        session_id = source.get("id")
        if not isinstance(session_id, str) or not UUID.fullmatch(session_id):
            raise ValueError("invalid session identity")
        request = urllib.request.Request(
            "http://127.0.0.1:9997/v3/webrtcsessions/kick/" + session_id,
            method="POST",
        )
        try:
            with urllib.request.urlopen(request, timeout=3):
                pass
        except urllib.error.HTTPError as error:
            if error.code != 404:
                raise


def report_process_exit(session):
    process = session.get("process")
    if process is None or session.get("exit_reported"):
        return
    code = process.poll()
    if code is None:
        return
    session["exit_reported"] = True
    # FFmpeg argv, stderr and destination may contain the YouTube stream key.
    # Record only the numeric exit code and the known reservation identifiers.
    try:
        print(json.dumps({
            "event": "pilotoki_relay_exit",
            "timestamp": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
            "clubId": session["club"],
            "videoId": session["video"],
            "exitCode": code,
            "reason": "requested_stop" if session.get("stop_requested") else "unexpected_exit",
        }), flush=True)
    except OSError:
        pass


def expire_loop():
    while True:
        time.sleep(5)
        with LOCK:
            if SESSION:
                report_process_exit(SESSION)
            if SESSION and expired(SESSION, time.time()):
                stop_process(SESSION)
                try:
                    disconnect_camera(SESSION["path"])
                except (OSError, ValueError):
                    # Fail closed for new publishers, retry cleanup on next tick.
                    pass


def stop_process(session):
    process = session.get("process")
    if process and process.poll() is None:
        session["stop_requested"] = True
        process.terminate()
        try:
            process.wait(timeout=3)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait(timeout=3)
    report_process_exit(session)


def status(session):
    report_process_exit(session)
    process = session.get("process")
    return {
        "reserved": True,
        "quality": VIDEO_QUALITY,
        "rotationSupported": True,
        "reconnectSupported": True,
        "recoverySupported": True,
        "rotation": session.get("rotation", 0),
        "cameraReady": not expired(session, time.time()) and camera_ready(session["path"]),
        "relayRunning": process is not None and process.poll() is None,
        "relayFailed": process is not None and process.poll() is not None,
    }


def control(data):
    global SESSION
    action = data.get("action")
    video = data.get("videoId")
    club = data.get("clubId")
    path = path_for(video)
    if not isinstance(club, str) or not UUID.fullmatch(club):
        return 400, {"error": "invalid club"}
    with LOCK:
        now = time.time()
        if SESSION and expired(SESSION, now):
            stop_process(SESSION)
            # Do not silently rotate to another event after expiration.
            if action not in ("release", "status"):
                return 409, {"error": "expired reservation; finish or release first"}
        if SESSION and (SESSION["video"] != video or SESSION["club"] != club):
            return 409, {"error": "another event holds relay"}
        if action == "reserve":
            if SESSION is None:
                SESSION = {
                    "video": video, "club": club, "path": path + "-" + secrets.token_hex(8),
                    "token": secrets.token_urlsafe(32),
                    "deadline": now + MAX_DURATION, "process": None,
                }
            return 200, {**status(SESSION), "path": SESSION["path"], "cameraToken": SESSION["token"]}
        if SESSION is None:
            if action == "status" or action == "release":
                return 200, {"reserved": False, "cameraReady": False, "relayRunning": False, "relayFailed": False}
            return 409, {"error": "reserve first"}
        if action == "status":
            return 200, status(SESSION)
        if action == "reconnect":
            # Never evict an active (or negotiating) publisher. A failed API
            # lookup must propagate, not be interpreted as a missing camera.
            camera = read_path(SESSION["path"])
            if camera.get("source") or camera.get("online") or camera.get("available"):
                return 409, {"error": "camera still attached"}
            # Keep the exact reservation, path, deadline, rotation and relay.
            # Revoke the old camera grant before issuing a new one.
            SESSION["token"] = secrets.token_urlsafe(32)
            return 200, {**status(SESSION), "path": SESSION["path"], "cameraToken": SESSION["token"]}
        if action == "recover":
            previous = SESSION["process"]
            if previous is None or previous.poll() is None:
                return 409, {"error": "no failed relay to recover"}
            if not camera_ready(SESSION["path"]):
                return 409, {"error": "camera not ready"}
            destination = data.get("destination")
            if not isinstance(destination, str) or not DEST.fullmatch(destination):
                return 400, {"error": "invalid destination"}
            digest = hashlib.sha256(destination.encode()).hexdigest()
            if not equal(digest, SESSION.get("destination_digest")):
                return 409, {"error": "relay destination changed"}
            if now - SESSION.get("last_recovery", 0) < 10:
                return 409, {"error": "recovery cooldown"}
            SESSION["last_recovery"] = now
            report_process_exit(SESSION)
            SESSION["process"] = subprocess.Popen(
                ffmpeg_args(SESSION["path"], destination, rotation=SESSION["rotation"]),
                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            )
            SESSION["exit_reported"] = False
            SESSION["stop_requested"] = False
            return 200, status(SESSION)
        if action == "start":
            rotation = data.get("rotation", 0)
            if type(rotation) is not int or rotation not in ROTATION_FILTERS:
                return 400, {"error": "invalid rotation"}
            path = SESSION["path"]
            if not camera_ready(path):
                return 409, {"error": "camera not ready"}
            previous = SESSION["process"]
            if previous is not None:
                if previous.poll() is None:
                    if rotation != SESSION.get("rotation", 0):
                        return 409, {"error": "rotation fixed during relay"}
                    return 200, status(SESSION)
                return 409, {"error": "relay exited; inspect before retry"}
            destination = data.get("destination")
            if not isinstance(destination, str) or not DEST.fullmatch(destination):
                return 400, {"error": "invalid destination"}
            SESSION["process"] = subprocess.Popen(
                ffmpeg_args(path, destination, rotation=rotation),
                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            )
            SESSION["rotation"] = rotation
            SESSION["destination_digest"] = hashlib.sha256(destination.encode()).hexdigest()
            return 200, status(SESSION)
        if action == "release":
            stop_process(SESSION)
            # Reject further auth while disconnecting the existing publisher.
            SESSION["deadline"] = now
            disconnect_camera(SESSION["path"])
            SESSION = None
            return 200, {"reserved": False, "cameraReady": False, "relayRunning": False, "relayFailed": False}
        return 400, {"error": "invalid action"}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        # Never log headers, bodies, query strings, tokens or ingest URLs.
        return

    def reply(self, status_code, data):
        body = json.dumps(data).encode()
        self.send_response(status_code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        try:
            if self.path not in ("/auth", "/control"):
                return self.reply(404, {})
            if self.path == "/auth" and self.client_address[0] != "127.0.0.1":
                return self.reply(403, {})
            if self.path == "/control" and not equal(self.headers.get("Authorization"), "Bearer " + CONTROL_TOKEN):
                return self.reply(403, {})
            length = int(self.headers.get("Content-Length", "0"))
            if not 0 < length <= 8192:
                return self.reply(400, {})
            data = json.loads(self.rfile.read(length))
            if not isinstance(data, dict):
                return self.reply(400, {})
            if self.path == "/auth":
                with LOCK:
                    if not authorize(data, SESSION, time.time()):
                        return self.reply(403, {})
                    return self.reply(200, {})
            code, result = control(data)
            return self.reply(code, result)
        except (ValueError, TypeError):
            return self.reply(400, {})
        except Exception:
            return self.reply(503, {"error": "relay unavailable"})


if __name__ == "__main__":
    if len(CONTROL_TOKEN) < 48:
        raise SystemExit("Missing strong control token")
    threading.Thread(target=expire_loop, daemon=True).start()
    ThreadingHTTPServer(("0.0.0.0", 8765), Handler).serve_forever()
