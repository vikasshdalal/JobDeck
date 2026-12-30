"""Synthetic fixtures only. No account, launchd operation or external packet."""
import hashlib
import json
import os
import plistlib
import tempfile
import unittest
from datetime import datetime, timezone, timedelta
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock, patch

from job_manager import JobError
from macOS import diagnostics, desktop, communication


class Operations(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name).resolve()

    def test_scan_and_isolated_copy(self):
        folder = self.root
        sample = folder / "original.txt"
        sample.write_bytes(b"fixture")
        (folder / "copy.txt").write_bytes(sample.read_bytes())
        (folder / "statement.key").write_bytes(sample.read_bytes())
        (folder / "link").symlink_to(sample)
        os.link(sample, folder / "hardlink")
        os.utime(sample, (1, 1))
        report = diagnostics.selected_tree(str(folder), "cleanup")
        self.assertEqual(len(report["pairs"]), 1)
        self.assertEqual(report["bytes"], 7)
        self.assertTrue(report["stale"])
        with patch("os.fdopen", side_effect=AssertionError):
            files = diagnostics.selected_tree(str(folder), "sensitive")
            self.assertEqual(len(files["flags"]), 1)
            initial = diagnostics.selected_tree(str(folder), "watch")
        self.assertNotIn("original.txt", json.dumps(initial))
        self.assertEqual(len(initial["stamps"]), 4)
        sample.write_bytes(b"updated sample")
        self.assertNotEqual(initial["stamps"], diagnostics.selected_tree(str(folder), "watch")["stamps"])
        with patch("tempfile.tempdir", str(folder)):
            before = set(folder.iterdir())
            self.assertIn("Verified 14 bytes", diagnostics.restore_probe(sample))
            self.assertEqual(set(folder.iterdir()), before)
        self.assertEqual(sample.read_bytes(), b"updated sample")
        with self.assertRaises(ValueError):
            diagnostics.restore_probe(folder / "link")
        with self.assertRaises(ValueError):
            diagnostics.selected_tree("/", "sensitive")

    def test_devices_battery_and_opt_in_probe(self):
        def run(*args, **kwargs):
            if "IOUSB" in args:
                self.assertIn("-l",args)
                return 0, plistlib.dumps({"IORegistryEntryChildren":[{"idVendor":1, "idProduct":2,
                            "USB Serial Number":"hidden-fixture", "USB Product Name":"Example"}]}).decode()
            if "AppleSmartBattery" in args:
                return 0, plistlib.dumps([{"DesignCapacity":200,"AppleRawMaxCapacity":180}]).decode()
            if "/sbin/ping" in args:
                return 0, "25.0% packet loss\nround-trip = 1.0/2.5/3.0/0.2 ms"
            return 0, "125.1 4194304 /Applications/Example"
        with patch.object(diagnostics,"run",side_effect=run) as calls:
            result = diagnostics.care_snapshot(self.root, "", False)
            self.assertFalse(any("/sbin/ping" in c.args for c in calls.call_args_list))
            self.assertEqual(result["battery"]["health"], 90)
            self.assertNotIn("hidden-fixture", json.dumps(result))
            self.assertEqual(list(result["usb"].values()), ["Example"])
            self.assertEqual(result["resources"]["Example"], [125,4096])
            result = diagnostics.care_snapshot(self.root, "", True)
            self.assertEqual((result["latency"], result["loss"]), (2.5,25))

    def test_bound_retry(self):
        manager = Mock()
        agent = self.root / "example.plist"
        agent.write_bytes(b"test")
        request = dict(operation="recover", id="sample",
                       digest=hashlib.sha256(agent.read_bytes()).hexdigest())
        job = dict(managed=True, controllable=True, kind="launchd", scope="user",
                   status="loaded", path=str(agent), label="example", lastExit="1")
        for change in [dict(lastExit="0"), dict(lastExit=None), dict(managed=False),
                       dict(scope="system"),dict(running=True),dict(manualRun=True),
                       dict(status="disabled"),dict(archived=True)]:
            manager.get_job.return_value = {**job,**change}
            with self.assertRaises(JobError):
                desktop.dispatch(manager,request)
        manager.get_job.return_value = job
        with self.assertRaises(JobError):
            desktop.dispatch(manager, {**request, "digest":"incorrect"})
        manager._launchctl.assert_not_called()
        manager._service.return_value = "test"
        desktop.dispatch(manager,request)
        manager._launchctl.assert_called_once_with("kickstart","test",timeout=45)

    def test_pocket_rechecks_the_approved_agent(self):
        manager = Mock()
        agent = self.root / "demo.plist"
        agent.write_bytes(b"demo")
        request = dict(operation="pocket_run", id="sample",
                       digest=hashlib.sha256(agent.read_bytes()).hexdigest())
        job = dict(managed=True, controllable=True, kind="launchd", scope="user",
                   status="loaded", path=str(agent), label="example", lastExit="0")
        manager._service.return_value = "example"
        for change in [dict(running=True), dict(manualRun=True), dict(managed=False),
                       dict(scope="system"), dict(status="disabled"), dict(kind="cron")]:
            manager.get_job.return_value = {**job, **change}
            with self.assertRaises(JobError):
                desktop.dispatch(manager,request)
        manager.get_job.return_value = job
        manager._launchctl.assert_not_called()
        desktop.dispatch(manager,request)
        manager._launchctl.assert_called_once_with("kickstart","example",timeout=45)
        agent.write_bytes(b"changed")
        with self.assertRaises(JobError):
            desktop.dispatch(manager,request)
        self.assertEqual(manager._launchctl.call_count,1)

    def test_priority_turns_without_content(self):
        now = datetime.now(timezone.utc)
        turns = {}
        def add(key, offset, direction, text):
            turns[key] = dict(at=now-timedelta(minutes=offset), direction=direction,text=text)
        add(1, 50000, "incoming", "expired?")
        add(2, 230, "incoming", "fixture question?")
        add(3, 218, "incoming", "more detail")
        add(4, 195, "outgoing", "I'll check the fixture")
        add(5, 10, "incoming", "Can you confirm?")
        worker = SimpleNamespace(clock=lambda:now, identities={"a":SimpleNamespace(label="Example")},
                                 store=SimpleNamespace(events=lambda _:turns))
        api = SimpleNamespace(instant=lambda x:x, message_time=lambda e:e["at"],
                              captured_history=lambda x:(x,None))
        result = communication.priorities(worker,api)
        self.assertNotIn("fixture",json.dumps(result))
        self.assertEqual(result["median"],35)
        row = result["rows"][0]
        self.assertTrue(row["commitment"])
        self.assertEqual((row["questions"],row["pending"],row["incoming"]),(1,1,3))
        add(6, 1, "outgoing", "Confirmed")
        self.assertEqual(communication.priorities(worker,api)["rows"][0]["score"],0)
