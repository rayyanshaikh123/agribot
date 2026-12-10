"""Where the robot says it is (fixed spot or simulated route) and the CAMERA=folder demo camera."""

import math
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import numpy as np

from agribot import vision
from agribot.route import METRES_PER_DEGREE, route_position

from fakes import make_config
from test_http_api import build_bot

ROUTE = {"SIMULATE_ROUTE": "true", "ROBOT_LATITUDE": "20.21489", "ROBOT_LONGITUDE": "73.839412"}


def metres(a, b):
    north = (b["latitude"] - a["latitude"]) * METRES_PER_DEGREE
    east = (b["longitude"] - a["longitude"]) * METRES_PER_DEGREE * math.cos(math.radians(a["latitude"]))
    return math.hypot(north, east)


class PositionTests(unittest.TestCase):
    def test_fixed_spot_by_default(self):
        bot = build_bot({"ROBOT_LATITUDE": "20.5", "ROBOT_LONGITUDE": "73.5"})
        status = bot.status()
        self.assertEqual(status["capabilities"]["position"], "fixed")
        self.assertEqual(status["location"], {"latitude": 20.5, "longitude": 73.5})
        self.assertEqual(bot.location(), {"latitude": 20.5, "longitude": 73.5})

    def test_simulated_route_moves_along_the_rows_near_the_spot(self):
        bot = build_bot(ROUTE)
        centre = {"latitude": 20.21489, "longitude": 73.839412}
        self.assertEqual(bot.status()["capabilities"]["position"], "simulated")
        points = [bot.position(now=t) for t in range(0, 600, 10)]
        for p in points:
            self.assertEqual(set(p), {"latitude", "longitude", "heading"})
            self.assertTrue(0 <= p["heading"] < 360)
            # 6 rows of 48 m, 7 m apart: never more than the half-diagonal from the centre.
            self.assertLess(metres(centre, p), math.hypot(24, 17.5) + 0.5)
        # 0.8 m/s for 10 s: each step is about 8 m, never a jump.
        steps = [metres(a, b) for a, b in zip(points, points[1:])]
        self.assertTrue(all(s <= 8.01 for s in steps), max(steps))
        self.assertGreater(sum(steps), 300)
        self.assertNotIn("heading", bot.location())

    def test_route_matches_the_shared_route_module(self):
        bot = build_bot(ROUTE)
        lat, lon, heading = route_position(20.21489, 73.839412, 1234.0, **bot.cfg.route)
        self.assertEqual(bot.position(now=1234.0), {"latitude": round(lat, 7), "longitude": round(lon, 7), "heading": round(heading) % 360})

    def test_bad_route_numbers_fall_back_or_are_clamped(self):
        cfg = make_config({"ROUTE_ROWS": "many", "ROUTE_SPEED": "50", "ROUTE_BEARING": "450"})
        self.assertEqual(cfg.route["rows"], 6)
        self.assertEqual(cfg.route["speed"], 5)
        self.assertEqual(cfg.route["bearing"], 90)

    def test_readings_and_scans_carry_the_position(self):
        bot = build_bot(ROUTE)
        sent = []
        bot.backend._key = "k"
        bot.backend._url_provider = lambda: "http://backend.invalid"
        bot.detector = mock.Mock(ready=True)
        bot.detector.detect.return_value = ([{"label": "Late Blight", "confidence": 0.9, "box": [1, 1, 10, 10]}], 12)
        bot.detector.annotate.side_effect = lambda image, detections: image
        with mock.patch.object(bot.backend, "request", side_effect=lambda m, path, body=None, timeout=10: sent.append((path, body)) or {}):
            bot.scan(image=np.zeros((64, 64, 3), np.uint8), source="upload")
        path, body = sent[0]
        self.assertEqual(path, "/api/robot/detections")
        self.assertEqual(set(body["location"]), {"latitude", "longitude"})
        self.assertLess(metres({"latitude": 20.21489, "longitude": 73.839412}, body["location"]), 31)


class FolderCameraTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.folder = Path(self.tmp.name)

    def camera(self):
        return vision.Camera(make_config({"CAMERA": "folder", "CAMERA_FOLDER": str(self.folder)}))

    def test_cycles_through_every_photo_and_live_view_does_not_advance(self):
        for i, name in enumerate(["a/1.jpg", "b/2.png", "c/3.JPEG"]):
            (self.folder / name).parent.mkdir(parents=True, exist_ok=True)
            vision.cv2.imwrite(str(self.folder / name), np.full((40, 40, 3), i * 100, np.uint8))
        (self.folder / "notes.txt").write_text("not a photo")
        camera = self.camera()
        self.assertTrue(camera.ready)
        self.assertEqual(camera.kind, "folder")
        first = camera.capture()
        self.assertEqual(camera.capture(advance=False).mean(), first.mean())  # the drive view repeats the photo
        seen = {round(first.mean())} | {round(camera.capture().mean()) for _ in range(2)}
        self.assertEqual(seen, {0, 100, 200})
        self.assertEqual(round(camera.capture().mean()), round(first.mean()))  # then starts over

    def test_empty_or_missing_folder_is_reported_not_fatal(self):
        camera = self.camera()
        self.assertFalse(camera.ready)
        self.assertIn("no photos", camera.error)
        with self.assertRaises(RuntimeError):
            camera.capture()
        missing = vision.Camera(make_config({"CAMERA": "folder", "CAMERA_FOLDER": str(self.folder / "nope")}))
        self.assertFalse(missing.ready)

    def test_unreadable_photo_raises_a_capture_error(self):
        (self.folder / "broken.jpg").write_bytes(b"not a jpeg")
        camera = self.camera()
        with self.assertRaises(RuntimeError):
            camera.capture()


if __name__ == "__main__":
    unittest.main()
