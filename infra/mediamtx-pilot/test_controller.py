import time
import unittest
from unittest.mock import patch, Mock
import controller

CLUB = "11111111-1111-4111-8111-111111111111"
VIDEO = "22222222-2222-4222-8222-222222222222"
OTHER = "33333333-3333-4333-8333-333333333333"


class ControllerTests(unittest.TestCase):
    def setUp(self):
        controller.SESSION = None
        self.ready = patch.object(controller, "camera_ready", return_value=True)
        self.ready.start()
        self.addCleanup(self.ready.stop)
        self.disconnect = patch.object(controller, "disconnect_camera")
        self.disconnect_mock = self.disconnect.start()
        self.addCleanup(self.disconnect.stop)

    def call(self, action, video=VIDEO, **extra):
        return controller.control({"action": action, "clubId": CLUB, "videoId": video, **extra})

    def test_video_quality_profiles(self):
        path = "pilotoki-" + VIDEO + "-0123456789abcdef"
        dest = "rtmps://a.rtmps.youtube.com:443/live2/test-key"
        for name, width, height, fps, rate in (
            ("720p30", 1280, 720, 30, 4000),
            ("1080p30", 1920, 1080, 30, 14000),
            ("1080p60", 1920, 1080, 60, 17000),
        ):
            with self.subTest(name=name):
                args = controller.ffmpeg_args(path, dest, name)
                self.assertIn(f"scale={width}:{height}:", args[args.index("-vf") + 1])
                self.assertTrue(args[args.index("-vf") + 1].endswith(f"fps={fps}"))
                self.assertEqual(args[args.index("-b:v") + 1], f"{rate}k")
                self.assertEqual(args[args.index("-g") + 1], str(2 * fps))
                self.assertEqual(args[-1], dest)
        with self.assertRaises(KeyError):
            controller.ffmpeg_args(path, dest, "unknown")

    def test_rotation_allowlist_and_order(self):
        path = "pilotoki-" + VIDEO + "-0123456789abcdef"
        dest = "rtmps://a.rtmps.youtube.com:443/live2/test-key"
        for rotation, prefix in ((0, "scale="), (90, "transpose=clock,scale="),
                                 (180, "hflip,vflip,scale="), (270, "transpose=cclock,scale=")):
            args = controller.ffmpeg_args(path, dest, "1080p60", rotation)
            self.assertTrue(args[args.index("-vf") + 1].startswith(prefix))
        self.call("reserve")
        for rotation in ("90", True, 45, "movie=secret", []):
            with patch.object(controller.subprocess, "Popen") as start:
                self.assertEqual(self.call("start", destination=dest, rotation=rotation)[0], 400)
                start.assert_not_called()
        with patch.object(controller.subprocess, "Popen") as start:
            proc = Mock()
            proc.poll.return_value = None
            start.return_value = proc
            self.assertEqual(self.call("start", destination=dest, rotation=90)[0], 200)
            self.assertEqual(self.call("start", destination=dest, rotation=270)[0], 409)
            self.assertEqual(self.call("start", destination=dest, rotation=90)[0], 200)
            start.assert_called_once()

    def test_isolation_and_expiry(self):
        code, result = self.call("reserve")
        self.assertEqual(code, 200)
        data = {"action": "publish", "protocol": "webrtc", "path": result["path"], "token": result["cameraToken"]}
        self.assertTrue(controller.authorize(data, controller.SESSION, time.time()))
        self.assertFalse(controller.authorize({**data, "path": "pilotoki-" + OTHER}, controller.SESSION, time.time()))
        self.assertFalse(controller.authorize({**data, "token": "wrong"}, controller.SESSION, time.time()))
        self.assertFalse(controller.authorize(data, controller.SESSION, time.time() + 15000))
        self.assertEqual(self.call("reserve", OTHER)[0], 409)
        self.assertEqual(self.call("release")[0], 200)
        self.assertFalse(controller.authorize(data, controller.SESSION, time.time()))

    def test_reconnect_preserves_session_and_revokes_old_grant(self):
        _, old = self.call("reserve")
        session = controller.SESSION
        deadline = session["deadline"]
        proc = Mock()
        proc.poll.return_value = None
        session["process"] = proc
        session["rotation"] = 90
        with patch.object(controller, "read_path", return_value={}), patch.object(controller.subprocess, "Popen") as start:
            self.assertEqual(self.call("reconnect", OTHER)[0], 409)
            self.assertEqual(self.call("reconnect", clubId=OTHER)[0], 409)
            code, new = self.call("reconnect")
            self.assertEqual(code, 200)
            self.assertEqual(new["path"], old["path"])
            self.assertNotEqual(new["cameraToken"], old["cameraToken"])
            self.assertEqual(new["rotation"], 90)
            self.assertEqual(session["deadline"], deadline)
            self.assertIs(session["process"], proc)
            self.assertTrue(new["relayRunning"])
            grant = {"action": "publish", "protocol": "webrtc", "path": new["path"]}
            self.assertFalse(controller.authorize({**grant, "token": old["cameraToken"]}, session, time.time()))
            self.assertTrue(controller.authorize({**grant, "token": new["cameraToken"]}, session, time.time()))
            start.assert_not_called()
            proc.terminate.assert_not_called()
            self.disconnect_mock.assert_not_called()

    def test_reconnect_refuses_active_or_uncertain_publisher(self):
        self.assertEqual(self.call("reconnect")[0], 409)
        _, old = self.call("reserve")
        for camera in ({"source": {"id": OTHER}}, {"online": True}, {"available": True}):
            with patch.object(controller, "read_path", return_value=camera):
                self.assertEqual(self.call("reconnect")[0], 409)
        with patch.object(controller, "read_path", side_effect=OSError):
            with self.assertRaises(OSError):
                self.call("reconnect")
        self.assertEqual(controller.SESSION["token"], old["cameraToken"])
        controller.SESSION["deadline"] = time.time() - 1
        self.assertEqual(self.call("reconnect")[0], 409)

    def test_recover_only_failed_relay_with_original_target_and_rotation(self):
        target = "rtmps://a.rtmps.youtube.com:443/live2/test-key"
        self.call("reserve")
        session = controller.SESSION
        deadline = session["deadline"]
        old = Mock()
        old.poll.return_value = None
        new = Mock()
        new.poll.return_value = None
        with patch.object(controller.subprocess, "Popen", side_effect=[old, new]) as start:
            self.assertEqual(self.call("recover", destination=target)[0], 409)
            self.assertEqual(self.call("start", destination=target, rotation=90)[0], 200)
            self.assertEqual(self.call("recover", destination=target)[0], 409)
            old.poll.return_value = 1
            self.assertEqual(self.call("recover", OTHER, destination=target)[0], 409)
            self.assertEqual(self.call("recover", clubId=OTHER, destination=target)[0], 409)
            self.assertEqual(self.call("recover", destination=target + "-changed")[0], 409)
            with patch.object(controller, "camera_ready", return_value=False):
                self.assertEqual(self.call("recover", destination=target)[0], 409)
            self.assertEqual(self.call("recover", destination=target, rotation=270)[0], 200)
            self.assertIs(session["process"], new)
            self.assertEqual(session["deadline"], deadline)
            self.assertEqual(session["rotation"], 90)
            self.assertEqual(start.call_count, 2)
            args = start.call_args.args[0]
            self.assertTrue(args[args.index("-vf") + 1].startswith("transpose=clock,"))
            new.poll.return_value = 1
            self.assertEqual(self.call("recover", destination=target)[0], 409)
            self.assertEqual(start.call_count, 2)
            old.terminate.assert_not_called()
            self.disconnect_mock.assert_not_called()

    def test_relay_exit_is_logged_once_without_credentials(self):
        self.call("reserve")
        session = controller.SESSION
        proc = Mock()
        proc.poll.return_value = 1
        session["process"] = proc
        with patch("builtins.print") as output:
            controller.report_process_exit(session)
            controller.report_process_exit(session)
            output.assert_called_once()
            record = controller.json.loads(output.call_args.args[0])
            self.assertEqual(record["videoId"], VIDEO)
            self.assertEqual(record["clubId"], CLUB)
            self.assertEqual(record["exitCode"], 1)
            self.assertEqual(record["reason"], "unexpected_exit")
            self.assertNotIn(session["token"], output.call_args.args[0])
            self.assertNotIn(session["path"], output.call_args.args[0])

    def test_read_only_local_rtsp(self):
        _, result = self.call("reserve")
        data = {"action": "read", "protocol": "rtsp", "path": result["path"], "ip": "127.0.0.1"}
        self.assertTrue(controller.authorize(data, controller.SESSION, time.time()))
        self.assertFalse(controller.authorize({**data, "ip": "10.1.1.1"}, controller.SESSION, time.time()))
        self.assertFalse(controller.authorize({**data, "protocol": "webrtc"}, controller.SESSION, time.time()))

    def test_destination_allowlist_and_single_relay(self):
        self.call("reserve")
        with patch.object(controller.subprocess, "Popen") as start:
            self.assertEqual(self.call("start", destination="rtmps://other.test/live2/secret")[0], 400)
            start.assert_not_called()
            proc = Mock()
            proc.poll.return_value = None
            start.return_value = proc
            target = "rtmps://a.rtmps.youtube.com:443/live2/test-key"
            self.assertEqual(self.call("start", destination=target)[0], 200)
            self.assertEqual(self.call("start", destination=target)[0], 200)
            start.assert_called_once()
            self.assertEqual(self.call("release", OTHER)[0], 409)
            self.assertEqual(self.call("release")[0], 200)
            proc.terminate.assert_called_once()
            self.disconnect_mock.assert_called_once()


if __name__ == "__main__":
    unittest.main()
