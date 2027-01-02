"""Native-only startup and compatibility checks without launching user jobs."""

import json
import plistlib
import subprocess
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

from macOS.desktop import dispatch
from job_manager import JobError

BUNDLE = Path(__file__).resolve().parents[1] / "dist/Jobdeck.app"


class NativeStartupTests(unittest.TestCase):
    @unittest.skipUnless(BUNDLE.exists(), "Build the app before checking its contents")
    def test_native_entrypoint_and_launch_only_link(self):
        contents = BUNDLE / "Contents"
        info = plistlib.loads((contents / "Info.plist").read_bytes())
        self.assertEqual(info["CFBundleExecutable"], "Jobdeck")
        self.assertEqual((contents / "Resources/neural_voice.py").read_bytes(), (Path(__file__).resolve().parents[1] / "macOS/neural_voice.py").read_bytes())
        self.assertTrue((contents / "MacOS/JobdeckExchange").is_file())
        self.assertEqual(info["CFBundleShortVersionString"], "10.0.1")
        self.assertEqual(info["CFBundleURLTypes"][0]["CFBundleURLSchemes"], ["jobdeck"])
        self.assertEqual(
            {p.name for p in (contents / "Resources/engine").iterdir()},
            {
                "diagnostics.py",
                "inspections.py",
                "desktop.py",
                "sentinel.py",
                "process_state.py",
                "job_manager.py",
                "cron_runner.py",
            },
        )
        with zipfile.ZipFile(contents / "Resources/python311.zip") as runtime:
            self.assertFalse(
                any(name.startswith("_sysconfigdata_") for name in runtime.namelist())
            )
            for name in runtime.namelist():
                self.assertFalse(b"/Users/" in runtime.read(name), name)
        self.assertFalse((contents / "Resources/static").exists())
        result = subprocess.run(
            [contents / "MacOS/JobdeckEngine"],
            input='{"operation":"probe"}',
            text=True,
            capture_output=True,
            check=True,
            timeout=10,
        )
        self.assertEqual(json.loads(result.stdout), {"error": "Unknown request."})

    def test_native_transport_passes_manual_session_options(self):
        with patch("macOS.desktop.JobManager", autospec=True) as manager:
            opts = {"durationSeconds": 260, "switchSeconds": 70, "validateOnly": True}
            manager.action.return_value = "started"
            result = dispatch(
                manager,
                {
                    "operation": "action",
                    "action": "run",
                    "id": "launchd:user:fixture",
                    "runOptions": opts,
                },
            )
            manager.action.assert_called_once_with("launchd:user:fixture", "run", opts)
            self.assertEqual(result["message"], "started")
            with self.assertRaises(JobError):
                dispatch(manager, {"operation": "serve"})
