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
