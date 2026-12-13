"""Live pH is never empty once read, and temperature/humidity fall back to labelled weather."""

import unittest
from unittest import mock

from agribot import weather as weather_module
from agribot.ph import PhProbe
from agribot.weather import Weather

from fakes import FakeFirmware, FakeLink, make_config
from test_provisional_commissioning import PROVISIONAL, hub
from test_sensors_config import hub_with


class FakeWeather:
    def __init__(self, value=(29.4, 71.0, "2026-12-13T10:00:00Z", 12)):
        self.value = value

    def current(self):
        return self.value


class WeatherFallbackTests(unittest.TestCase):
    def test_failed_dht_uses_labelled_weather_and_publishes(self):
        h = hub_with([RuntimeError("timeout")], weather=FakeWeather())
        data = h.read_all()
        self.assertEqual((data["sensors"]["temperature"], data["sensors"]["humidity"]), (29.4, 71.0))
        self.assertEqual(data["status"]["dht22"], "weather")
        self.assertIn("local weather", data["sources"]["dht22"])
        self.assertFalse(data["readings"]["dht22"]["actionable"])  # never drives automation
        sensors, labels, blockers = h.publish_payload()
        self.assertEqual(blockers, [])
        self.assertEqual(labels["dht22"], "weather")
        self.assertEqual(sensors["temperature"], 29.4)

    def test_real_dht_wins_over_weather(self):
        h = hub_with([(24.5, 61.0)], weather=FakeWeather())
        self.assertEqual(h.read_all()["status"]["dht22"], "ok")
        self.assertEqual(h.read_all()["sensors"]["temperature"], 24.5)

    def test_no_weather_yet_stays_honest(self):
        h = hub_with([RuntimeError("timeout")], weather=FakeWeather(None))
        self.assertEqual(h.read_all()["status"]["dht22"], "unavailable")

    def test_weather_cache_refresh_and_failure(self):
        calls = []

        def fetch():
            calls.append(1)
            if len(calls) == 2:
                raise OSError("offline")
            return 30.04, 65.0

        clock = [1000.0]
        with mock.patch.object(weather_module.time, "monotonic", lambda: clock[0]):
            w = Weather(19.0, 72.8, max_age=600, fetch=fetch)
            self.assertEqual(w.current()[:2], (30.0, 65.0))
            clock[0] += 100
            w.current()
            self.assertEqual(len(calls), 1)  # cached
            clock[0] += 600
            self.assertEqual(w.current()[:2], (30.0, 65.0))  # refresh failed: last value kept
            self.assertEqual(w.error, "offline")
            clock[0] += 30
            w.current()
            self.assertEqual(len(calls), 2)  # waits RETRY_SECONDS before trying again
            clock[0] += 31
            w.current()
            self.assertEqual(len(calls), 3)


class LivePhTests(unittest.TestCase):
    def test_ph_is_never_empty_after_a_reading(self):
        link = FakeLink(FakeFirmware(ph_mv=2330))
        cfg = make_config({**PROVISIONAL, "PH_MAX_AGE_SECONDS": "60"})
        probe = PhProbe(cfg, link)
        h = hub(PROVISIONAL, link, probe)
        probe.measure(1, interval=0, method="live")
        self.assertAlmostEqual(h.read_all()["sensors"]["ph"], 8.0, places=1)
        # Stale: the estimate is still shown and published, labelled stale.
        last = probe._last
        probe._last = {**last, "_monotonic": last["_monotonic"] - 10_000}
        data = h.read_all()
        self.assertEqual(data["status"]["ph"], "stale")
        self.assertAlmostEqual(data["sensors"]["ph"], 8.0, places=1)
        self.assertAlmostEqual(h.publish_payload()[0]["ph"], 8.0, places=1)
        # Rejected (noisy signal): still a number, labelled rejected.
        probe._last = {**last, "warnings": ["noisy signal"]}
        data = h.read_all()
        self.assertEqual(data["status"]["ph"], "rejected")
        self.assertIsNotNone(data["sensors"]["ph"])


if __name__ == "__main__":
    unittest.main()
