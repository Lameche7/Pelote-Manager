"""Local integration test: synthetic video/audio, no YouTube credentials."""
import json
import subprocess
import time
import urllib.error
import urllib.request
from pathlib import Path

TOKEN = Path("/run/secrets/control_token").read_text().strip()
CLUB = "11111111-1111-4111-8111-111111111111"
VIDEO = "22222222-2222-4222-8222-222222222222"
OTHER = "33333333-3333-4333-8333-333333333333"


def control(action, video=VIDEO, token=TOKEN):
    request = urllib.request.Request(
        "http://127.0.0.1:8765/control",
        data=json.dumps({"action": action, "clubId": CLUB, "videoId": video}).encode(),
        headers={"Authorization": "Bearer " + token, "Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(request, timeout=10) as response:
            return response.status, json.load(response)
    except urllib.error.HTTPError as error:
        return error.code, {}


def main():
    for _ in range(20):
        try:
            if control("status")[0] == 200:
                break
        except OSError:
            pass
        time.sleep(1)
    else:
        raise AssertionError("Controller not ready")
    assert control("reserve", token="incorrect")[0] == 403
    code, grant = control("reserve")
    assert code == 200 and grant["reserved"] and not grant["cameraReady"]
    assert control("reserve", OTHER)[0] == 409
    url = "http://127.0.0.1:8889/" + grant["path"] + "/whip"
    args = [
        "ffmpeg", "-hide_banner", "-nostdin", "-loglevel", "error",
        "-re", "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=30",
        "-re", "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000",
        "-t", "30", "-c:v", "libx264", "-profile:v", "baseline",
        "-tune", "zerolatency", "-threads", "1", "-bf", "0",
        "-c:a", "libopus", "-ar", "48000", "-ac", "2",
        "-f", "whip", "-handshake_timeout", "10000", "-authorization",
        grant["cameraToken"], url,
    ]
    publisher = subprocess.Popen(args, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    try:
        for _ in range(20):
            if publisher.poll() is not None:
                raise AssertionError("Synthetic WHIP publisher exited before readiness")
            _, state = control("status")
            if state.get("cameraReady"):
                break
            time.sleep(1)
        else:
            raise AssertionError("Real MediaMTX never confirmed camera")
        # Confirm both real tracks can be decoded via the local RTSP input.
        subprocess.run(
            ["ffmpeg", "-hide_banner", "-nostdin", "-loglevel", "error",
             "-rtsp_transport", "tcp", "-i", "rtsp://127.0.0.1:8554/" + grant["path"],
             "-t", "2", "-map", "0:v:0", "-map", "0:a:0", "-f", "null", "-"],
            check=True, timeout=15,
        )
        assert control("release", OTHER)[0] == 409
        code, result = control("release")
        assert code == 200 and not result["reserved"]
        for _ in range(10):
            try:
                with urllib.request.urlopen("http://127.0.0.1:9997/v3/paths/get/" + grant["path"], timeout=3) as reply:
                    old_path = json.load(reply)
                if old_path.get("online") is False:
                    break
            except urllib.error.HTTPError as error:
                if error.code == 404:
                    break
                raise
            time.sleep(0.5)
        else:
            raise AssertionError("Previous publisher still online after release")
        code, next_grant = control("reserve", OTHER)
        assert code == 200 and next_grant["path"] != grant["path"]
        assert not next_grant["cameraReady"]
        assert control("release", OTHER)[0] == 200
        print("PASS: real WHIP video/audio, local RTSP, authenticated single-event reservation and release")
    finally:
        if publisher.poll() is None:
            publisher.terminate()
            try:
                publisher.wait(timeout=5)
            except subprocess.TimeoutExpired:
                publisher.kill()
                publisher.wait(timeout=5)


if __name__ == "__main__":
    main()
