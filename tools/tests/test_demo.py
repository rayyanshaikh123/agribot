import importlib.util
from contextlib import redirect_stderr
import io
import json
import os
from pathlib import Path
import tempfile
import sys
import unittest
from unittest.mock import patch
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
SPEC = importlib.util.spec_from_file_location("demo_tool", Path(__file__).resolve().parents[1] / "demo.py")
demo = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(demo)
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "pi"))
from agribot.config import load_config


class DemoTests(unittest.TestCase):
    def test_private_env_is_literal_and_never_executed(self):
        with tempfile.TemporaryDirectory() as tmp:
            env = Path(tmp) / "config"
            env.write_text('# comment\nKEY="a#b$(touch never)"\nURL=https://example.com\n')
            self.assertEqual(demo.read_env(env)["KEY"], "a#b$(touch never)")
            self.assertFalse((Path(tmp) / "never").exists())

    def test_reject_production_and_credential_bearing_backend_urls(self):
        for url in [demo.PRODUCTION_URL, demo.PRODUCTION_URL.upper(), demo.PRODUCTION_URL + ".",
                    "https://user:secret@example.com", "https://example.com?token=secret", "file:///tmp/backend"]:
            with self.subTest(url=url), self.assertRaises(ValueError):
                demo.demo_url(url)

    def test_indoor_profile_overrides_motion_and_inherited_production_state(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            private = {"AGRIBOT_BACKEND_URL": "https://demo.example.com/", "ROBOT_INGEST_KEY": "k" * 32,
                       "ARM_MODE": "auto", "DRIVE_ENABLED": "true", "STATE_FILE": "/var/lib/agribot/state.json"}
            inherited = {"AGRIBOT_ENV_FILE": "/etc/agribot.env", "ESP32_ENABLED": "true",
                         "GROQ_API_KEY": "unrelated-secret", "MONGODB_URI": "unrelated-secret"}
            env = demo.indoor_environment(private, inherited, root)
            for key in ["DRIVE_ENABLED", "GAMEPAD_ENABLED", "ESP32_ENABLED", "ARM_APP_CONTROL"]:
                self.assertEqual(env[key], "false")
            self.assertEqual(env["ARM_MODE"], "disabled")
            self.assertEqual(env["STATE_FILE"], str(root / ".demo/pi-state.json"))
            self.assertNotEqual(env["AGRIBOT_ENV_FILE"], "/etc/agribot.env")
            self.assertEqual(env["AUTO_SCAN_INTERVAL_SECONDS"], "0")
            self.assertEqual(env["PH_SOURCE"], "none")
            self.assertNotIn("GROQ_API_KEY", env)
            self.assertNotIn("MONGODB_URI", env)
            self.assertEqual(inherited["ESP32_ENABLED"], "true")
            self.assertFalse((root / ".demo").exists())

    def test_saved_backend_cannot_override_selected_demo_host(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / ".demo").mkdir()
            state = root / ".demo/pi-state.json"
            state.write_text(json.dumps({"backendUrl": demo.PRODUCTION_URL}))
            with self.assertRaisesRegex(ValueError, "different backend"):
                demo.indoor_environment({"AGRIBOT_BACKEND_URL": "http://127.0.0.1:5001", "ROBOT_INGEST_KEY": "k" * 32}, {}, root)
            self.assertEqual(json.loads(state.read_text())["backendUrl"], demo.PRODUCTION_URL)

    def test_profile_is_read_correctly_by_the_real_pi_configuration(self):
        with tempfile.TemporaryDirectory() as tmp:
            env = demo.indoor_environment({"AGRIBOT_BACKEND_URL": "http://127.0.0.1:5001", "ROBOT_INGEST_KEY": "k" * 32}, {}, Path(tmp))
            with patch.dict(os.environ, env, clear=True):
                config = load_config()
            self.assertFalse(config.drive_enabled)
            self.assertFalse(config.gamepad_enabled)
            self.assertFalse(config.esp32_enabled)
            self.assertEqual(config.arm_mode, "disabled")
            self.assertEqual(config.camera, "folder")
            self.assertEqual(config.route["rows"], 13)
            self.assertEqual(config.route["bearing"], 0)
            self.assertEqual(config.auto_scan_interval, 0)
            self.assertEqual(config.backend_url, "http://127.0.0.1:5001")

    def test_environment_only_mode_never_loads_a_stale_profile_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / ".demo").mkdir()
            (root / ".demo/no-system-env").write_text('PRIVATE_PRODUCTION_SECRET=do-not-copy\n')
            env = demo.indoor_environment({"AGRIBOT_BACKEND_URL": "http://127.0.0.1:5001", "ROBOT_INGEST_KEY": "k" * 32,
                                           "GROQ_API_KEY": "also-do-not-copy"}, {}, root)
            self.assertEqual(env["AGRIBOT_ENV_FILE"], "-")
            with patch.dict(os.environ, env, clear=True):
                load_config()
                self.assertNotIn("PRIVATE_PRODUCTION_SECRET", os.environ)
                self.assertNotIn("GROQ_API_KEY", os.environ)

    def test_demo_state_symlink_is_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            target = root / "production"
            target.mkdir()
            (root / ".demo").symlink_to(target, target_is_directory=True)
            with self.assertRaisesRegex(ValueError, "must not link"):
                demo.indoor_environment({"AGRIBOT_BACKEND_URL": "http://127.0.0.1:5001", "ROBOT_INGEST_KEY": "k" * 32}, {}, root)

    def test_missing_or_wrong_platform_models_are_not_ready(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            report = demo.prerequisites("all", root)
            self.assertFalse(report["files_ready"])
            self.assertEqual(len(report["models"]), 3)
            model = root / demo.MODEL_PATHS["android"]
            model.parent.mkdir(parents=True)
            model.write_bytes(b"not a tflite model")
            self.assertFalse(demo.prerequisites("android", root)["files_ready"])
            model.write_bytes(b"\x08\x00\x00\x00TFL3fixture")
            self.assertTrue(demo.prerequisites("android", root)["files_ready"])
            self.assertFalse(demo.prerequisites("ios", root)["files_ready"])

    def test_coreml_archive_needs_manifest_and_data_and_rejects_escape(self):
        with tempfile.TemporaryDirectory() as tmp:
            model = Path(tmp) / "model.zip"
            with zipfile.ZipFile(model, "w") as archive:
                archive.writestr("agribot.mlpackage/Manifest.json", "{}")
            with self.assertRaises(ValueError):
                demo.model_info(model, "ios")
            with zipfile.ZipFile(model, "w") as archive:
                archive.writestr("../escape", "bad")
                archive.writestr("agribot.mlpackage/Manifest.json", "{}")
                archive.writestr("agribot.mlpackage/Data/model.mlmodel", "fixture")
            with self.assertRaisesRegex(ValueError, "unsafe paths"):
                demo.model_info(model, "ios")

    def test_coreml_manifest_must_reference_existing_root_model(self):
        with tempfile.TemporaryDirectory() as tmp:
            model = Path(tmp) / "model.zip"
            manifest = {"rootModelIdentifier": "model", "itemInfoEntries": {"model": {"path": "model.mlmodel"}}}
            with zipfile.ZipFile(model, "w") as archive:
                archive.writestr("agribot.mlpackage/Manifest.json", json.dumps(manifest))
                archive.writestr("agribot.mlpackage/Data/other.mlmodel", b"fixture")
            with self.assertRaisesRegex(ValueError, "missing package contents"):
                demo.model_info(model, "ios")
            with zipfile.ZipFile(model, "w") as archive:
                archive.writestr("agribot.mlpackage/Manifest.json", json.dumps(manifest))
                archive.writestr("agribot.mlpackage/Data/model.mlmodel", b"fixture")
            self.assertEqual(demo.model_info(model, "ios")["bytes"], model.stat().st_size)

    def test_coreml_rejects_compression_the_ios_plugin_cannot_extract(self):
        with tempfile.TemporaryDirectory() as tmp:
            model = Path(tmp) / "model.zip"
            manifest = {"rootModelIdentifier": "model", "itemInfoEntries": {"model": {"path": "model.mlmodel"}}}
            with zipfile.ZipFile(model, "w", compression=zipfile.ZIP_BZIP2) as archive:
                archive.writestr("agribot.mlpackage/Manifest.json", json.dumps(manifest))
                archive.writestr("agribot.mlpackage/Data/model.mlmodel", b"fixture")
            with self.assertRaisesRegex(ValueError, "STORED or DEFLATE"):
                demo.model_info(model, "ios")

    def test_build_uses_real_application_and_explicit_demo_url(self):
        for platform in ["android", "ios"]:
            command = demo.build_command(platform, "https://demo.example.com")
            self.assertIn("--target=lib/main.dart", command)
            self.assertIn("--dart-define=DEMO_FIELD=true", command)
            self.assertNotIn("main_screenshots.dart", " ".join(command))
            self.assertEqual("--no-codesign" in command, platform == "ios")

    def test_missing_model_prevents_starting_flutter(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(demo, "ROOT", Path(tmp)), \
                patch.object(demo, "prerequisites", return_value={"files_ready": False}), \
                patch.object(demo.subprocess, "call") as run, redirect_stderr(io.StringIO()) as error:
            result = demo.main(["build", "android", "--api-url", "https://demo.example.com"])
            self.assertEqual(result, 1)
            self.assertIn("Supply the platform model", error.getvalue())
            run.assert_not_called()


if __name__ == "__main__":
    unittest.main()
