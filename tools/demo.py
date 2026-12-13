#!/usr/bin/env python3
"""Demo preparation, explicit hosted API checks, isolated Pi runner and mobile builds.

No command provisions hosting or installs SDKs. Model and credential values are
never printed. Run `python3 tools/demo.py --help` from any directory.
"""

import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import shutil
import stat
import subprocess
import sys
from urllib.parse import urlsplit
import zipfile

from demo_host import backend_origin, verify_host

ROOT = Path(__file__).resolve().parents[1]
PRODUCTION_URL = "https://agribot-egl8.onrender.com"
MODEL_PATHS = {
    "pi": "ai/models/weights/best.onnx",
    "android": "flutter_app/assets/models/agribot.tflite",
    "ios": "flutter_app/assets/models/agribot.mlpackage.zip",
}
ROUTE = {
    "ROBOT_LATITUDE": "20.21489", "ROBOT_LONGITUDE": "73.839412",
    "SIMULATE_ROUTE": "true", "ROUTE_ROWS": "13", "ROUTE_ROW_LENGTH": "50",
    "ROUTE_ROW_GAP": "12", "ROUTE_SPEED": "0.8", "ROUTE_BEARING": "0",
}
INDOOR = {
    **ROUTE, "CAMERA": "folder", "AUTO_SCAN_INTERVAL_SECONDS": "0",
    "SIMULATE_SENSORS": "true", "SENSOR_DEMO_MODE": "true", "DHT_BACKEND": "none",
    "RAIN_ENABLED": "false", "PH_SOURCE": "none", "SOIL_SENSOR": "none",
    "SOIL_PLACEHOLDER_PERCENT": "none", "DRIVE_ENABLED": "false",
    "GAMEPAD_ENABLED": "false", "ARM_MODE": "disabled", "ARM_APP_CONTROL": "false",
    "ARM_COMMISSIONED": "false", "ESP32_ENABLED": "false", "BLE_ENABLED": "false",
    "AGRIBOT_HOST": "127.0.0.1", "AGRIBOT_PORT": "8001",
    "HEARTBEAT_SECONDS": "3", "PUBLISH_INTERVAL_SECONDS": "10",
}
OS_ENV_KEYS = {
    "PATH", "HOME", "USER", "LOGNAME", "LANG", "LC_ALL", "LC_CTYPE",
    "TMPDIR", "TEMP", "TMP", "SYSTEMROOT", "WINDIR", "COMSPEC", "PATHEXT",
    "SSL_CERT_FILE", "SSL_CERT_DIR", "PYTHONUNBUFFERED", "PYTHONIOENCODING", "PYTHONUTF8",
}


def read_env(path):
    """Read literal KEY=VALUE lines, without shell expansion or execution."""
    values = {}
    for line in Path(path).read_text().splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        if "=" not in line:
            raise ValueError("Private configuration must contain KEY=VALUE lines.")
        key, value = line.split("=", 1)
        key, value = key.strip(), value.strip()
        if not key.replace("_", "a").isalnum() or not key or key[0].isdigit():
            raise ValueError("Private configuration contains an invalid key name.")
        if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
            value = value[1:-1]
        values[key] = value
    return values


def demo_url(value):
    origin = backend_origin(value)
    parsed = urlsplit(origin)
    if parsed.hostname.lower().rstrip(".") == urlsplit(PRODUCTION_URL).hostname:
        raise ValueError("The isolated demo runner must not target the production backend.")
    return origin


def model_info(path, platform):
    if not path.is_file() or not path.stat().st_size:
        raise ValueError(f"Missing {platform} model: {path.name}.")
    if platform == "android":
        with path.open("rb") as stream:
            if stream.read(8)[4:8] != b"TFL3":
                raise ValueError("Android model is not a TFLite FlatBuffer.")
    if platform == "ios":
        try:
            with zipfile.ZipFile(path) as archive:
                names = archive.namelist()
                if any(info.compress_type not in {zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED} for info in archive.infolist()):
                    raise ValueError("Core ML archive requires STORED or DEFLATE compression.")
                if any(stat.S_ISLNK(info.external_attr >> 16) for info in archive.infolist()):
                    raise ValueError("Core ML archive must not contain symlinks.")
                if any(PurePosixPath(n).is_absolute() or ".." in PurePosixPath(n).parts or "\\" in n for n in names):
                    raise ValueError("Core ML archive contains unsafe paths.")
                manifest = "agribot.mlpackage/Manifest.json"
                if manifest not in names or not any(n.startswith("agribot.mlpackage/Data/") and not n.endswith("/") for n in names):
                    raise ValueError("Core ML archive needs agribot.mlpackage/Manifest.json and Data/ files.")
                if any(not n.startswith("agribot.mlpackage/") for n in names):
                    raise ValueError("Core ML archive must contain a single agribot.mlpackage directory.")
                with archive.open(manifest) as stream:
                    document = stream.read(1024 * 1024 + 1)
                if len(document) > 1024 * 1024:
                    raise ValueError("Invalid Core ML package manifest.")
                manifest_data = json.loads(document)
                items = manifest_data.get("itemInfoEntries") if isinstance(manifest_data, dict) else None
                root_id = manifest_data.get("rootModelIdentifier") if isinstance(manifest_data, dict) else None
                if not isinstance(items, dict) or not isinstance(root_id, str) or root_id not in items:
                    raise ValueError("Core ML manifest must identify its root model.")
                for item in items.values():
                    relative = item.get("path") if isinstance(item, dict) else None
                    if (not isinstance(relative, str) or not relative or "\\" in relative or ":" in relative
                            or PurePosixPath(relative).is_absolute() or ".." in relative.split("/")):
                        raise ValueError("Core ML manifest contains an unsafe Data/ path.")
                    member = "agribot.mlpackage/Data/" + relative
                    if member not in names and not any(n.startswith(member.rstrip("/") + "/") for n in names):
                        raise ValueError("Core ML manifest references missing package contents.")
                root_model = "agribot.mlpackage/Data/" + items[root_id]["path"]
                if root_model not in names or not root_model.endswith(".mlmodel") or not archive.getinfo(root_model).file_size:
                    raise ValueError("Core ML root model is missing or empty.")
                if archive.testzip() is not None:
                    raise ValueError("Core ML archive failed its integrity check.")
        except (zipfile.BadZipFile, KeyError, json.JSONDecodeError, UnicodeDecodeError) as error:
            raise ValueError("Invalid Core ML model archive.") from error
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return {"file": path.name, "bytes": path.stat().st_size, "sha256": digest.hexdigest()}


def prerequisites(platform, root=ROOT):
    platforms = MODEL_PATHS if platform == "all" else [platform]
    checks = []
    for target in platforms:
        try:
            checks.append({"platform": target, "present": True, **model_info(root / MODEL_PATHS[target], target)})
        except (ValueError, OSError) as error:
            checks.append({"platform": target, "present": False, "reason": str(error)})
    return {
        "scope": "Offline artifact checks only; trained-model identity, inference and live services remain unverified.",
        "files_ready": all(c["present"] for c in checks), "models": checks,
    }


def indoor_environment(values, parent=None, root=ROOT):
    # Never inherit a production environment file, backend URL or saved BLE state.
    backend = demo_url(values.get("AGRIBOT_BACKEND_URL", ""))
    key = values.get("ROBOT_INGEST_KEY", "")
    if len(key) < 24 or key.startswith("replace-"):
        raise ValueError("Set the dedicated demo ROBOT_INGEST_KEY (at least 24 characters).")
    state = root / ".demo" / "pi-state.json"
    if state.parent.is_symlink() or state.is_symlink():
        raise ValueError("Demo state must not link to another location.")
    if state.exists():
        try:
            saved = json.loads(state.read_text())
        except (ValueError, OSError) as error:
            raise ValueError("The demo state file is unreadable; inspect it before starting.") from error
        if not isinstance(saved, dict) or (saved.get("backendUrl") and
                (not isinstance(saved["backendUrl"], str) or saved["backendUrl"].rstrip("/") != backend)):
            raise ValueError("Saved demo state targets a different backend; inspect it before starting.")
    inherited = os.environ if parent is None else parent
    env = {name: inherited[name] for name in OS_ENV_KEYS if name in inherited}
    if values.get("AGRIBOT_LOCAL_TOKEN"):
        env["AGRIBOT_LOCAL_TOKEN"] = values["AGRIBOT_LOCAL_TOKEN"]
    env.update(INDOOR)
    env.update({
        "AGRIBOT_BACKEND_URL": backend, "ROBOT_INGEST_KEY": key,
        "AGRIBOT_ENV_FILE": "-",
        "STATE_FILE": str(state), "MODEL_PATH": str(root / MODEL_PATHS["pi"]),
        "CAMERA_FOLDER": str(root / "ai" / "test_images"),
    })
    return env


def build_command(platform, url, *, codesign=False):
    backend = demo_url(url)
    command = ["flutter", "build", "apk" if platform == "android" else "ios", "--release",
               "--target=lib/main.dart", f"--dart-define=API_URL={backend}", "--dart-define=DEMO_FIELD=true"]
    if platform == "ios" and not codesign:
        command.append("--no-codesign")
    return command


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    check = commands.add_parser("check", help="Check model files without contacting any service")
    check.add_argument("--platform", choices=["all", *MODEL_PATHS], default="all")
    run = commands.add_parser("run-pi", help="Run an isolated, motion-disabled indoor demo robot")
    run.add_argument("--env", type=Path, default=ROOT / "pi" / ".env.demo")
    run.add_argument("--python", default=sys.executable)
    run.add_argument("--dry-run", action="store_true")
    build = commands.add_parser("build", help="Build the real app only when its platform model exists")
    build.add_argument("platform", choices=["android", "ios"])
    build.add_argument("--api-url", required=True)
    build.add_argument("--dry-run", action="store_true")
    build.add_argument("--codesign", action="store_true", help="Use configured Xcode signing for an iOS build")
    host = commands.add_parser("verify-host", help="Explicitly verify a deployed backend; never sends robot commands")
    host.add_argument("--api-url", required=True)
    host.add_argument("--env", type=Path, default=ROOT / "backend" / ".env.demo")
    host.add_argument("--ask", action="store_true", help="Also ask one tool-using question per language (uses AI quota)")
    host.add_argument("--require-robot", action="store_true", help="Require online camera/model, position and a nonempty track")
    host.add_argument("--warmup-seconds", type=float, default=90)
    args = parser.parse_args(argv)
    try:
        if args.command == "check":
            report = prerequisites(args.platform)
            print(json.dumps(report, indent=2))
            return 0 if report["files_ready"] else 1
        if args.command == "verify-host":
            report = verify_host(args.api_url, read_env(args.env), ask=args.ask,
                                 require_robot=args.require_robot, warmup_seconds=args.warmup_seconds)
            print(json.dumps(report, indent=2))
            return 0 if report["backend_ready"] else 1
        if args.command == "run-pi":
            env = indoor_environment(read_env(args.env))
            command = [args.python, "-u", str(ROOT / "pi" / "agribot_service.py")]
            if args.dry_run:
                print(json.dumps({"command": command, "profile": INDOOR, "state_file": env["STATE_FILE"],
                                  "credentials": "not printed", "model_files": prerequisites("pi")}, indent=2))
                return 0
            if not prerequisites("pi")["files_ready"]:
                raise ValueError("Supply best.onnx before starting the demo robot.")
            (ROOT / ".demo").mkdir(mode=0o700, exist_ok=True)
            return subprocess.call(command, env=env, cwd=ROOT / "pi")
        if args.codesign and args.platform != "ios":
            raise ValueError("--codesign is only available for iOS builds.")
        command = build_command(args.platform, args.api_url, codesign=args.codesign)
        report = prerequisites(args.platform)
        if args.dry_run:
            print(json.dumps({"command": command, "model_files": report,
                              **({"ios_codesign": args.codesign} if args.platform == "ios" else {})}, indent=2))
            return 0
        if not report["files_ready"]:
            raise ValueError("Supply the platform model before building the demo app; run the check command for details.")
        if not shutil.which("flutter"):
            raise ValueError("Flutter is not installed or is not on PATH.")
        return subprocess.call(command, cwd=ROOT / "flutter_app")
    except (ValueError, OSError) as error:
        # Error messages from our validators contain names, never configuration values.
        if isinstance(error, OSError):
            print("Demo command failed: a required file or executable is unavailable.", file=sys.stderr)
        else:
            print(f"Demo command failed: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
