import tempfile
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

    def test_metadata_suggestions(self):
        path = self.folder / "fixture.pdf"
        path.write_text("sample" + "@example.org")
        path.chmod(0o644)
        self.assertIn("Documents", "\n".join(inspect(self.folder, "downloads")))
        result = "\n".join(inspect(self.folder, "cloud"))
        self.assertIn("Group or other", result)
        self.assertNotIn("email", result)
        self.assertTrue(path.exists())
