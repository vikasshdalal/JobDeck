import os
import time
import tempfile
from unittest.mock import patch

from macOS import diagnostics
import unittest
from pathlib import Path

from macOS.inspections import inspect


class ReviewTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.folder = self.root / "project"
        self.folder.mkdir()

    def test_secrets_are_categories_only(self):
        marker = "sample_value_0123456789"
        (self.folder / "fixture.txt").write_text("password" + " = " + marker)
        (self.folder / ".env").write_text(marker)
        (self.folder / "image.bin").write_bytes(b"\x00password = hiddenValue23")
        (self.folder / "big").write_bytes(b"x" * 524289)
        answer = "\n".join(inspect(self.folder, "release"))
        self.assertIn("credential assignment", answer)
        self.assertIn("Sensitive filename", answer)
        self.assertNotIn(marker, answer)
        self.assertNotIn("hiddenValue23", answer)
        self.assertIn("3 skipped", answer)

    def test_links_excluded(self):
        outside = self.root / "outside"
        outside.write_text("sample" + "@example.org")
        (self.folder / "link").symlink_to(outside)
        (self.folder / "hardlink").hardlink_to(outside)
        answer = "\n".join(inspect(self.folder, "personal"))
        self.assertNotIn("email", answer)
        self.assertIn("2 skipped", answer)
        with self.assertRaises(ValueError):
            inspect(self.root / "bad", "personal")

    def test_no_project_execution(self):
        (self.folder / ".git").mkdir()
        (self.folder / ".git/HEAD").write_text("ref: refs/heads/main")
        (self.folder / "Package.swift").write_text("invalid")
        (self.folder / "test.log").write_text("error: example")
        report = "\n".join(inspect(self.folder, "developer"))
        self.assertIn("Git branch", report)
        self.assertIn("No adjacent lock", report)
        self.assertIn("Failure cue", report)
        (self.folder / "Package.resolved").touch()
        self.assertIn("lock present", "\n".join(inspect(self.folder, "developer")))

    def test_download_review_prioritizes_older_large_files(self):
        for i in range(130):
            (self.folder / f"new-{i}.zip").touch()
        old = self.folder / "older.dmg"
        old.write_bytes(b"a" * 128)
        stamp = time.time() - 70 * 86400
        os.utime(old, (stamp, stamp))
        with patch("macOS.inspections.read_small", side_effect=AssertionError):
            report = "\n".join(inspect(self.folder, "downloads"))
        self.assertIn("Files aged 60 days or more · 1", report)
        self.assertIn("Showing 120 of 131", report)
        self.assertIn("older.dmg", report)
        self.assertLess(report.index("older.dmg"), report.index("new-"))

    def test_review_reports_coverage_and_redacts_filename(self):
        name = "review" + "@example.org"
        token = "fictional" * 4
        (self.folder / name).write_text("Authorization: " + "Bearer " + token)
        (self.folder / "settings").write_text("https://" + "demo:" + token + "@example.org")
        (self.folder / ".netrc").write_text(token)
        (self.folder / "packed").write_bytes(b"\x00")
        (self.folder / "large").write_bytes(b"x" * 524289)
        for mode in ("release", "personal"):
            report = "\n".join(inspect(self.folder, mode))
            self.assertIn("authorization header", report)
            self.assertIn("embedded credentials", report)
            self.assertIn("binary 1", report)
            self.assertIn("over 512 KiB 1", report)
            self.assertIn("sensitive names 1", report)
            self.assertIn("[redacted name]", report)
            self.assertNotIn(name, report)
            self.assertNotIn(token, report)

    def test_cloud_writable_and_hidden_without_contents(self):
        child = self.folder / "local"
        child.mkdir()
        child.chmod(0o770)
        file = child / "entry"
        file.touch()
        file.chmod(0o622)
        with patch("macOS.inspections.read_small", side_effect=AssertionError):
            report = "\n".join(inspect(self.folder, "cloud"))
        self.assertIn("Folder writable", report)
        self.assertIn("File writable", report)

    def test_manifests_and_operations(self):
        (self.folder / "Pipfile").touch()
        (self.folder / "Pipfile.lock").touch()
        repo = self.folder / ".git"
        repo.mkdir()
        (repo / "HEAD").write_text("ref: refs/heads/demo")
        (repo / "CHERRY_PICK_HEAD").touch()
        report = "\n".join(inspect(self.folder, "developer"))
        self.assertIn("lock present", report)
        self.assertIn("CHERRY_PICK_HEAD", report)

    def test_ranked_processes_round_after_grouping(self):
        rows = [f"0.0 1048576 /demo/Memory{i}" for i in range(22)]
        rows.extend(["11.6 700 /demo/Worker"] * 2)
        def fixture(*args, **kwargs):
            return (0, "\n".join(rows)) if args[0] == "/bin/ps" else (1, "")
        with patch.object(diagnostics, "run", side_effect=fixture):
            result = diagnostics.care_snapshot(self.root, "", False)
        self.assertEqual(result["resources"]["Worker"], [23, 1])
        self.assertIn("Memory0", result["resources"])

    def test_metadata_suggestions(self):
        path = self.folder / "fixture.pdf"
        path.write_text("sample" + "@example.org")
        path.chmod(0o644)
        self.assertIn("Documents", "\n".join(inspect(self.folder, "downloads")))
        result = "\n".join(inspect(self.folder, "cloud"))
        self.assertIn("Group or other", result)
        self.assertNotIn("email", result)
        self.assertTrue(path.exists())
