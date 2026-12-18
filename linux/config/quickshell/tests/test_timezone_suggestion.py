import importlib.util
import io
import json
import pathlib
import unittest
from unittest import mock


HELPER = pathlib.Path(__file__).resolve().parents[1] / "scripts/timezone-suggestion.py"
spec = importlib.util.spec_from_file_location("timezone_suggestion", HELPER)
timezone = importlib.util.module_from_spec(spec)
spec.loader.exec_module(timezone)


class TimezoneSuggestionTests(unittest.TestCase):
    def run_action(self, *args):
        output = io.StringIO()
        with mock.patch.object(timezone.sys, "argv", ["timezone-suggestion", *args]), mock.patch("sys.stdout", output):
            timezone.main()
        return json.loads(output.getvalue())

    def test_vpn_blocks_lookup(self):
        with mock.patch.object(timezone, "vpn_absent", return_value=False), mock.patch.object(timezone, "detected_zone") as lookup:
            self.assertEqual(self.run_action("check"), {"safe": False})
            lookup.assert_not_called()

    def test_active_networkmanager_vpn_blocks_suggestion(self):
        with mock.patch.object(timezone, "command", return_value="802-11-wireless\nvpn"), mock.patch.object(
            timezone, "shutil"
        ) as shutil:
            shutil.which.return_value = None
            self.assertFalse(timezone.vpn_absent())

    def test_unknown_nordvpn_state_fails_closed(self):
        with mock.patch.object(timezone, "command", side_effect=["802-11-wireless", "Status: Connecting"]), mock.patch.object(
            timezone, "Path"
        ) as path, mock.patch.object(timezone.shutil, "which", return_value="/usr/bin/nordvpn"):
            path.return_value.iterdir.return_value = []
            self.assertFalse(timezone.vpn_absent())

    def test_vpn_starting_during_lookup_discards_location(self):
        with mock.patch.object(timezone, "vpn_absent", side_effect=[True, False]), mock.patch.object(
            timezone, "detected_zone", return_value="Europe/Copenhagen"
        ):
            self.assertEqual(self.run_action("check"), {"safe": False})

    def test_apply_rejects_stale_zone_without_setting_time(self):
        with mock.patch.object(timezone, "checked_zone", return_value="Europe/Oslo"), mock.patch.object(
            timezone, "current_zone", return_value="CET"
        ), mock.patch.object(timezone, "command") as command:
            result = self.run_action("apply", "Europe/Copenhagen", "CET")
            self.assertIn("error", result)
            command.assert_not_called()

    def test_apply_requires_confirmed_timezone(self):
        with mock.patch.object(timezone, "checked_zone", return_value="Europe/Copenhagen"), mock.patch.object(
            timezone, "current_zone", side_effect=["CET", "Europe/Copenhagen"]
        ), mock.patch.object(timezone, "vpn_absent", return_value=True), mock.patch.object(timezone, "command") as command:
            self.assertEqual(self.run_action("apply", "Europe/Copenhagen", "CET")["applied"], "Europe/Copenhagen")
            command.assert_called_once_with("timedatectl", "set-timezone", "Europe/Copenhagen", timeout=45)

    def test_bad_location_is_not_a_timezone(self):
        response = mock.MagicMock()
        response.__enter__.return_value = io.BytesIO(b'{"success": true, "timezone": {"id": "../etc/passwd"}}')
        with mock.patch("urllib.request.urlopen", return_value=response):
            self.assertEqual(timezone.detected_zone(), "")

    def test_unusable_location_stops_before_rechecking_or_changing_the_clock(self):
        for payload in (None, {"success": False}, {"success": True, "timezone": None},
                        {"success": True, "timezone": {"id": []}}):
            with (
                self.subTest(payload=payload),
                mock.patch("urllib.request.urlopen", return_value=io.BytesIO(json.dumps(payload).encode())),
                mock.patch.object(timezone, "vpn_absent", return_value=True) as probe,
                mock.patch.object(timezone, "command") as command,
            ):
                self.assertEqual(self.run_action("apply", "Europe/Oslo", "CET"), {"safe": False})
                probe.assert_called_once_with()
                command.assert_not_called()


if __name__ == "__main__":
    unittest.main()
