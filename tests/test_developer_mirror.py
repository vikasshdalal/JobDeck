import os
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from developer_mirror import mirror


class DeveloperMirrorTests(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.src = Path(tmp.name) / "source"
        self.dst = Path(tmp.name) / "mirror"
        self.src.mkdir()
        self.dst.mkdir()
        self.other = Path(tmp.name) / "outside"
        self.other.write_text("untouched")

    def test_base_incremental_and_removal(self):
        (self.src / ".hidden").write_text("first")
        (self.src / "empty").mkdir()
        (self.src / "link").symlink_to("../outside")
        mirror(self.src, self.dst)
        self.assertEqual((self.dst / ".hidden").read_text(), "first")
        self.assertEqual(os.readlink(self.dst / "link"), "../outside")
        self.assertTrue((self.dst / "empty").is_dir())
        with patch("developer_mirror.transfer", side_effect=AssertionError):
            mirror(self.src, self.dst)
        (self.src / "empty").rmdir()
        (self.src / ".hidden").write_text("second")
        (self.src / "link").rename(self.src / "renamed")
        mirror(self.src, self.dst)
        self.assertEqual((self.dst / ".hidden").read_text(), "second")
        self.assertEqual(set(os.listdir(self.dst)), {".hidden", "renamed"})
        self.assertEqual(self.other.read_text(), "untouched")

    def test_failed_verification_keeps_old_files(self):
        (self.src / "file").write_text("new content")
        (self.dst / "file").write_text("old")
        (self.dst / "extra").touch()
        with patch("developer_mirror.equal_bytes", return_value=False):
            with self.assertRaises(RuntimeError):
                mirror(self.src, self.dst)
        self.assertEqual((self.dst / "file").read_text(), "old")
        self.assertTrue((self.dst / "extra").exists())

    def test_refuse_empty_source_or_linked_root(self):
        with self.assertRaises(RuntimeError):
            mirror(self.src, self.dst)
        (self.src / "file").touch()
        self.dst.rmdir()
        self.dst.symlink_to(self.other.parent)
        with self.assertRaises(RuntimeError):
            mirror(self.src, self.dst)
