"""No network, real contacts, services or state writes in these adapter tests."""

from contextlib import nullcontext
import json
from pathlib import Path
import unittest
from unittest.mock import Mock, patch

from macOS.communication import Assistant, Schedules, dispatch, Unavailable


def post(model, path, **data):
    return dispatch(
        model, {"method": "POST", "path": "/api/" + path, "body": json.dumps(data)}
    )



class LocalRecap(unittest.TestCase):
    def setUp(self):
        from datetime import datetime, timezone
        from types import SimpleNamespace
        from zoneinfo import ZoneInfo

        self.now = datetime(2026, 3, 10, 3, 30, tzinfo=timezone.utc)
        self.events = []
        self.worker = SimpleNamespace(
            clock=lambda: self.now, zone=ZoneInfo("America/New_York"),
            identities={"a": SimpleNamespace(label="Test Group")},
            store=SimpleNamespace(events=lambda cid: self.events),
        )
        self.channel = Assistant.__new__(Assistant)
        self.channel.model = Mock()
        self.channel.model.worker.return_value = (self.worker, None)
        self.channel.api = SimpleNamespace(
            instant=lambda stamp: stamp, AssistantError=RuntimeError,
            message_time=lambda item: item["message_timestamp"],
            captured_history=lambda events: (
                {e["payload"]["source_message_id"]: e["payload"] for e in events
                 if e["kind"] == "captured_message"}, 0),
        )

    def capture(self, mid, text, hours=1, direction="incoming", kind="text"):
        from datetime import timedelta

        self.events.append(dict(kind="captured_message", payload=dict(
            source_message_id=mid, direction=direction, kind=kind, text=text,
            message_timestamp=self.now - timedelta(hours=hours))))

    def read(self, window="24h"):
        return dispatch(self.channel, {"method": "GET", "path": "/native/recap?window=" + window})["rows"]

    def test_receipt_link_and_later_question(self):
        self.capture("z", "Can you send the report tomorrow?")
        self.capture("a", "I’ll send the file tomorrow", direction="outgoing")
        self.events.append(dict(kind="live_send_verified", payload=dict(
            message_id="a", reply_to="z", text="duplicate")))
        self.capture("b", "Please confirm the time")
        self.capture("c", "Okay")
        row, = self.read()
        self.assertEqual((row["pending"], row["commitments"], row["assistant"]), (1, 1, 1))
        self.assertEqual([x["role"] for x in row["highlights"]],
                         ["Incoming", "Assistant", "Incoming", "Incoming"])
        self.assertIn("Documents", row["topics"])
        self.assertIn("In response to “Can you send the report tomorrow?”", row["digest"])
        self.assertIn("the assistant sent “I’ll send the file tomorrow”", row["digest"])
        self.assertIn("Please confirm", row["digest"])
        self.assertNotIn("duplicate", json.dumps(row))
        self.channel.model.action.assert_not_called()

    def test_no_draft_deleted_or_false_attribution(self):
        for kind in ("live_send_uncertain", "web_draft_created", "live_generation_started"):
            self.events.append(dict(kind=kind, payload=dict(message_id="z", text="hidden")))
        self.capture("a", "hidden", kind="reaction")
        self.capture("b", "hidden", kind="deleted")
        self.events.append(dict(kind="live_send_verified", payload=dict(
            message_id="b", sent_observed_at=self.now, text="hidden")))
        self.capture("c", "hidden", kind="system")
        self.capture("z", "Call me", direction="outgoing")
        row, = self.read()
        self.assertEqual(row["assistant"], 0)
        self.assertEqual(row["highlights"][0]["role"], "Outgoing")
        self.assertNotIn("hidden", json.dumps(row))

    def test_range_and_local_midnight(self):
        self.capture("z", "yesterday", hours=23.75)
        self.capture("x", "earlier", hours=30)
        self.capture("b", "old", hours=721)
        self.capture("c", "future", hours=-1)
        self.assertEqual(self.read("today"), [])
        self.assertEqual(self.read()[0]["incoming"], 1)
        for window in ("7d", "30d"):
            self.assertEqual(self.read(window)[0]["incoming"], 2)
        with self.assertRaises(Unavailable):
            self.read("forever")
        with self.assertRaises(Unavailable):
            dispatch(self.channel, {"method": "POST", "path": "/native/recap", "body": "{}"})

    def test_bounded_history_and_context(self):
        self.capture("topic", "The train arrives tomorrow at 10:30")
        self.capture("ack", "ok", direction="outgoing")
        self.capture("last", "Thanks")
        row, = self.read()
        self.assertIn("The train", row["highlights"][0]["text"])
        self.assertIn("Travel", row["topics"])
        self.events.extend(dict(kind="live_send_verified", payload=dict(
            message_id=str(n), sent_observed_at=self.now, text="x" * 500, purpose="away"))
            for n in range(23))
        row, = self.read()
        self.assertEqual((row["assistant"], len(row["replies"])), (23, 20))
        self.assertLessEqual(len(row["replies"][0]["text"]), 221)
        self.assertEqual(row["replies"][0]["role"], "Assistant · away")


class LocalControls(unittest.TestCase):
    @patch("macOS.communication.time.sleep")
    def test_retry_only_busy_summary_reads(self, sleep):
        self.owner.api.AssistantError = RuntimeError
        self.owner._read = Mock(
            side_effect=[RuntimeError("assistant_busy"), {"contacts": 3}]
        )
        self.assertEqual(self.owner.read("/api/summary", {}), {"contacts": 3})
        sleep.assert_called_once_with(0.3)
        self.owner._read = Mock(side_effect=RuntimeError("journal_integrity_failed"))
        with self.assertRaises(RuntimeError):
            self.owner.read("/api/summary", {})
        self.owner._read.assert_called_once()
        self.owner._read = Mock(side_effect=RuntimeError("assistant_busy"))
        with self.assertRaises(RuntimeError):
            self.owner.read("/api/summary", {})
        self.assertEqual(self.owner._read.call_count, 3)

    def setUp(self):
        self.owner = Assistant.__new__(Assistant)
        self.owner.slot = 1
        self.owner.model = Mock()
        self.owner.model.lock = nullcontext()
        self.owner.root = Path("/fixture")
        self.owner.api = Mock()
        self.owner.api.accounts.roster.return_value = {
            "accounts": [{"slot": 1, "ending": "1111"}, {"slot": 2, "ending": "2222"}]
        }
        self.queue = Schedules.__new__(Schedules)
        self.queue.store = Mock()
        self.queue.api = Mock()

    def test_second_workspace_without_web_reinstall(self):
        answer = post(self.owner, "control/open_second_account")
        self.assertEqual(answer["url"], "jdlocal://second/")
        self.owner.api.accounts.ensure_console.assert_not_called()
        self.owner.model.action.assert_not_called()
        self.owner.slot = 2
        with self.assertRaises(Unavailable):
            post(self.owner, "control/add_second_account")
        self.owner.api.accounts.create_secondary.assert_not_called()

    def test_wrong_owner_cannot_redirect_or_send(self):
        for slot in (True, 2, "1", None):
            with self.assertRaises(Unavailable):
                post(self.owner, "control/request_account_contact", slot=slot)
        self.owner.model.action.assert_not_called()
        post(self.owner, "control/request_account_contact", slot=1)
        self.owner.model.action.assert_called_once_with(
            "request_account_contact", {"slot": 1}
        )

    def test_history_snapshot_and_search(self):
        dispatch(
            self.owner,
            {
                "method": "GET",
                "path": "/api/history?contact=x&q=a%2Bb&offset=200&snapshot=7",
            },
        )
        self.owner.model.history.assert_called_once_with("x", "a+b", 200, 7)

    def test_unsupported_routes_and_bodies(self):
        for path in (
            "https://example.org/api/status",
            "//other/api/status",
            "/api/control/start_assistant",
            "/api/control/send_web_draft",
            "/api/dry-run",
        ):
            with self.assertRaises(Unavailable):
                dispatch(self.owner, {"method": "GET", "path": path})
        for path in ("arm", "control/unknown", "control/resume?slot=2"):
            with self.assertRaises(Unavailable):
                post(self.owner, path)
        with self.assertRaises(Unavailable):
            post(self.owner, "control/resume", oversized="x" * 18000)
        with self.assertRaises(Unavailable):
            post(self.queue, "control/resume")
        self.owner.model.action.assert_not_called()

    def test_draft_and_approval_are_separate(self):
        store = self.queue.store
        store.create.return_value = "m"
        post(
            self.queue,
            "draft",
            contact_id="c",
            body="test",
            when="later",
            fold=1,
            request_id="unique",
        )
        store.create.assert_called_once_with("c", "test", "later", 1, "unique")
        store.preview.assert_called_once_with("m")
        post(self.queue, "edit", id="m", body="edited", when="then")
        store.edit.assert_called_once_with("m", "edited", "then", None)
        store.execution_ready.return_value = False
        with self.assertRaises(Unavailable):
            post(self.queue, "arm", id="m", code="test")
        store.arm.assert_not_called()
        store.execution_ready.return_value = True
        store.preview.return_value = dict(account="fixture", contact=dict(phone="test"), body="test", due=100)
        with patch("macOS.communication.check_queue") as check:
            post(self.queue, "arm", id="m", code="test")
            check.assert_called_once_with(store.db, "fixture", "test", "test", 100, "m")
        store.arm.assert_called_once_with("m", "test")
        post(self.queue, "cancel", id="m")
        store.cancel.assert_called_once_with("m")
        self.queue.api.dispatcher.assert_not_called()

    def test_only_dry_run_can_tick(self):
        with self.assertRaises(Unavailable):
            post(self.queue, "tick")
        post(self.queue, "dry-run", dry_run=False)
        self.queue.api.dispatcher.return_value.tick.assert_called_once_with(
            dry_run=True
        )

    def test_reverification_race_cannot_override_disable(self):
        store = self.queue.store
        settings = dict(
            execution_backend="headless", headless_binding={"id": "c"}, safety_epoch=1
        )
        store.get_setting.side_effect = settings.get
        store.sender_lock.return_value = nullcontext(True)
        db = Mock()
        store.connect.return_value = nullcontext(db)
        db.execute.return_value = [
            {"key": k, "value": json.dumps(v)}
            for k, v in dict(settings, safety_epoch=2).items()
        ]
        with self.assertRaises(Unavailable):
            post(self.queue, "headless-enable")
        db.execute.assert_called_once_with("SELECT * FROM settings")
        store._event.assert_not_called()
