import json
import tempfile
from datetime import datetime, timezone
from pathlib import Path
from types import SimpleNamespace
from unittest import TestCase
from unittest.mock import patch

from macOS import communication, diagnostics, learner


class LearningTests(TestCase):
    def test_projection_excludes_messages(self):
        class Metadata(dict):
            def get(self, key, *args):
                if key not in {"direction", "revision", "reply_to"}:
                    raise AssertionError("Unexpected field lookup")
                return super().get(key, *args)

        events = []
        for i, kind in enumerate(
            (
                "captured_message",
                "live_generation_started",
                "live_draft_created",
                "live_send_verified",
                "live_incoming_owner_review",
                "live_generation_started",
                "live_generation_backoff",
            )
        ):
            events.append(
                dict(
                    kind=kind,
                    recorded_at=f"2026-05-10T18:00:0{i}+00:00",
                    payload=Metadata(
                        text="excluded", direction="incoming", reply_to="private-id"
                    ),
                )
            )
        worker = SimpleNamespace(
            identities=["private"],
            zone=timezone.utc,
            store=SimpleNamespace(events=lambda _: events),
        )
        self.assertEqual(
            communication.patterns(
                worker, SimpleNamespace(instant=datetime.fromisoformat)
            ),
            {"samples": [[3, 1, 5, 0, 0], [3, 0, 0, 0, 2]]},
        )

    def test_chronological_and_baseline(self):
        model = learner.train([[0, 0, i % 2, 0, i % 2] for i in range(100)])
        self.assertEqual(
            (model["tested"], model["correct"], model["baseline"]), (20, 20, 10)
        )
        self.assertEqual(learner.train([[0, 0, 0, 0, 0]] * 10)["tested"], 0)
        self.assertEqual(
            learner.train([[0, 0, 0, 0, 0]] * 10 + [[0, 0, 0, 0, 1]])["correct"], 0
        )

    def test_private_storage_validation_reset(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()

            def call(path, **body):
                return learner.update(path, body, root)

            for row in (
                [0, 0, 0, 0, "message"],
                [4, 0, 0, 0, 0],
                [True] * 5,
                [0] * 6,
                [-1] * 5,
            ):
                with self.assertRaises(ValueError):
                    call("/train", slot=1, samples=[row])
            with self.assertRaises(ValueError):
                call("/action", event="arbitrary private data")
            for n in (1, 2):
                call("/train", slot=n, samples=[[1, 3, 2, 1, n]] * 30)
            for _ in range(6):
                call("/action", event="job")
                call("/action", event="pin")
            report = call("/action", event="job", text="secret")
            self.assertIsNone(report["next"])
            self.assertEqual(report["actionTests"], 0)
            self.assertEqual([r["review"] for r in report["accounts"]], [30, 0])
            path = root / "policy.json"
            self.assertEqual(path.stat().st_mode & 0o777, 0o600)
            self.assertNotIn("secret", path.read_text())
            self.assertNotIn("samples", path.read_text())
            call("/reset")
            self.assertEqual(call("/status")["accounts"], [])
            self.assertEqual(call("/status")["actions"], 0)
            root.chmod(0o750)
            with self.assertRaises(PermissionError):
                call("/action", event="pin")

    def test_network_endpoint_redaction(self):
        data = diagnostics.flows(
            "p1\ncBrowser\nPTCP\nnx->1.1.1.1:443\nnx->127.0.0.1:12\nPUDP\nnx->[fd00::1]:53"
        )
        self.assertEqual(
            data,
            [
                "Browser  ·  external  ·  TCP 443  ·  1",
                "Browser  ·  local  ·  UDP 53  ·  1",
            ],
        )

    def test_watchdog_gaps_and_unknowns(self):
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(communication.time, "time", return_value=100000),
        ):
            events = [
                (99000, "verified"),
                (99500, "invalidated"),
                (99600, "verified"),
                (99700, "watchdog_started"),
                (99800, "verified"),
            ]
            (Path(tmp) / "bridge.stderr.log").write_text(
                "".join(
                    "capture_continuity "
                    + json.dumps(dict(at=t, event=k, reason="link_lost"))
                    + "\n"
                    for t, k in events
                )
            )
            live = dict(verified=True, since=99800, observed_at=99999)
            client = SimpleNamespace(call=lambda _: dict(capture_continuity=live))

            def history():
                return communication.bridge_history(
                    Path(tmp), client, datetime.fromtimestamp
                )

            data = history()
            self.assertEqual(
                (data["drops"], data["gap"], data["verified"], data["continuous"]),
                (1, 100, 700, 200),
            )
            live["observed_at"] = 99000
            self.assertIsNone(history()["continuous"])

    def test_receipts_do_not_infer_manual(self):
        now = datetime.now(timezone.utc)
        from zoneinfo import ZoneInfo

        worker = SimpleNamespace(
            identities=["id"],
            zone=ZoneInfo("UTC"),
            clock=lambda: now,
            store=SimpleNamespace(events=lambda _: []),
            state=lambda _: dict(hold=False, paused=False, reserved=[], processed=[]),
        )
        history = {
            key: dict(direction="outgoing", source="whatsapp_headless_bridge")
            for key in ("a", "b", "c")
        }
        api = SimpleNamespace(
            instant=lambda value: value,
            captured_history=lambda _: (history, 0),
            message_time=lambda _: now,
        )
        row = communication.analytics(worker, api, {"a"}, {"a", "b"})["days"][0]
        self.assertEqual(
            [row[k] for k in ("scheduled", "bridge", "external", "manual")],
            [1, 1, 1, 0],
        )
