from pathlib import Path
import unittest


class AlertOwnershipTests(unittest.TestCase):
    def test_partial_refresh_retains_ids_until_verified_edit(self):
        root = Path(__file__).resolve().parents[1]
        alerts = (root / "App/Sources/Library/TextTaskAlerts.swift").read_text(encoding="utf8")
        self.assertLess(alerts.index("guard !result.inboxUnavailable"), alerts.index("unreadable = result.failedOwnerIDs"))
        self.assertIn("result.failedOwnerIDs.intersection(activeIDs).subtracting(edits.keys)", alerts)
        self.assertIn("unreadable.remove(note.id)", alerts)
        self.assertIn("unreadable: enabled ? unreadable : []", alerts)
        self.assertIn("limit - reserved.count", alerts)
        test = (root / "Regression/iOS/CodexAlertProtectionTests.swift").read_text(encoding="utf8")
        self.assertNotIn("UNUserNotificationCenter", test)
        self.assertNotIn("TextTaskAlerts.shared", test)
