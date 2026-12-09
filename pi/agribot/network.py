"""Wi-Fi management through NetworkManager's nmcli (Raspberry Pi OS Bookworm+)."""

import shutil
import socket
import subprocess
import threading
import time


def _split_terse(line):
    """Split one `nmcli -t` line, honouring backslash-escaped colons."""
    fields, current, escaped = [], "", False
    for char in line:
        if escaped:
            current += char
            escaped = False
        elif char == "\\":
            escaped = True
        elif char == ":":
            fields.append(current)
            current = ""
        else:
            current += char
    fields.append(current)
    return fields


class WifiManager:
    def __init__(self, interface="wlan0"):
        self.interface = interface
        self.available = shutil.which("nmcli") is not None
        self._lock = threading.Lock()
        self._job = {"state": "idle", "ssid": None, "error": None, "at": 0}
        self._networks = []
        self._networks_at = 0

    def _nmcli(self, *args, timeout=20):
        result = subprocess.run(["nmcli", *args], capture_output=True, text=True, timeout=timeout)
        if result.returncode != 0:
            message = (result.stderr or result.stdout).strip().replace("Error: ", "")
            raise RuntimeError(message or f"nmcli exited with {result.returncode}")
        return result.stdout

    @staticmethod
    def has_internet(timeout=2.5):
        for host in (("1.1.1.1", 53), ("8.8.8.8", 53)):
            try:
                with socket.create_connection(host, timeout=timeout):
                    return True
            except OSError:
                continue
        return False

    def current(self):
        """Return {ssid, ip} of the active Wi-Fi connection, or None values."""
        if not self.available:
            return {"ssid": None, "ip": None}
        ssid = ip = None
        try:
            for line in self._nmcli("-t", "-f", "DEVICE,TYPE,STATE,CONNECTION", "device").splitlines():
                device, kind, state, connection = (_split_terse(line) + ["", "", "", ""])[:4]
                if device == self.interface and kind == "wifi" and state == "connected":
                    ssid = connection or None
            out = self._nmcli("-g", "IP4.ADDRESS", "device", "show", self.interface)
            ip = out.split("|")[0].split("/")[0].strip() or None
        except Exception:
            pass
        return {"ssid": ssid, "ip": ip}

    def status(self):
        with self._lock:
            job = dict(self._job)
        info = self.current()
        if not self.available:
            state = "unavailable"
        elif job["state"] in {"connecting", "failed"} and time.time() - job["at"] < 120:
            state = job["state"]
        else:
            state = "connected" if info["ssid"] else "disconnected"
        return {"state": state, "ssid": info["ssid"], "ip": info["ip"], "target": job["ssid"], "error": job["error"] if state == "failed" else None}

    def scan(self, max_age=20):
        """Nearby networks sorted by signal; cached for `max_age` seconds."""
        if not self.available:
            return []
        if time.time() - self._networks_at < max_age:
            return self._networks
        networks = {}
        try:
            out = self._nmcli("-t", "-f", "SSID,SIGNAL,SECURITY", "device", "wifi", "list", "--rescan", "yes", timeout=30)
            for line in out.splitlines():
                ssid, signal, security = (_split_terse(line) + ["", "0", ""])[:3]
                if not ssid:
                    continue
                entry = {"ssid": ssid, "signal": int(signal or 0), "secure": bool(security and security != "--")}
                if ssid not in networks or networks[ssid]["signal"] < entry["signal"]:
                    networks[ssid] = entry
        except Exception as error:
            print(f"[wifi] scan failed: {error}")
        self._networks = sorted(networks.values(), key=lambda n: n["signal"], reverse=True)
        self._networks_at = time.time()
        return self._networks

    def _visible_security(self, ssid):
        """SECURITY column for a visible SSID (e.g. "WPA2", "WPA3", "--"), or None if not seen."""
        try:
            out = self._nmcli("-t", "-f", "SSID,SECURITY", "device", "wifi", "list", timeout=15)
        except Exception:
            return None
        for line in out.splitlines():
            name, security = (_split_terse(line) + ["", ""])[:2]
            if name == ssid:
                return security
        return None

    def _profiles_for(self, ssid):
        """Names of saved Wi-Fi profiles for this SSID (stale ones break `wifi connect`)."""
        names = []
        try:
            for line in self._nmcli("-t", "-f", "NAME,TYPE", "connection", "show").splitlines():
                name, kind = (_split_terse(line) + ["", ""])[:2]
                if kind != "802-11-wireless":
                    continue
                if name == ssid or self._nmcli("-g", "802-11-wireless.ssid", "connection", "show", name).strip() == ssid:
                    names.append(name)
        except Exception:
            pass
        return names

    @staticmethod
    def key_mgmt(security, password):
        """NetworkManager key-mgmt for a network: None (open), "sae" (WPA3-only) or "wpa-psk"."""
        if not password:
            return None
        security = security or ""
        if "WPA3" in security and "WPA2" not in security and "WPA1" not in security:
            return "sae"
        return "wpa-psk"

    def _connect(self, ssid, password):
        """Create a fresh profile with explicit security and bring it up.

        `nmcli device wifi connect` fails with "802-11-wireless-security.key-mgmt:
        property is missing" when the network is not in the latest scan (a phone
        hotspot that is still starting) or an old profile for the SSID exists, so
        the security settings are written explicitly instead of being inferred."""
        if password and not 8 <= len(password) <= 63:
            raise RuntimeError("Wi-Fi password must be 8-63 characters.")
        try:
            self._nmcli("device", "wifi", "rescan", "ifname", self.interface, timeout=15)
            time.sleep(3)
        except Exception:
            pass
        security = self._visible_security(ssid)
        for name in self._profiles_for(ssid):
            try:
                self._nmcli("connection", "delete", "id", name)
            except Exception:
                pass
        args = ["connection", "add", "type", "wifi", "ifname", self.interface, "con-name", ssid, "ssid", ssid,
                "connection.autoconnect", "yes"]
        mgmt = self.key_mgmt(security, password)
        if mgmt:
            args += ["wifi-sec.key-mgmt", mgmt, "wifi-sec.psk", password]
        if security is None:
            args += ["802-11-wireless.hidden", "yes"]  # not in the scan yet: probe for it directly
        self._nmcli(*args)
        error = None
        for attempt in range(3):
            try:
                self._nmcli("connection", "up", "id", ssid, "ifname", self.interface, timeout=60)
                return
            except Exception as exc:
                error = exc
                if "Secrets were required" in str(exc) or "password" in str(exc).lower():
                    break  # wrong password: retrying will not help
                time.sleep(5)
        try:
            self._nmcli("connection", "delete", "id", ssid)  # do not leave a broken profile behind
        except Exception:
            pass
        message = str(error)
        if "Secrets were required" in message:
            message = "Wrong Wi-Fi password."
        raise RuntimeError(message)

    def connect_async(self, ssid, password, on_done=None):
        """Start connecting in a background thread; poll status() for progress."""
        with self._lock:
            self._job = {"state": "connecting", "ssid": ssid, "error": None, "at": time.time()}

        def worker():
            error = None
            try:
                if not self.available:
                    raise RuntimeError("nmcli is not installed on this device.")
                self._connect(ssid, password)
            except Exception as exc:
                error = str(exc)
            with self._lock:
                self._job = {"state": "failed" if error else "idle", "ssid": ssid, "error": error, "at": time.time()}
            print(f"[wifi] connect to '{ssid}': {'failed: ' + error if error else 'ok'}")
            if on_done:
                on_done(error)

        threading.Thread(target=worker, name="wifi-connect", daemon=True).start()
