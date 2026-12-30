import json
import tempfile
from datetime import datetime
from pathlib import Path
from types import SimpleNamespace
from unittest import TestCase
from unittest.mock import patch
from zoneinfo import ZoneInfo

from macOS.communication import analytics
from macOS import diagnostics


class NexusTests(TestCase):
    def test_aggregate_only_and_local_day(self):
        stamp = "2026-12-30T04:00:00+00:00"
        journal = [
            dict(
                kind=k,
                recorded_at=stamp,
                payload={"text": "private", "message_id": "seen", "reply_to": "secret"},
            )
            for k in (
                "live_generation_started",
                "live_send_verified",
                "live_generation_backoff",
                "live_send_uncertain",
                "web_draft_created",
                "live_incoming_owner_review",
            )
        ]
        journal.append(
            dict(kind="live_send_not_started", recorded_at="2026-12-29T04:00:00+00:00")
        )
        history = {
            mid: dict(direction="outgoing", text="private")
            for mid in ("seen", "other-id")
        }
        worker = SimpleNamespace(
            clock=lambda: stamp,
            zone=ZoneInfo("America/Toronto"),
            identities=["identifier"],
            store=SimpleNamespace(events=lambda _: journal),
            state=lambda _: dict(
                hold=True, paused=False, reserved=set(), processed=set()
            ),
        )
        api = SimpleNamespace(
            instant=datetime.fromisoformat,
            captured_history=lambda _: (history, 0),
            message_time=lambda _: datetime.fromisoformat(stamp),
        )
        result = analytics(worker, api)
        first, second = result["days"][:2]
        self.assertEqual(len(result["days"]), 30)
        self.assertEqual(result["activity"], {"1": 1, "7": 1, "30": 1})
        self.assertEqual(first["day"], "2026-12-29")
        self.assertEqual(
            [
                first[k]
                for k in (
                    "other",
                    "verified",
                    "backoff",
                    "attempts",
                    "withheld",
                    "uncertain",
                )
            ],
            [1] * 6,
        )
        self.assertEqual(
            (first["aborted"], second["aborted"], result["held"], result["drafts"]),
            (0, 1, 1, 1),
        )
        for key in ("secret", "private", "identifier", "other-id"):
            self.assertNotIn(key, json.dumps(result))

    def test_storage_avoids_links_and_bodies(self):
        with tempfile.TemporaryDirectory() as temp:
            base = Path(temp)
            root = base / "Developer"
            root.mkdir()
            (base / "linked").mkdir()
            (base / "linked" / "hidden.key").touch()
            (root / "alias").symlink_to(base / "linked")
            (root / ".env").write_text("TOP_SECRET")
            data = str(diagnostics.inventory(base))
            self.assertIn(".env", data)
            self.assertNotIn("TOP_SECRET", data)
            self.assertNotIn("hidden.key", data)

    def test_app_trust_boundaries(self):
        for name in ("User / ../a.app", "Mac / /tmp/application.app", "Other / A.app"):
            with self.assertRaises(ValueError):
                diagnostics.trust(name, Path("/tmp"))
        with tempfile.TemporaryDirectory() as temp:
            home = Path(temp)
            (home / "Applications/Sample.app").mkdir(parents=True)
            with patch.object(
                diagnostics,
                "run",
                side_effect=[(0, "TeamIdentifier=Test"), (0, ""), (1, "rejected")],
            ):
                data = str(diagnostics.trust("User / Sample.app", home))
                self.assertIn("not established", data)
                self.assertIn("TeamIdentifier=Test", data)

    def test_resources_excludes_full_paths(self):
        with patch.object(
            diagnostics,
            "run",
            return_value=(0, "10.5 2048 /fixture/private/Sample App"),
        ):
            self.assertEqual(
                diagnostics.resources()[0], "Sample App  ·  10.5% CPU  ·  2 MiB"
            )

    def test_mirror_metadata(self):
        with tempfile.TemporaryDirectory() as temp:
            base = Path(temp)
            logs = base / "Library/Logs/MacJobDashboard"
            logs.mkdir(parents=True)
            (logs / "local.macjobs.developer-to-onedrive-test.out.log").write_text(
                "2026-12-29T00:00:00 Scanning secret\n2026-12-29T00:03:00 SUCCESS local mirror: secret\n"
            )
            self.assertEqual(
                diagnostics.mirror(base), "2026-12-29T00:03:00 · SUCCESS local mirror"
            )
