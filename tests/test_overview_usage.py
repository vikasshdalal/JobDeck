"""Synthetic journal entries only. No local accounts or messages required."""

import json
from datetime import datetime
from types import SimpleNamespace
from unittest import TestCase
from unittest.mock import Mock
from zoneinfo import ZoneInfo

from macOS.communication import account_usage


class OverviewUsageTests(TestCase):
    def setUp(self):
        self.logs = {"first": [], "second": []}
        self.now = "2026-12-29T05:05:00+00:00"
        zone = ZoneInfo("America/Toronto")
        self.worker = SimpleNamespace(
            identities=self.logs,
            store=SimpleNamespace(events=self.logs.get),
            zone=zone,
            clock=lambda: self.now,
            contact_limit=2,
            total_limit=3,
            _today_count=lambda events: sum(
                datetime.fromisoformat(e["recorded_at"]).astimezone(zone).date()
                == datetime.fromisoformat(self.now).astimezone(zone).date()
                for e in events
            ),
        )
        self.api = SimpleNamespace(
            instant=datetime.fromisoformat,
            captured_history=lambda events: (
                {e["id"]: e for e in events if e["kind"] == "captured_message"},
                0,
            ),
            message_time=lambda record: (
                datetime.fromisoformat(record["stamp"]) if record.get("stamp") else None
            ),
            preferences=lambda events, limit: {"daily_limit": 1},
        )

    def event(self, kind, owner="first", time=None, **data):
        self.logs[owner].append(dict(kind=kind, recorded_at=time or self.now, **data))

    def test_counts_distinct_messages_without_text_or_contact_identifiers(self):
        self.event(
            "captured_message",
            id="a",
            stamp=self.now,
            direction="incoming",
            text="private",
        )
        self.event(
            "captured_message",
            id="a",
            stamp=self.now,
            direction="incoming",
            text="private",
        )
        self.event(
            "captured_message",
            id="a",
            owner="second",
            stamp=self.now,
            direction="outgoing",
        )
        self.event("captured_message", id="b", direction="incoming")
        self.event(
            "captured_message",
            id="c",
            stamp="2026-12-29T04:59:59+00:00",
            direction="incoming",
        )
        out = account_usage(self.worker, self.api)
        self.assertEqual((out["records"], out["incoming"], out["outgoing"]), (4, 1, 1))
        self.assertNotIn("private", json.dumps(out))
        self.assertNotIn("first", json.dumps(out))

    def test_local_midnight_failed_attempts_and_separate_per_chat_caps(self):
        self.event("live_generation_started", time="2026-12-29T04:59:59+00:00")
        self.event("live_generation_started", time="2026-12-29T05:00:00+00:00")
        self.event("live_generation_started")
        self.event("live_send_reserved", owner="second")
        self.event("live_send_verified", owner="second")
        self.event("scheduled_send")
        out = account_usage(self.worker, self.api)
        self.assertEqual(
            (out["used"], out["limit"], out["sent"], out["capped"]), (2, 3, 1, 2)
        )
        self.assertEqual(out["day"], "2026-12-29")
        self.now = "2026-12-30T05:00:00+00:00"
        out = account_usage(self.worker, self.api)
        self.assertEqual((out["used"], out["sent"], out["capped"]), (0, 0, 0))

    def test_midnight_during_read_is_unavailable(self):
        self.worker.clock = Mock(
            side_effect=["2026-07-15T03:59:59+00:00", "2026-07-15T04:00:00+00:00"]
        )
        self.assertIsNone(account_usage(self.worker, self.api))
