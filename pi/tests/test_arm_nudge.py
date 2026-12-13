"""Arm Up / Arm Down (elbow = servo 1, wrist = servo 2) with all hardware mocked."""

import io
import json
import threading
import time
import unittest
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer
from unittest import mock

import agribot_service
from agribot import arm as arm_module
from agribot import config as config_module
from agribot.arm import Arm, ArmError
from agribot.esp32 import COMMANDS, format_command
from agribot.ph import PhProbe

from fakes import FakeFirmware, FakeLink, make_config

MANUAL = {"ESP32_ENABLED": "true", "ARM_MODE": "manual"}


def make_arm(env=None, fw=None):
    cfg = make_config({**MANUAL, **(env or {})})
    link = FakeLink(fw or FakeFirmware())
    arm = Arm(cfg, link, PhProbe(cfg, link))
    arm.on_connect()
    return arm, link.fw


class NudgeConfigTests(unittest.TestCase):
    def test_defaults(self):
        cfg = make_config()
        self.assertEqual(cfg.arm_mode, "disabled")
        self.assertEqual((cfg.arm_up_elbow_dir, cfg.arm_up_wrist_dir), (1, -1))  # opposite
        self.assertEqual((cfg.arm_nudge_speed, cfg.arm_nudge_ms), (100, 600))  # one tap = one full-strength move

    def test_tap_is_not_capped_by_jog_limits(self):
        cfg = make_config({"ARM_NUDGE_SPEED": "90", "ARM_NUDGE_MS": "900", "ARM_JOG_MAX_SPEED": "15", "ARM_JOG_MAX_MS": "100"})
        self.assertEqual((cfg.arm_nudge_speed, cfg.arm_nudge_ms), (90, 900))
        cfg = make_config({"ARM_NUDGE_SPEED": "999", "ARM_NUDGE_MS": "99999"})
        self.assertEqual((cfg.arm_nudge_speed, cfg.arm_nudge_ms), (100, 3000))  # firmware's per-move cap

    def test_same_direction_warns_and_bad_values_fall_back(self):
        make_config({"ARM_UP_WRIST_DIR": "1"})
        self.assertTrue(any("equal" in w for w in config_module.CONFIG_WARNINGS))
        cfg = make_config({"ARM_UP_ELBOW_DIR": "3", "ARM_UP_WRIST_DIR": "x"})
        self.assertEqual((cfg.arm_up_elbow_dir, cfg.arm_up_wrist_dir), (1, -1))

    def test_move2_is_a_valid_command(self):
        self.assertIn("MOVE2", COMMANDS)
        self.assertEqual(format_command(4, "move2", (20, -20, 250)), b"4 MOVE2 20 -20 250\n")


class NudgeTests(unittest.TestCase):
    def setUp(self):
        patcher = mock.patch.object(arm_module, "POLL_SECONDS", 0.005)
        patcher.start()
        self.addCleanup(patcher.stop)

    def test_up_moves_elbow_and_wrist_together_in_opposite_directions(self):
        arm, fw = make_arm()
        result = arm.nudge("up")
        self.assertTrue(result["ok"])
        self.assertEqual((result["elbowSpeed"], result["wristSpeed"], result["ms"]), (100, -100, 600))
        self.assertEqual(len(fw.move2_log), 1)  # one atomic command, not two separate moves
        (speeds, ms, _) = fw.move2_log[0]
        self.assertEqual((speeds, ms), ((100, -100), 600))
        self.assertFalse(fw.armed)  # disarmed again after the nudge
        self.assertFalse(any(" MOVE " in line for line in fw.log))

    def test_down_reverses_both(self):
        arm, fw = make_arm()
        result = arm.nudge("down")
        self.assertEqual((result["elbowSpeed"], result["wristSpeed"]), (-100, 100))
        self.assertEqual(fw.move2_log[0][0], (-100, 100))

    def test_direction_config_is_applied(self):
        arm, fw = make_arm({"ARM_UP_ELBOW_DIR": "-1", "ARM_UP_WRIST_DIR": "1", "ARM_NUDGE_SPEED": "10", "ARM_NUDGE_MS": "120"})
        arm.nudge("up")
        self.assertEqual(fw.move2_log[0][:2], ((-10, 10), 120))

    def test_taps_ignore_arm_mode_and_reject_bad_direction(self):
        arm, fw = make_arm({"ARM_MODE": "disabled"})
        self.assertTrue(arm.nudge("up")["ok"])  # no mode/commissioning gate on app taps
        self.assertEqual(len(fw.move2_log), 1)
        arm2, _ = make_arm()
        with self.assertRaisesRegex(ArmError, "direction"):
            arm2.nudge("sideways")

    def test_offline_and_esp32_disabled(self):
        cfg = make_config(MANUAL)
        offline = Arm(cfg, FakeLink(connected=False), None)
        with self.assertRaisesRegex(ArmError, "not connected"):
            offline.nudge("up")
        cfg = make_config({"ARM_MODE": "manual"})
        disabled = Arm(cfg, FakeLink(enabled=False), None)
        with self.assertRaisesRegex(ArmError, "ESP32_ENABLED=false"):
            disabled.nudge("up")

    def test_release_to_stop_interrupts_a_running_nudge(self):
        fw = FakeFirmware(time_scale=0.004)  # 250 ms nudge takes ~1 s real time
        arm, _ = make_arm(fw=fw)
        errors = []
        worker = threading.Thread(target=lambda: self._catch(arm.nudge, "up", errors))
        worker.start()
        deadline = time.monotonic() + 2
        while not fw.axes[1]["moving"] and time.monotonic() < deadline:
            time.sleep(0.005)
        self.assertTrue(fw.axes[1]["moving"] and fw.axes[2]["moving"])
        arm.stop("button released")
        worker.join(3)
        self.assertFalse(fw.axes[1]["moving"] or fw.axes[2]["moving"])
        self.assertEqual(fw.axes[1]["last"], "stop_command")
        self.assertIn("stopped by request", errors[0])
        self.assertFalse(fw.armed)

    def test_tap_right_after_a_stop_still_moves(self):
        arm, fw = make_arm()
        arm.stop("stop button")
        self.assertTrue(arm.nudge("up")["ok"])  # no stop latch

    def test_tap_during_a_move_waits_its_turn(self):
        fw = FakeFirmware(time_scale=0.0005)  # a 600 ms move takes 0.3 s here
        arm, _ = make_arm(fw=fw)
        results = []
        first = threading.Thread(target=lambda: results.append(arm.nudge("up", "wrist")))
        first.start()
        deadline = time.monotonic() + 2
        while not arm.operation and time.monotonic() < deadline:
            time.sleep(0.002)
        second = arm.nudge("down", "wrist")  # arrives while the first is moving
        first.join(5)
        self.assertTrue(results[0]["ok"])
        self.assertTrue(second["ok"])
        self.assertEqual(len(fw.move2_log), 2)

    def test_communication_loss_aborts(self):
        fw = FakeFirmware(time_scale=0.004)
        arm, _ = make_arm(fw=fw)
        errors = []
        worker = threading.Thread(target=lambda: self._catch(arm.nudge, "down", errors))
        worker.start()
        deadline = time.monotonic() + 2
        while not fw.axes[1]["moving"] and time.monotonic() < deadline:
            time.sleep(0.005)
        arm.on_event({"ev": "link_lost", "reason": "unplugged"})
        worker.join(3)
        self.assertTrue(errors)
        self.assertIsNone(arm.operation)

    def test_uncommissioned_arm_accepts_a_full_strength_tap(self):
        arm, fw = make_arm({"ARM_NUDGE_SPEED": "100", "ARM_NUDGE_MS": "2000"})
        result = arm.nudge("up")
        self.assertEqual((abs(result["elbowSpeed"]), result["ms"]), (100, 2000))
        self.assertTrue(result["ok"])

    def test_single_joint_nudges_move_only_that_servo(self):
        arm, fw = make_arm({"ARM_NUDGE_SPEED": "40", "ARM_NUDGE_MS": "400", "ARM_JOG_MAX_SPEED": "40", "ARM_JOG_MAX_MS": "400"})
        cases = [("elbow", "up", (40, 0)), ("elbow", "down", (-40, 0)), ("wrist", "up", (0, -40)), ("wrist", "down", (0, 40))]
        for joint, direction, speeds in cases:
            arm._stopped_at = 0
            result = arm.nudge(direction, joint)
            self.assertTrue(result["ok"], (joint, direction))
            self.assertEqual(result["joint"], joint)
            self.assertEqual((result["elbowSpeed"], result["wristSpeed"]), speeds)
            self.assertEqual(fw.move2_log[-1][1], 400)
        self.assertEqual(arm.nudge("up")["joint"], "both")
        with self.assertRaisesRegex(ArmError, "joint"):
            arm.nudge("up", "shoulder")

    def test_busy_arm_refuses_nudge(self):
        arm2, _ = make_arm()
        arm2._op_lock.acquire()
        arm2.operation = "nudge"
        with self.assertRaisesRegex(ArmError, "busy"):
            arm2.nudge("up")

    def test_nudge_leaves_known_pose(self):
        arm, _ = make_arm()
        arm.home()
        self.assertEqual(arm.probe, "retracted")
        arm.nudge("down")
        self.assertEqual(arm.probe, "partial")  # timed motion is never treated as a position

    def test_nudge_from_unknown_pose(self):
        arm, _ = make_arm()
        self.assertEqual(arm.probe, "unknown")
        arm.nudge("down")
        self.assertEqual(arm.probe, "partial")
        arm.home()  # operator confirms the arm is back at rest
        self.assertEqual(arm.probe, "retracted")

    @staticmethod
    def _catch(fn, arg, errors):
        try:
            fn(arg)
        except ArmError as error:
            errors.append(str(error))


class NudgeHttpTests(unittest.TestCase):
    def serve(self, env):
        from test_http_api import build_bot

        patcher = mock.patch.object(arm_module, "POLL_SECONDS", 0.005)
        patcher.start()
        self.addCleanup(patcher.stop)
        bot = build_bot(env)
        bot.arm.on_connect()
        server = ThreadingHTTPServer(("127.0.0.1", 0), agribot_service.make_handler(bot))
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        return bot, f"http://127.0.0.1:{server.server_address[1]}"

    def post(self, url, body):
        request = urllib.request.Request(url, data=json.dumps(body).encode(), method="POST", headers={"Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(request, timeout=5) as response:
                return response.status, json.loads(response.read())
        except urllib.error.HTTPError as error:
            return error.code, json.loads(error.read())

    def test_nudge_endpoint_and_state(self):
        bot, base = self.serve({"ARM_MODE": "manual"})
        status, body = self.post(base + "/arm/nudge", {"direction": "up"})
        self.assertEqual(status, 200, body)
        self.assertEqual((body["data"]["elbowSpeed"], body["data"]["wristSpeed"]), (100, -100))
        with urllib.request.urlopen(base + "/arm", timeout=5) as response:
            controls = json.loads(response.read())["data"]["controls"]
        self.assertTrue(controls["nudgeAllowed"])
        self.assertTrue(controls["appControl"])  # always on: no app-control switch
        self.assertEqual(self.post(base + "/arm/stop", {})[0], 200)
        status, body = self.post(base + "/arm/nudge", {"direction": "up"})
        self.assertEqual(status, 200, body)  # no stop latch: a tap right after a stop moves

    def test_tap_works_whatever_the_arm_mode(self):
        bot, base = self.serve({"ARM_MODE": "disabled"})
        status, body = self.post(base + "/arm/nudge", {"direction": "down", "joint": "elbow"})
        self.assertEqual(status, 200, body)
        self.assertEqual(len(bot.esp32.fw.move2_log), 1)

    def test_app_on_the_lan_moves_the_arm_without_a_token(self):
        from test_http_api import build_bot

        bot = build_bot({"ARM_MODE": "manual"})
        handler_cls = agribot_service.make_handler(bot)
        handler = handler_cls.__new__(handler_cls)
        handler.client_address = ("192.168.1.50", 5555)  # the phone, not the Pi
        raw = json.dumps({"direction": "up", "joint": "wrist"}).encode()
        handler.headers = {"Content-Length": str(len(raw))}  # no X-AgriBot-Token
        handler.rfile = io.BytesIO(raw)
        handler.command, handler.path = "POST", "/arm/nudge"
        sent = []
        handler._send = lambda status, payload, content_type=None: sent.append((status, payload))
        handler._handle()
        self.assertEqual(sent[0][0], 200, sent[0][1])
        self.assertEqual(len(bot.esp32.fw.move2_log), 1)

if __name__ == "__main__":
    unittest.main()
