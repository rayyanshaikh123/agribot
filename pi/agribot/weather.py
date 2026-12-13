"""Local weather (Open-Meteo, no API key) as a labelled stand-in for the DHT22.

While the DHT22 gives no reading, temperature and humidity come from the
current weather at the robot's position instead of being left empty. Those
values carry the status "weather" everywhere (/sensors, the app, the backend
labels), so they are never mistaken for a measurement on the robot.
"""

import json
import threading
import time
import urllib.request

URL = "https://api.open-meteo.com/v1/forecast?latitude={lat}&longitude={lon}&current=temperature_2m,relative_humidity_2m"
RETRY_SECONDS = 60  # after a failed request


def now_iso():
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())


class Weather:
    def __init__(self, latitude, longitude, max_age=600, fetch=None):
        self.latitude, self.longitude = latitude, longitude
        self.max_age = max_age
        self._fetch = fetch or self._fetch_http
        self._last = None  # (temperature, humidity, at_iso, monotonic)
        self._tried = None
        self.error = None
        self._lock = threading.Lock()

    def _fetch_http(self):
        with urllib.request.urlopen(URL.format(lat=self.latitude, lon=self.longitude), timeout=5) as response:
            current = json.load(response)["current"]
        return float(current["temperature_2m"]), float(current["relative_humidity_2m"])

    def current(self):
        """(temperature, humidity, at_iso, age_seconds), or None before the first success.

        Refreshes at most every max_age seconds; a failed refresh keeps the last
        values (their age keeps growing) and is retried after RETRY_SECONDS."""
        with self._lock:
            now = time.monotonic()
            due = self._last is None or now - self._last[3] > self.max_age
            if due and (self._tried is None or now - self._tried >= RETRY_SECONDS):
                self._tried = now
                try:
                    temperature, humidity = self._fetch()
                    self._last = (round(temperature, 1), round(humidity, 1), now_iso(), now)
                    self.error = None
                except Exception as error:  # offline, DNS, bad reply
                    self.error = str(error) or type(error).__name__
            if self._last is None:
                return None
            return (*self._last[:3], int(now - self._last[3]))
