"""Wi-Fi connect writes explicit security settings instead of relying on the scan."""

import unittest
from unittest import mock

from agribot.network import WifiManager


class FakeNmcli:
    def __init__(self, visible="", profiles=(), up_errors=()):
        self.calls = []
        self.visible = visible
        self.profiles = dict(profiles)  # name -> ssid
        self.up_errors = list(up_errors)

    def __call__(self, *args, timeout=20):
        self.calls.append(args)
        if args[:4] == ("-t", "-f", "SSID,SECURITY", "device"):
            return self.visible
        if args[:4] == ("-t", "-f", "NAME,TYPE", "connection"):
            return "".join(f"{n.replace(':', chr(92) + ':')}:802-11-wireless\n" for n in self.profiles)
        if args[:2] == ("-g", "802-11-wireless.ssid"):
            return self.profiles[args[-1]] + "\n"
        if args[:2] == ("connection", "up") and self.up_errors:
            raise RuntimeError(self.up_errors.pop(0))
        return ""


def manager(fake):
    wifi = WifiManager()
    wifi.available = True
    wifi._nmcli = fake
    return wifi


@mock.patch("agribot.network.time.sleep", lambda s: None)
class WifiConnectTests(unittest.TestCase):
    def added(self, fake):
        return next(c for c in fake.calls if c[:2] == ("connection", "add"))

    def test_hotspot_not_in_scan_still_gets_wpa_settings(self):
        fake = FakeNmcli(visible="Other:WPA2\n")
        manager(fake)._connect("Arvind's S25 Ultra", "secret123")
        add = self.added(fake)
        self.assertIn("wifi-sec.key-mgmt", add)
        self.assertEqual(add[add.index("wifi-sec.key-mgmt") + 1], "wpa-psk")
        self.assertEqual(add[add.index("wifi-sec.psk") + 1], "secret123")
        self.assertIn("802-11-wireless.hidden", add)
        self.assertIn(("connection", "up", "id", "Arvind's S25 Ultra", "ifname", "wlan0"), fake.calls)

    def test_stale_profiles_for_the_ssid_are_replaced(self):
        fake = FakeNmcli(visible="Home:WPA2\n", profiles={"Home": "Home", "Home 1": "Home", "Office": "Office"})
        manager(fake)._connect("Home", "password1")
        deleted = [c[-1] for c in fake.calls if c[:2] == ("connection", "delete")]
        self.assertEqual(deleted, ["Home", "Home 1"])
        self.assertNotIn("802-11-wireless.hidden", self.added(fake))

    def test_security_types(self):
        self.assertIsNone(WifiManager.key_mgmt("--", ""))
        self.assertEqual(WifiManager.key_mgmt("WPA3", "password1"), "sae")
        self.assertEqual(WifiManager.key_mgmt("WPA2 WPA3", "password1"), "wpa-psk")
        self.assertEqual(WifiManager.key_mgmt(None, "password1"), "wpa-psk")

    def test_open_network_has_no_security(self):
        fake = FakeNmcli(visible="Cafe:--\n")
        manager(fake)._connect("Cafe", "")
        self.assertNotIn("wifi-sec.key-mgmt", self.added(fake))

    def test_bad_password_length_rejected_before_touching_profiles(self):
        fake = FakeNmcli()
        with self.assertRaisesRegex(RuntimeError, "8-63"):
            manager(fake)._connect("Home", "short")
        self.assertEqual(fake.calls, [])

    def test_retries_then_cleans_up(self):
        fake = FakeNmcli(visible="Home:WPA2\n", up_errors=["No network with SSID"] * 3)
        with self.assertRaisesRegex(RuntimeError, "No network"):
            manager(fake)._connect("Home", "password1")
        self.assertEqual(sum(c[:2] == ("connection", "up") for c in fake.calls), 3)
        self.assertEqual(fake.calls[-1], ("connection", "delete", "id", "Home"))

    def test_wrong_password_is_explained_without_retrying(self):
        fake = FakeNmcli(visible="Home:WPA2\n", up_errors=["Secrets were required, but not provided"])
        with self.assertRaisesRegex(RuntimeError, "Wrong Wi-Fi password"):
            manager(fake)._connect("Home", "password1")
        self.assertEqual(sum(c[:2] == ("connection", "up") for c in fake.calls), 1)


if __name__ == "__main__":
    unittest.main()
