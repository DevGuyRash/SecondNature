"""The whole-tree checks of tools/verify.py (former names, docs links, ssot-source) on small trees written for each case."""
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
import verify


def write(base: Path, files: dict):
    for name, text in files.items():
        path = base / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(text if isinstance(text, bytes) else text.encode())


class SourceFingerprint(unittest.TestCase):
    def test_the_packaged_license_is_part_of_source_identity(self):
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder)
            write(base, {"LICENSE": "original license\n", "mods/example.lua": "return true\n"})
            with mock.patch.object(verify, "ROOT", base):
                original = verify.fingerprint()
                write(base, {"LICENSE": "changed license\n"})
                self.assertNotEqual(verify.fingerprint(), original)
                (base / "LICENSE").unlink()
                self.assertNotEqual(verify.fingerprint(), original)
                write(base, {"LICENSE": "original license\n"})
                self.assertEqual(verify.fingerprint(), original)


class FormerNames(unittest.TestCase):
    def run_check(self, files):
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder)
            write(base, files)
            return verify.former_name_findings(base, sorted(files))

    def test_a_path_with_a_former_name_is_found_even_when_the_file_is_empty_or_binary(self):
        first, second = verify.FORMER_NAMES[1], verify.FORMER_NAMES[2]
        found, scanned = self.run_check({f"imports/{first}/empty.txt": b"", f"art/{second}.png": b"\0\1\2", "docs/ok.md": "fine"})
        self.assertEqual(scanned, 3)
        self.assertEqual(len(found), 2, found)
        self.assertTrue(any(f"imports/{first}/empty.txt" in line for line in found))
        self.assertTrue(any(f"art/{second}.png" in line for line in found))

    def test_a_line_with_a_former_name_is_found_and_history_is_skipped(self):
        found, _ = self.run_check({"mods/a.lua": f"-- {verify.FORMER_NAMES[3]}\n", "docs/research/old.md": verify.FORMER_NAMES[0]})
        self.assertEqual(len(found), 1)
        self.assertIn("mods/a.lua:1", found[0])

    def test_nothing_scanned_fails(self):
        found, scanned = self.run_check({})
        self.assertEqual(scanned, 0)
        self.assertTrue(found)


class DocLinks(unittest.TestCase):
    def run_check(self, files):
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder)
            write(base, files)
            return verify.doc_findings(base)[0]

    def test_a_fragment_must_be_a_heading_of_the_page_it_points_to(self):
        found = self.run_check({"docs/index.md": "# Home\n[Page](page.md#missing) [Ok](page.md#the-second-part-1) [Self](#home) [Bad](#nowhere)\n",
                                "docs/page.md": "# Page\n## The second part\n## The second part\n"})
        self.assertEqual(len(found), 2, found)
        self.assertTrue(any("missing" in line for line in found))
        self.assertTrue(any("nowhere" in line for line in found))

    def test_headings_follow_github_anchors(self):
        anchors = verify.heading_anchors("# `Core/Lang`: a *Kit*!\n```\n# not a heading\n```\n## Tail ##\n")
        self.assertEqual(anchors, {"corelang-a-kit", "tail"})


class SsotSource(unittest.TestCase):
    def run_check(self, files):
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder)
            write(base, files)
            return verify.ssot_findings(base)

    def test_compact_distance_direct_item_name_and_inline_clamp_are_found(self):
        found, _ = self.run_check({"A.lua": "local d = math.sqrt((x-o.x-.5)^2+(y-o.y-.5)^2)\n"
                                            "local n = item:getDisplayName()\n"
                                            "local t = math.max(0, math.min(1, share))\n"
                                            "local e = math.sqrt(dx*dx+dy*dy)\n"})
        self.assertEqual(len(found), 4, found)

    def test_valid_code_is_not_found(self):
        found, _ = self.run_check({"A.lua": 'if serial:match("^0+$") then return end\n'
                                            "local ok, line = pcall(function() return reader:readLine() end)\n"
                                            "local ok = pcall(function() return writer:close() end)\n"
                                            "local share = math.min(1, math.max(0, a) / b)\n"
                                            "local lo = math.max(3, math.min(1, x))\n"})
        self.assertEqual(found, [])

    def test_an_exception_covers_one_site_not_the_file(self):
        rule = [(verify.re.compile(r"getRoomDef"), "room", ("A.lua::allowed(",))]
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder)
            write(base, {"A.lua": "allowed(getRoomDef)\nother(getRoomDef)\n"})
            found, _ = verify.ssot_findings(base, rule)
        self.assertEqual(len(found), 1)
        self.assertIn("A.lua:2", found[0])

    def test_no_files_fails(self):
        found, scanned = self.run_check({})
        self.assertEqual(scanned, 0)
        self.assertTrue(found)


if __name__ == "__main__":
    unittest.main()
