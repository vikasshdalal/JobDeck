"""Inventory and policy regressions with no external services or private data."""

import plistlib
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from job_manager import JobManager
from macOS import learner


class EfficiencyTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()

    def test_service_table_requires_unambiguous_complete_section(self):
        parse = JobManager._service_table
        header = "system = {\n services = {\n"
        self.assertEqual(parse(header + " 27 0 one\n 0 - two\n }\n 9 0 other"),
                         {"one": 27, "two": None})
        for bad in ["12 0 one\n", "12 0 one\n3 0 one\n}", "x 0 one\n}", "123\n}"]:
            self.assertEqual(parse(header + bad), {})

    def test_only_unknown_services_need_individual_lookups(self):
        lookups = []

        def run(args, **kwargs):
            out = ""
            if args[1] == "print":
                lookups.append(args[-1])
                if args[-1] == "system":
                    out = "services = {\n 15 0 alpha\n 0 0 beta\n}"
                elif args[-1] == "system/gamma":
                    out = "state = running\npid = 44\n"
            return subprocess.CompletedProcess(args, 0, out, "")

        manager = JobManager(home=self.root, runner=run)
        files = []
        for label in ("alpha", "beta", "gamma"):
            path = self.root / (label + ".plist")
            path.write_bytes(plistlib.dumps({"Label": label}))
            files.append(path)
        with patch.object(Path, "is_dir", return_value=True), patch.object(
            Path, "glob", lambda d, pat: files if d.name == "LaunchDaemons" else []
        ):
            jobs = manager.list_launchd()
        self.assertEqual(lookups, ["system", "system/gamma"])
        self.assertEqual([(j["status"], j["pid"]) for j in jobs],
                         [("running", 15), ("loaded", None), ("running", 44)])

    def test_bad_agent_does_not_hide_healthy_jobs(self):
        def run(args, **kwargs):
            return subprocess.CompletedProcess(args, 0, "", "")

        manager = JobManager(home=self.root, runner=run)
        folder = manager.agent_dir
        folder.mkdir(parents=True, exist_ok=True)
        for i, data in enumerate([[], {"Label": "bad", "ProgramArguments": 3},
                                 {"Label": "bad", "StartCalendarInterval": {"Hour": "nine"}},
                                 {"Label": "bad", "StartInterval": -1}, {"metadata": 1},
                                 {"Label": "valid"}]):
            (folder / f"{i}.plist").write_bytes(plistlib.dumps(data))
        (folder / "broken.plist").write_bytes(b"<?xml version='1.0'?><plist><dict>")
        original = Path.glob
        with patch.object(Path, "glob", lambda d, pat: original(d, pat) if d == folder else []):
            jobs = manager.list_jobs()
        self.assertEqual([job["label"] for job in jobs], ["valid"])
        self.assertIn("Skipped 5", manager.cron_warning)

    def test_reuse_depends_on_slot_order_outcome_and_reset(self):
        rows = [[i % 4, 0, 0, 1, i % 5] for i in range(40)]
        data = dict(slot=1, samples=rows)
        with patch.object(learner, "train", wraps=learner.train) as train:
            expected = learner.update("/train", data, self.root)
            self.assertEqual(learner.update("/train", data, self.root), expected)
            self.assertEqual(train.call_count, 1)
            learner.update("/train", dict(data, slot=2), self.root)
            rows.reverse()
            learner.update("/train", data, self.root)
            rows[-1][-1] = 1
            learner.update("/train", data, self.root)
            learner.update("/reset", {}, self.root)
            learner.update("/train", data, self.root)
            self.assertEqual(train.call_count, 5)
            rows[0][0] = "invalid"
            with self.assertRaises(ValueError):
                learner.update("/train", data, self.root)
