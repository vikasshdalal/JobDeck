import io
import json
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from job_manager import JobError, JobManager
from macOS.desktop import dispatch, main
from test_job_manager import FakeCommands

BUNDLE = Path(__file__).resolve().parents[1] / "dist/Jobdeck.app"


class DesktopTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.runner = FakeCommands()
        self.launcher = [
            "/Local Apps/Jobdeck.app/Contents/MacOS/JobdeckEngine",
            "--cron",
        ]
        self.manager = JobManager(
            home=self.root,
            runner=self.runner,
            cron_launcher=self.launcher,
            desktop=True,
        )

    def create(self, kind="launchd"):
        req = {
            "operation": "create",
            "job": {
                "name": "Fixture",
                "command": "printf test",
                "cwd": str(self.root),
                "kind": kind,
                "schedule": {"type": "login", "expression": "0 1 * * *"},
            },
        }
        return dispatch(self.manager, req)["id"]

    def test_login_schedule_and_archive_round_trip(self):
        key = self.create()
        self.assertEqual(self.manager.get_job(key)["scheduleData"], {"type": "login"})
        for action, status in [
            ("stop", "disabled"),
            ("archive", "archived"),
            ("restore", "disabled"),
        ]:
            dispatch(self.manager, {"operation": "action", "id": key, "action": action})
            self.assertEqual(self.manager.get_job(key)["status"], status)

    def test_unicode_job_from_finder_with_ascii_stdin(self):
        name = "Résumé · Lunch 12–1 PM 🕐"
        request = {
            "operation": "create",
            "job": {
                "name": name,
                "command": "printf test",
                "cwd": str(self.root),
                "kind": "launchd",
                "schedule": {"type": "login"},
            },
        }
        raw = json.dumps(request, ensure_ascii=False).encode("utf-8")
        stream = io.TextIOWrapper(
            io.BytesIO(raw), encoding="ascii", errors="surrogateescape"
        )
        with (
            patch("macOS.desktop.JobManager", return_value=self.manager),
            patch("sys.stdin", stream),
            patch("sys.stdout", new_callable=io.StringIO) as out,
        ):
            self.assertEqual(main(), 0)
            key = json.loads(out.getvalue())["id"]
        job = self.manager.get_job(key)
        self.assertEqual(self.manager._launchd_metadata()[job["label"]], name)

    def test_legacy_name_is_recovered_without_changing_job(self):
        key = self.create()
        job = self.manager.get_job(key)
        broken = "Lunch · 12–1 PM".encode().decode("ascii", "surrogateescape")
        self.manager._save_launchd_metadata({job["label"]: broken})
        reply = dispatch(self.manager, {"operation": "inventory"})
        json.dumps(reply, ensure_ascii=False).encode("utf-8")
        restored = next(j for j in reply["jobs"] if j["id"] == key)
        self.assertEqual(restored, dict(job, name="Lunch · 12–1 PM"))
        self.assertEqual(self.manager._launchd_metadata()[job["label"]], broken)
        self.assertEqual(JobManager._display_name("A\udcffB\ud800"), "A�B�")
        with self.assertRaises(JobError):
            JobManager._validate_name(broken)

    def test_dashboard_shows_launchd_when_cron_denied(self):
        key = self.create()
        with patch.object(
            self.manager, "_crontab", side_effect=JobError("access denied")
        ):
            result = dispatch(self.manager, {"operation": "inventory"})
            self.assertIn("access denied", result["warning"])
            self.assertIn(key, [j["id"] for j in result["jobs"]])
            with self.assertRaises(JobError):
                self.create("cron")
            self.assertEqual(self.manager._cron_metadata(), {})

    def test_scheduler_and_run_now_use_bundle(self):
        key = self.create("cron")
        command = shlex.split(self.runner.crontab.splitlines()[-1])[5:]
        self.assertEqual(command, self.launcher + [key.split(":")[1]])
        with patch("job_manager.subprocess.Popen") as popen:
            dispatch(self.manager, {"operation": "action", "id": key, "action": "run"})
            self.assertEqual(popen.call_args.args[0], command)

    def test_log_access_and_invalid_requests(self):
        key = self.create()
        path = Path(self.manager.get_job(key)["stderr"])
        path.write_text("fixture errors")
        req = {"operation": "logs", "id": key, "stream": "stderr"}
        self.assertEqual(dispatch(self.manager, req)["text"], "fixture errors")
        for payload in [dict(req, stream="other"), {"operation": "other"}]:
            with self.assertRaises(JobError):
                dispatch(self.manager, payload)

    @unittest.skipUnless(
        BUNDLE.exists(), "Build Jobdeck.app to run the relocation check"
    )
    def test_relocated_app_can_run_cron_without_external_python(self):
        folder = self.root / "App Folder/Jobdeck.app"
        shutil.copytree(BUNDLE, folder)
        exe = folder / "Contents/MacOS/JobdeckEngine"
        key = "1" * 32
        directory = self.root / ".local/share/mac-job-dashboard"
        directory.mkdir(parents=True)
        log = directory / "fixture.log"
        (directory / "cron-jobs.json").write_text(
            json.dumps(
                {
                    key: {
                        "log": str(log),
                        "command": "/usr/bin/printf desktop-ok",
                        "cwd": str(self.root),
                    }
                }
            )
        )
        env = {
            "HOME": str(self.root),
            "PATH": "/usr/bin:/bin",
            "PYTHONHOME": "/missing",
        }
        result = subprocess.run(
            [exe, "--cron", key], cwd=self.root, env=env, timeout=10
        )
        self.assertEqual(result.returncode, 0)
        self.assertEqual(log.read_text(), "desktop-ok")
        self.assertFalse((directory / "run-state" / (key + ".json")).exists())
        bad = subprocess.run(
            [exe, "--cron", "../bad"], cwd=self.root, env=env, timeout=10
        )
        self.assertEqual(bad.returncode, 2)


if __name__ == "__main__":
    unittest.main()
