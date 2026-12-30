"""Isolated conversation review. All contacts and events are synthetic."""
from datetime import datetime, timedelta
import json
from pathlib import Path
import sqlite3
import sys
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest
from unittest.mock import patch
from zoneinfo import ZoneInfo

from macOS import communication as adapter


class ReviewTests(unittest.TestCase):
    def setUp(self):
        self.now = datetime(2026, 4, 8, 12, tzinfo=ZoneInfo("UTC"))
        self.history = {}
        self.events = []
        self.worker = SimpleNamespace(
            clock=lambda: self.now, zone=self.now.tzinfo,
            identities={"test": SimpleNamespace(label="Example", account="A", address="B")},
            store=SimpleNamespace(events=lambda _: self.events),
            state=lambda _: dict(hold=False, paused=False, reserved=set(), processed=set()))
        self.api = SimpleNamespace(
            captured_history=lambda _: (self.history, None),
            message_time=lambda item: item["at"], instant=lambda date: date)

    def add(self, minutes, text, direction="incoming", kind="text"):
        self.history[len(self.history)] = dict(
            at=self.now-timedelta(minutes=minutes), text=text, direction=direction, kind=kind)

    def test_radar_and_edits(self):
        for age in [15000, 14000, 13000]:
            self.add(age, "private?")
            self.add(age-20, "answered", "outgoing")
        self.add(180, "Waiting?")
        self.events.extend([
            dict(kind="web_draft_edited", recorded_at=self.now),
            dict(kind="live_generation_started", recorded_at=self.now-timedelta(hours=20))])
        row = adapter.priorities(self.worker, self.api)["rows"][0]
        self.assertTrue(row["delayed"])
        self.assertEqual((row["typical"], row["prior"], row["recent"]), (20, 6, 1))
        self.worker.identities["test"].account = "other"
        self.assertNotEqual(row["token"], adapter.priorities(self.worker, self.api)["rows"][0]["token"])
        report = adapter.analytics(self.worker, self.api)
        self.assertEqual(report["days"][0]["edits"], 1)
        self.assertEqual(report["days"][1]["later"], 1)
        self.assertEqual(sum(d["answered"] for d in report["days"]), 3)
        self.assertEqual(sum(d["waitMinutes"] for d in report["days"]), 60)
        self.assertNotIn("private", json.dumps([row, report]))

    def test_follow_up_excludes_partial_days_and_duplicate_incoming(self):
        self.add(3100, "First question")
        self.add(3000, "Response", "outgoing")
        self.add(2900, "Thanks")
        self.add(2899, "Thanks again")
        self.add(200, "Today", "outgoing")
        report = adapter.analytics(self.worker, self.api)
        self.assertEqual(sum(d["observed"] for d in report["days"]), 1)
        self.assertEqual(sum(d["continued"] for d in report["days"]), 1)
        self.assertEqual(sum(d["answered"] for d in report["days"]), 2)

    def test_selected_only(self):
        self.add(50000, "I will call later", "outgoing")
        self.add(120, "Answered?")
        self.add(90, "I'll send the notes", "outgoing")
        self.add(80, "Update", "outgoing")
        self.add(75, "Can you confirm?")
        self.add(50, "reaction", "outgoing", "reaction")
        self.add(20, "A"*600)
        self.add(-5, "future")
        with self.assertRaises(adapter.Unavailable):
            adapter.catchup(self.worker, self.api, "different")
        result = adapter.catchup(self.worker, self.api, "test")
        self.assertEqual((result["questions"], result["count"]), (1, 2))
        self.assertEqual(result["highlights"][0]["text"], "Can you confirm?")
        self.assertEqual(len(result["latest"][0]["text"]), 200)
        self.assertEqual([p["text"] for p in result["promises"]], ["I'll send the notes"])

    def test_queue_scope_and_boundary(self):
        with TemporaryDirectory() as folder:
            path = Path(folder)/"queue.sqlite3"
            with self.assertRaises(adapter.Unavailable):
                adapter.check_queue(path, "A", "B", "ok", 1000)
            db = sqlite3.connect(path)
            db.executescript("""
                CREATE TABLE contacts(id,phone);
                INSERT INTO contacts VALUES(1,'B');
                CREATE TABLE messages(id,account,contact_id,body,due,state,updated);
                INSERT INTO messages VALUES('id','A',1,'See  You',1000,'armed',900);
                INSERT INTO messages VALUES('old','A',1,'ok',1000,'cancelled',900);
            """)
            db.close()
            with self.assertRaises(adapter.Unavailable):
                adapter.check_queue(path, "A", "B", " see YOU ", 1600)
            adapter.check_queue(path, "C", "B", "see you", 1000)
            adapter.check_queue(path, "A", "C", "see you", 1000)
            adapter.check_queue(path, "A", "B", "see you", 1601)
            adapter.check_queue(path, "A", "B", "ok", 1000)

    def test_preflight(self):
        module = SimpleNamespace(saved_drafts=lambda _: {1: dict(revision=2, text="Hello there")})
        data = dict(contact_id="test", draft_id=1, revision=1)
        with TemporaryDirectory() as folder, patch.object(adapter, "REPOS", Path(folder)), \
                patch.dict(sys.modules, {"conversation_assistant.web_drafts": module}):
            with self.assertRaises(adapter.Unavailable):
                adapter.check_reply(self.worker, self.api, data)
            data["revision"] = 2
            self.add(11, "Hello THERE", "outgoing")
            adapter.check_reply(self.worker, self.api, data)
            self.add(2, "hello   there", "outgoing")
            with self.assertRaises(adapter.Unavailable):
                adapter.check_reply(self.worker, self.api, data)
