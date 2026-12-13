"""Backend acceptance checks, invoked explicitly by tools/demo.py verify-host.

No provisioning, seeding, heartbeat or actuator requests are sent. Authentication
tokens and response bodies remain in memory and never enter the public report.
Optional assistant questions consume the configured provider's quota.
"""

import json
import http.client
import math
import re
import time
import urllib.error
import urllib.request
from urllib.parse import urlsplit


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        # In particular, never forward a farmer token or password to a new host.
        return None


def backend_origin(value):
    try:
        parsed = urlsplit(value)
        port = parsed.port
    except (ValueError, TypeError) as error:
        raise ValueError("Use a valid backend origin URL.") from error
    if (parsed.scheme not in {"http", "https"} or not parsed.hostname
            or parsed.username or parsed.password or parsed.path not in {"", "/"}
            or parsed.query or parsed.fragment or any(c.isspace() for c in value)
            or port == 0):
        raise ValueError("Use a backend origin without credentials, path, query or fragment.")
    return value.rstrip("/")


def number(value):
    try:
        return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)
    except OverflowError:
        return False


def position(value):
    return (isinstance(value, dict) and number(value.get("latitude")) and number(value.get("longitude"))
            and abs(value["latitude"]) <= 90 and abs(value["longitude"]) <= 180)


def request_json(opener, url, *, token=None, body=None, timeout=30):
    headers = {"Accept": "application/json", "User-Agent": "AgriBot-Demo-Readiness"}
    if token:
        headers["Authorization"] = "Bearer " + token
    data = None
    if body is not None:
        headers["Content-Type"] = "application/json"
        data = json.dumps(body).encode()
    request = urllib.request.Request(url, data=data, headers=headers)
    try:
        response = opener.open(request, timeout=timeout)
    except urllib.error.HTTPError as error:
        response = error
    except (urllib.error.URLError, TimeoutError, OSError):
        return 0, None
    try:
        with response:
            status = response.code
            raw = response.read(2 * 1024 * 1024 + 1)
    except (OSError, http.client.HTTPException):
        return 0, None
    if len(raw) > 2 * 1024 * 1024:
        return status, None
    try:
        payload = json.loads(raw)
    except (ValueError, UnicodeError):
        payload = None
    return status, payload


def verify_host(origin, credentials, *, ask=False, require_robot=False, warmup_seconds=90):
    """Return redacted evidence; readiness concerns the backend, not phone inference."""
    origin = backend_origin(origin)
    if not 1 <= warmup_seconds <= 180:
        raise ValueError("Warm-up budget must be between 1 and 180 seconds.")
    opener = urllib.request.build_opener(NoRedirect())
    checks = []

    def record(name, ok, status=None, **evidence):
        checks.append({"name": name, "ok": bool(ok), **({"http_status": status} if status is not None else {}), **evidence})

    def report():
        return {"backend_ready": bool(checks) and all(c["ok"] for c in checks), "checks": checks,
                "scope": "Backend HTTP checks only. Phone voice, camera and model inference are not verified."}

    until = time.monotonic() + warmup_seconds
    while True:
        remaining = max(0.1, until - time.monotonic())
        status, health = request_json(opener, origin + "/api/health", timeout=remaining)
        healthy = status == 200 and isinstance(health, dict) and health.get("success") is True and health.get("database") == "connected"
        if healthy or time.monotonic() >= until:
            break
        time.sleep(min(2, max(0, until - time.monotonic())))
    record("health_and_database", healthy, status)
    if not healthy:
        return report()

    token = credentials.get("DEMO_JWT", "").strip()
    if not token:
        email, password = credentials.get("DEMO_EMAIL", ""), credentials.get("DEMO_PASSWORD", "")
        if not email or not password:
            record("authentication", False, detail="Set DEMO_EMAIL and DEMO_PASSWORD, or DEMO_JWT, in the private configuration.")
            return report()
        status, login = request_json(opener, origin + "/api/auth/login", body={"email": email, "password": password})
        token = login.get("token") if status == 200 and isinstance(login, dict) and login.get("success") is True else None
        if not isinstance(token, str) or not token.strip():
            record("authentication", False, status)
            return report()  # Never retry a password or print the server's login body.
    if not re.fullmatch(r"[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+", token):
        record("authentication", False, detail="No valid farmer JWT was supplied or returned.")
        return report()
    record("authentication", True)

    def get(path):
        status, payload = request_json(opener, origin + path, token=token)
        valid = status == 200 and isinstance(payload, dict) and payload.get("success") is True
        return status, payload.get("data") if valid else None

    status, farm = get("/api/farm")
    record("farm_profile", position(farm), status)
    status, assistant = get("/api/assistant/status")
    models = assistant.get("models") if isinstance(assistant, dict) else None
    record("assistant_groq_first", isinstance(assistant, dict) and assistant.get("ready") is True
           and isinstance(models, list) and bool(models) and isinstance(models[0], str) and models[0].startswith("groq:"), status)
    status, robot = get("/api/robot/status")
    robot_contract = isinstance(robot, dict) and isinstance(robot.get("online"), bool)
    record("robot_status", robot_contract, status)
    if require_robot:
        info = robot.get("info") if robot_contract else None
        capabilities = info.get("capabilities") if isinstance(info, dict) else None
        record("robot_online_camera_model_location", robot_contract and robot["online"]
               and isinstance(info, dict) and position(info.get("location"))
               and isinstance(capabilities, dict) and bool(capabilities.get("camera")) and capabilities.get("model") is True)
    status, track = get("/api/robot/track?hours=1")
    record("robot_track", isinstance(track, list) and all(position(p) for p in track)
           and (not require_robot or bool(track)), status)
    status, scans = get("/api/robot/detections?located=1&limit=5")
    record("located_detections", isinstance(scans, list)
           and all(isinstance(s, dict) and position(s.get("location")) for s in scans)
           and (not require_robot or bool(scans)), status)
    status, forecast = get("/api/farm/forecast")
    record("weather_forecast", isinstance(forecast, dict)
           and isinstance(forecast.get("days"), list) and bool(forecast["days"]), status)

    if ask:
        questions = {"en": "How big is my farm and how old is the crop?",
                     "hi": "मेरे खेत का क्षेत्रफल और फसल की उम्र क्या है?",
                     "mr": "माझ्या शेताचे क्षेत्रफळ आणि पिकाचे वय किती आहे?"}
        for lang, question in questions.items():
            started = time.monotonic()
            status, payload = request_json(opener, origin + "/api/assistant/chat", token=token,
                body={"lang": lang, "messages": [{"role": "user", "content": question}]}, timeout=60)
            elapsed = time.monotonic() - started
            data = payload.get("data") if isinstance(payload, dict) and payload.get("success") is True else None
            reply = data.get("reply") if isinstance(data, dict) else None
            tools = data.get("tools") if isinstance(data, dict) else None
            record("assistant_tool_roundtrip_" + lang, status == 200 and isinstance(reply, str) and bool(reply.strip())
                   and isinstance(tools, list) and "get_farm_profile" in tools and elapsed < 60,
                   status, elapsed_seconds=round(elapsed, 2))
    return report()
