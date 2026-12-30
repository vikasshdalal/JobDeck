import json
import plistlib
import subprocess
import tempfile
import unittest
from unittest.mock import patch
from pathlib import Path

from job_manager import JobError, JobManager


class FakeCommands:
    def __init__(self):
        self.crontab = ""
        self.loaded = set()
        self.disabled = set()
        self.calls = []
        self.pids = {}
        self.ignore_term = False

    def __call__(self, args, input=None, text=True, capture_output=True, timeout=12):
        self.calls.append(args)
        if args[:2] == ["/usr/bin/crontab", "-l"]:
            if not self.crontab:
                return subprocess.CompletedProcess(
                    args, 1, "", "crontab: no crontab for test"
                )
            return subprocess.CompletedProcess(args, 0, self.crontab, "")
        if args[:2] == ["/usr/bin/crontab", "-"]:
            self.crontab = input
            return subprocess.CompletedProcess(args, 0, "", "")
        if args[:2] == ["/usr/bin/crontab", "-r"]:
            self.crontab = ""
            return subprocess.CompletedProcess(args, 0, "", "")
        if args[:2] == ["/bin/launchctl", "list"]:
            lines = ["PID\tStatus\tLabel"] + [
                str(self.pids.get(label, "-")) + "\t0\t" + label
                for label in sorted(self.loaded)
            ]
            return subprocess.CompletedProcess(args, 0, "\n".join(lines), "")
        if args[:2] == ["/bin/launchctl", "print-disabled"]:
            lines = ['"' + label + '" => disabled' for label in self.disabled]
            return subprocess.CompletedProcess(args, 0, "\n".join(lines), "")
        if args[:2] == ["/bin/launchctl", "print"]:
            label = args[-1].split("/")[-1]
            return subprocess.CompletedProcess(
                args, 0 if label in self.loaded else 113, "", ""
            )
        if args[:2] == ["/bin/launchctl", "bootstrap"]:
            with open(args[-1], "rb") as file:
                self.loaded.add(plistlib.load(file)["Label"])
            return subprocess.CompletedProcess(args, 0, "", "")
        if args[:2] == ["/bin/launchctl", "bootout"]:
            with open(args[-1], "rb") as file:
                self.loaded.discard(plistlib.load(file)["Label"])
            return subprocess.CompletedProcess(args, 0, "", "")
        if args[:2] == ["/bin/launchctl", "disable"]:
            self.disabled.add(args[-1].split("/")[-1])
            return subprocess.CompletedProcess(args, 0, "", "")
        if args[:2] == ["/bin/launchctl", "enable"]:
            self.disabled.discard(args[-1].split("/")[-1])
            return subprocess.CompletedProcess(args, 0, "", "")
        if args[:2] == ["/bin/launchctl", "kill"]:
            if args[2] != "SIGTERM" or not self.ignore_term:
                self.pids.pop(args[-1].split("/")[-1], None)
            return subprocess.CompletedProcess(args, 0, "", "")
        return subprocess.CompletedProcess(args, 0, "", "")


class JobManagerTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.runner = FakeCommands()
        self.manager = JobManager(
            home=self.root / "home",
            data_dir=self.root / "data",
            runner=self.runner,
        )
        self.manager.home.mkdir()

    def test_launchd_create_update_pause_and_enable(self):
        result = self.manager.create_job(
            {
                "kind": "launchd",
                "name": "Backup notes",
                "command": "/usr/bin/true",
                "cwd": str(self.manager.home),
                "schedule": {"type": "interval", "seconds": 3600},
            }
        )
        job = self.manager.get_job(result["id"])
        self.assertEqual(job["name"], "Backup notes")
        self.assertEqual(job["status"], "loaded")
        self.assertEqual(job["schedule"], "Every 1 hour(s)")
        self.assertTrue(Path(job["path"]).exists())

        self.manager.update_job(
            result["id"],
            {
                "name": "Backup notes daily",
                "command": "/usr/bin/printf done",
                "cwd": str(self.manager.home),
                "schedule": {"type": "daily", "time": "08:30"},
            },
        )
        updated = self.manager.get_job(result["id"])
        self.assertEqual(updated["name"], "Backup notes daily")
        self.assertEqual(updated["schedule"], "Daily at 08:30")
        self.assertEqual(updated["command"], "/usr/bin/printf done")

        self.manager.action(result["id"], "stop")
        self.assertEqual(self.manager.get_job(result["id"])["status"], "disabled")
        self.manager.action(result["id"], "start")
        self.assertEqual(self.manager.get_job(result["id"])["status"], "loaded")

    def test_cron_create_pause_enable_and_delete_preserves_other_lines(self):
        self.runner.crontab = "# existing job\n0 1 * * * /usr/bin/true\n"
        result = self.manager.create_job(
            {
                "kind": "cron",
                "name": "Morning check",
                "command": "/usr/bin/date",
                "cwd": str(self.manager.home),
                "schedule": {"expression": "0 9 * * 1-5"},
            }
        )
        job = self.manager.get_job(result["id"])
        self.assertEqual(job["name"], "Morning check")
        self.assertEqual(job["status"], "scheduled")
        self.assertIn("0 1 * * * /usr/bin/true", self.runner.crontab)
        self.manager.action(result["id"], "stop")
        self.assertEqual(self.manager.get_job(result["id"])["status"], "disabled")
        self.manager.action(result["id"], "start")
        self.assertEqual(self.manager.get_job(result["id"])["status"], "scheduled")
        self.manager.action(result["id"], "delete")
        self.assertIsNone(self.manager.get_job(result["id"]))
        self.assertIn("0 1 * * * /usr/bin/true", self.runner.crontab)
        backups = list((self.manager.data_dir / "crontab-backups").glob("*.txt"))
        self.assertTrue(backups)
        self.assertIn("0 1 * * * /usr/bin/true", backups[0].read_text())

    def test_rejects_invalid_schedule_before_creating_files(self):
        with self.assertRaises(JobError):
            self.manager.create_job(
                {
                    "kind": "launchd",
                    "name": "Bad interval",
                    "command": "date",
                    "cwd": str(self.manager.home),
                    "schedule": {"type": "interval", "seconds": 0},
                }
            )
        self.assertFalse(
            self.manager.agent_dir.exists()
            and list(self.manager.agent_dir.glob("*.plist"))
        )
        with self.assertRaises(JobError):
            self.manager.create_job(
                {
                    "kind": "cron",
                    "name": "Bad cron",
                    "command": "date",
                    "cwd": str(self.manager.home),
                    "schedule": {"expression": "99 9 * * *"},
                }
            )

    def test_manual_run_request_is_written_only_for_opted_in_jobs(self):
        result = self.manager.create_job(
            {
                "name": "Timed session",
                "command": "python3 session.py",
                "manualRun": True,
                "cwd": str(self.manager.home),
                "schedule": {"type": "daily", "time": "12:00"},
            }
        )
        job = self.manager.get_job(result["id"])
        plist = plistlib.loads(Path(job["path"]).read_bytes())
        request = Path(plist["EnvironmentVariables"]["JOBDECK_RUN_REQUEST"])
        self.assertFalse(request.exists())
        self.manager.action(
            result["id"],
            "run",
            {"durationSeconds": 150, "switchSeconds": 45, "validateOnly": False},
        )
        payload = json.loads(request.read_text())
        self.assertEqual(payload["mode"], "manual")
        self.assertEqual(payload["durationSeconds"], 150)
        self.assertEqual(payload["validateOnly"], False)
        self.assertEqual(plist["StartCalendarInterval"], {"Hour": 12, "Minute": 0})
        self.assertEqual(plist["ExitTimeOut"], 45)
        with self.assertRaises(JobError):
            self.manager.action(result["id"], "run")
        request.unlink()
        with self.assertRaises(JobError):
            self.manager.action(result["id"], "run", {"durationSeconds": float("nan")})
        self.assertFalse(request.exists())
        self.manager.action(result["id"], "run")
        self.manager.action(result["id"], "stop")
        self.assertFalse(request.exists())

    def test_manual_run_permission_can_be_added_without_changing_the_schedule(self):
        result = self.manager.create_job(
            {
                "name": "Existing",
                "command": "true",
                "cwd": str(self.manager.home),
                "schedule": {"type": "weekly", "weekday": 3, "time": "18:00"},
            }
        )
        self.manager.update_job(
            result["id"],
            {
                "name": "Existing",
                "command": "true",
                "cwd": str(self.manager.home),
                "manualRun": True,
                "schedule": {"type": "weekly", "weekday": 3, "time": "18:00"},
            },
        )
        self.manager.action(result["id"], "run")
        job = self.manager.get_job(result["id"])
        plist = plistlib.loads(Path(job["path"]).read_bytes())
        self.assertEqual(
            plist["StartCalendarInterval"], {"Hour": 18, "Minute": 0, "Weekday": 3}
        )
        self.assertTrue(
            Path(plist["EnvironmentVariables"]["JOBDECK_RUN_REQUEST"]).exists()
        )

    def create_launchd(self):
        return self.manager.create_job(
            {
                "name": "Archive test",
                "command": "true",
                "cwd": str(self.manager.home),
                "schedule": {"type": "weekly", "weekday": 3, "time": "18:00"},
            }
        )["id"]

    def test_stop_current_launchd_run_keeps_schedule_and_agent_loaded(self):
        job_id = self.create_launchd()
        job = self.manager.get_job(job_id)
        original = Path(job["path"]).read_bytes()
        self.runner.pids[job["label"]] = 45678
        self.manager.action(job_id, "stop_run")
        self.assertIn(
            ["/bin/launchctl", "kill", "SIGTERM", self.manager._service(job["label"])],
            self.runner.calls,
        )
        self.assertNotIn(job["label"], self.runner.disabled)
        self.assertIn(job["label"], self.runner.loaded)
        self.assertEqual(Path(job["path"]).read_bytes(), original)
        self.runner.pids[job["label"]] = 45678
        with self.assertRaisesRegex(JobError, "already running"):
            self.manager.action(job_id, "run")
        self.runner.pids.pop(job["label"])
        self.manager.action(job_id, "run")
        self.assertIn(
            ["/bin/launchctl", "kickstart", self.manager._service(job["label"])],
            self.runner.calls,
        )

    def test_launchd_archive_restore_preserves_complete_plist_name_and_logs(self):
        job_id = self.create_launchd()
        job = self.manager.get_job(job_id)
        path = Path(job["path"])
        plist = plistlib.loads(path.read_bytes())
        plist["Nice"] = 10
        plist["EnvironmentVariables"]["CUSTOM"] = "keep me"
        path.write_bytes(plistlib.dumps(plist))
        original = path.read_bytes()
        Path(job["stdout"]).write_text("old output")
        self.manager.action(job_id, "archive")
        self.assertFalse(path.exists())
        self.assertNotIn(job["label"], self.runner.loaded)
        self.assertIn(job["label"], self.runner.disabled)
        archived = self.manager.get_job(job_id)
        self.assertEqual(archived["status"], "archived")
        self.assertEqual(self.manager.read_log(job_id), "old output")
        with self.assertRaises(JobError):
            self.manager.action(job_id, "run")
        with self.assertRaises(JobError):
            self.manager.update_job(job_id, {})
        # A new manager reads the persisted archive after a dashboard restart.
        restarted = JobManager(
            home=self.manager.home, data_dir=self.manager.data_dir, runner=self.runner
        )
        self.assertTrue(restarted.get_job(job_id)["archived"])
        restarted.action(job_id, "restore")
        self.assertEqual(path.read_bytes(), original)
        self.assertEqual(restarted.get_job(job_id)["name"], "Archive test")
        self.assertEqual(restarted.get_job(job_id)["status"], "loaded")
        self.assertNotIn(job["label"], self.runner.disabled)

    def test_restore_paused_launchd_keeps_it_paused_and_does_not_overwrite(self):
        job_id = self.create_launchd()
        job = self.manager.get_job(job_id)
        self.manager.action(job_id, "stop")
        self.manager.action(job_id, "archive")
        path = Path(job["path"])
        path.write_text("a different file")
        with self.assertRaisesRegex(JobError, "already exists"):
            self.manager.action(job_id, "restore")
        self.assertEqual(path.read_text(), "a different file")
        self.assertTrue(self.manager.get_job(job_id)["archived"])
        path.unlink()
        self.manager.action(job_id, "restore")
        self.assertEqual(self.manager.get_job(job_id)["status"], "disabled")
        self.assertNotIn(job["label"], self.runner.loaded)

    def test_archive_cron_restore_keeps_other_entries_and_paused_state(self):
        self.runner.crontab = "# user comment\n0 1 * * * /usr/bin/true\n"
        job_id = self.manager.create_job(
            {
                "kind": "cron",
                "name": "Cron archive",
                "command": "echo hello",
                "cwd": str(self.manager.home),
                "schedule": {"expression": "0 9 * * 1-5"},
            }
        )["id"]
        self.manager.action(job_id, "stop")
        original = self.runner.crontab
        self.manager.action(job_id, "archive")
        self.assertEqual(
            self.runner.crontab, "# user comment\n0 1 * * * /usr/bin/true\n"
        )
        self.assertEqual(self.manager.get_job(job_id)["status"], "archived")
        self.manager.action(job_id, "restore")
        self.assertEqual(self.runner.crontab, original)
        self.assertEqual(self.manager.get_job(job_id)["status"], "disabled")
        self.assertEqual(self.manager.get_job(job_id)["name"], "Cron archive")

    def test_stale_pid_is_not_reported_or_signaled(self):
        job_id = self.manager.create_job(
            {
                "kind": "cron",
                "name": "Old run",
                "command": "true",
                "cwd": str(self.manager.home),
                "schedule": {"expression": "0 9 * * *"},
            }
        )["id"]
        state_path = (
            self.manager.data_dir / "run-state" / (job_id.split(":")[1] + ".json")
        )
        state_path.parent.mkdir()
        state_path.write_text(json.dumps({"pid": 1234, "started": "old identity"}))
        with (
            patch("process_state.process_started", return_value="different identity"),
            patch("job_manager.os.kill") as kill,
        ):
            self.assertFalse(self.manager.get_job(job_id)["running"])
            self.manager.action(job_id, "stop_run")
            kill.assert_not_called()

    def test_stop_escalates_after_grace_period_without_disabling_schedule(self):
        job_id = self.create_launchd()
        job = self.manager.get_job(job_id)
        self.runner.pids[job["label"]] = 45678
        self.runner.ignore_term = True
        with patch("job_manager.time.monotonic", side_effect=[0, 10]):
            self.manager.action(job_id, "stop_run")
        self.assertIn(
            ["/bin/launchctl", "kill", "SIGKILL", self.manager._service(job["label"])],
            self.runner.calls,
        )
        self.assertEqual(self.manager.get_job(job_id)["status"], "loaded")
        self.assertNotIn(job["label"], self.runner.disabled)

    def test_failed_archive_keeps_configuration_and_original_enabled_state(self):
        job_id = self.create_launchd()
        job = self.manager.get_job(job_id)
        original = Path(job["path"]).read_bytes()

        def fail_bootout(args, **kwargs):
            if args[:2] == ["/bin/launchctl", "bootout"]:
                return subprocess.CompletedProcess(args, 1, "", "shutdown failed")
            return self.runner(args, **kwargs)

        self.manager.runner = fail_bootout
        with self.assertRaisesRegex(JobError, "Archive failed"):
            self.manager.action(job_id, "archive")
        self.assertEqual(Path(job["path"]).read_bytes(), original)
        self.assertEqual(self.manager.get_job(job_id)["status"], "loaded")
        self.assertFalse(self.manager._archives())


if __name__ == "__main__":
    unittest.main()
