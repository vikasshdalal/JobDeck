import tempfile
import unittest
from pathlib import Path

from macOS.diagnostics import atlas
from macOS.import_atlas import build_index


class RegionTests(unittest.TestCase):
    def test_aggregates_and_local_exclusions(self):
        with tempfile.TemporaryDirectory() as work:
            index = Path(work) / "regions.sqlite"
            raw = "\n".join("n*->" + peer + ":443" for peer in (
                "127.0.0.1", "10.0.0.1", "invalid", "8.8.8.8",
                "[::ffff:8.8.8.8]", "[2606:4700:4700::1111]", "1.1.1.1",
            ))
            self.assertEqual(atlas(raw, index), ["4 external · no offline index · all unmapped"])
            csv = Path(work) / "input.csv"
            csv.write_text("network,latitude,longitude\n8.0.0.0/8,0,0\n"
                           "8.8.8.0/24,12,22\n2606:4700::/32,11,21\n")
            build_index([csv], index)
            expected = ["4 external · 1 regions · 1 unmapped", "10,20,3"]
            self.assertEqual(atlas(raw, index), expected)
            csv.write_text("network,latitude,longitude\n8.8.8.0/24,190,1\n")
            with self.assertRaises(ValueError):
                build_index([csv], index)
            self.assertEqual(atlas(raw, index), expected)
