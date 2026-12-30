"""Deterministic security checks with fake macOS output. No live network or secrets."""

import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from macOS import sentinel as s
from macOS.desktop import dispatch


class SentinelTests(unittest.TestCase):
    def network(self, listeners, connections=None):
        with patch.object(s, "command", side_effect=[listeners, connections]):
            return {f["id"]: f for f in s.network_checks()}

    def test_no_data_does_not_pass(self):
        for raw in (None, "", "p1\ncwrong\nninvalid", "cservice\nn*:70000"):
            rows = self.network(raw)
            self.assertTrue(all(r["status"] == "unknown" for r in rows.values()))

    def test_loopback_and_network_have_separate_results(self):
        rows = self.network(
            "csecond-bridge\nn[::1]:8770\ncheadless-bridge\nn127.0.0.1:8769\ncARDAgent\nn*:3283\nn*:3283"
        )
        self.assertEqual(rows["bridges"]["status"], "ok")
        self.assertEqual(rows["remote"]["status"], "review")
        self.assertEqual(rows["retired"]["status"], "ok")
        self.assertEqual(len(rows["listeners"]["details"]), 1)

    def test_bridge_binding_and_process_check(self):
        rows = self.network("cunknown\nn*:8769\nn[::]:8768")
        self.assertEqual(rows["bridges"]["status"], "high")
        self.assertEqual(rows["retired"]["status"], "review")
        self.assertEqual(
            self.network("cother\nn127.0.0.1:8769")["bridges"]["status"], "review"
        )

    def test_peer_addresses_never_leave_probe(self):
        rows = self.network(
            "ctest\nn192.0.2.10:4444",
            "cbrowser\nn192.0.2.10:46531->203.0.113.20:443\nclocal\nn127.0.0.1:23->127.0.0.1:37",
        )
        self.assertEqual(rows["connections"]["details"], ["browser"])
        for addr in ("192.0.2", "203.0.113", "127.0.0"):
            self.assertNotIn(addr, json.dumps(rows))

    def test_disabled_firewall_is_important_and_custom_sip_unknown(self):
        with patch.object(
            s,
            "command",
            side_effect=lambda *args: {
                "/usr/libexec/ApplicationFirewall/socketfilterfw": "Firewall is disabled. (State = 0)",
                "/usr/bin/csrutil": "System Integrity Protection status: unknown (Custom Configuration).",
                "/usr/bin/fdesetup": "FileVault is On.",
            }.get(args[0]),
        ):
            rows = {f["id"]: f["status"] for f in s.system_checks()}
        self.assertEqual(rows["firewall"], "high")
        self.assertEqual(rows["filevault"], "ok")
        self.assertEqual(rows["sip"], "unknown")
        self.assertEqual(rows["guest"], "unknown")

    def test_metadata_only_developer_review(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            repo = home / "Developer/fixture"
            repo.mkdir(parents=True)
            (repo / ".env").write_text("DONT_READ")
            (repo / ".env").chmod(0o644)
            (repo / ".key").symlink_to(repo / ".env")
            with patch.object(Path, "open", side_effect=AssertionError("file access")):
                row, mirror = s.developer(home)
            self.assertEqual(row["status"], "review")
            self.assertNotIn("DONT_READ", json.dumps(row))
            self.assertEqual(mirror["status"], "unknown")

    def test_missing_permissions_and_symlinks_are_not_success(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            self.assertEqual(next(s.permissions(home))["status"], "unknown")
            p = (
                home
                / ".local/share/mac-job-dashboard/integrations/WhatsAppConversationAssistant/.private"
            )
            p.parent.mkdir(parents=True)
            p.symlink_to(home)
            self.assertEqual(next(s.permissions(home))["status"], "high")

    def test_assessment_is_fixed_and_redacts_cron(self):
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(Path, "home", return_value=Path(tmp)),
            patch.object(
                s,
                "command",
                side_effect=lambda *a: (
                    "PRIVATE JOB" if a[0] == "/usr/bin/crontab" else None
                ),
            ) as cmd,
            patch.object(
                s,
                "backups",
                return_value=s.finding(
                    "backup", "Data", "Backups", "unknown", "n/a", "check"
                ),
            ),
        ):
            full = dispatch(None, {"operation": "sentinel", "args": "UNTRUSTED"})[
                "sentinel"
            ]
            quick = dispatch(None, {"operation": "sentinel", "quick": True})["sentinel"]
            self.assertNotIn("PRIVATE JOB", json.dumps(full))
            self.assertNotIn("UNTRUSTED", str(cmd.call_args_list))
            keys = {f["id"] for f in full["findings"]}
            self.assertEqual(len(keys), len(full["findings"]))
            self.assertTrue({f["id"] for f in quick["findings"]} < keys)
            self.assertTrue(full["full"] and not quick["full"])
