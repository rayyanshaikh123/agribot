"""Wheels and pH arm are independent: neither one's state or commands affect the other."""

import io
import json
import unittest
from unittest import mock

import agribot_service
from agribot import arm as arm_module

from test_http_api import build_bot

REMOTE_OK = {"ESP32_ENABLED": "true", "ARM_MODE": "manual", "ARM_APP_CONTROL": "true", "AGRIBOT_LOCAL_TOKEN": "s3cret"}


class ArmDriveIndependenceTests(unittest.TestCase):
    def setUp(self):
        patcher = mock.patch.object(arm_module, "POLL_SECONDS", 0.005)
        patcher.start()
        self.addCleanup(patcher.stop)
        self.bot = build_bot(REMOTE_OK)
        self.bot.arm.on_connect()

    def remote(self, method, path, body=None, token="s3cret"):
        handler_cls = agribot_service.make_handler(self.bot)
        handler = handler_cls.__new__(handler_cls)
        handler.client_address = ("192.168.1.50", 5555)
        raw = json.dumps(body).encode() if body is not None else b""
        handler.headers = {"Content-Length": str(len(raw)), **({"X-AgriBot-Token": token} if token else {})}
        handler.rfile = io.BytesIO(raw)
        handler.command, handler.path = method, path
        sent = []
        handler._send = lambda status, payload, content_type=None: sent.append((status, payload))
        handler._handle()
        return sent[0]

    def test_drive_allowed_whatever_the_arm_state(self):
        bot = self.bot
        bot.arm.nudge("down")
        for probe in ("partial", "inserted", "moving", "unknown"):
            bot.arm.probe = probe
            status, payload = self.remote("POST", "/drive", {"left": 0.5, "right": 0.5})
            self.assertEqual(status, 200, (probe, payload))
            self.assertTrue(bot.drive.moving, probe)
        bot.arm._op_lock.acquire()
        bot.arm.operation = "nudge"  # arm busy
        self.assertEqual(self.remote("POST", "/drive", {"left": -0.5, "right": 0.5})[0], 200)
        self.assertTrue(bot.drive.moving)
        self.assertNotIn("driveLocked", bot.arm.state(include_firmware=False)["controls"])

    def test_arm_allowed_while_driving(self):
        bot = self.bot
        bot.drive.set(0.6, 0.6)
        status, payload = self.remote("POST", "/arm/nudge", {"direction": "up"})
        self.assertEqual(status, 200, payload)
        self.assertTrue(payload["data"]["ok"])
        self.assertTrue(bot.drive.moving)  # the arm move did not touch the wheels

    def test_each_stop_only_stops_its_own_part(self):
        bot = self.bot
        bot.drive.set(0.6, 0.6)
        self.assertEqual(self.remote("POST", "/arm/stop", {}, token=None)[0], 200)
        self.assertTrue(bot.drive.moving)
        bot.arm._stopped_at = 0
        log_len = len(bot.esp32.fw.log)
        self.assertEqual(self.remote("POST", "/drive/stop", {}, token=None)[0], 200)
        self.assertFalse(bot.drive.moving)
        self.assertEqual(len(bot.esp32.fw.log), log_len)  # nothing sent to the arm controller

    def test_confirm_raised_endpoint_is_gone(self):
        self.assertEqual(self.remote("POST", "/arm/confirm-raised", {"confirm": "raised-and-clear"})[0], 404)


if __name__ == "__main__":
    unittest.main()
