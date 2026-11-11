#!/usr/bin/env python3
"""Check the shipped community data, then the importer's untrusted boundaries."""

import argparse
import csv
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[2]
TOOL = ROOT / "tools/fetch_community_snapshot.py"
sys.dont_write_bytecode = True
SPEC = importlib.util.spec_from_file_location("community_importer", TOOL)
IMPORTER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(IMPORTER)
DEST = IMPORTER.DEST


def contents(directory):
    return {path.relative_to(directory).as_posix(): path.read_bytes()
            for path in directory.rglob("*") if path.is_file()}


class CommunitySourcesTests(unittest.TestCase):
    def test_shipped_data_is_passive_attributed_unlocated_and_hash_verified(self):
        registry = json.loads((DEST / "manifest.json").read_text())
        manifest = next(value for value in registry["providers"] if value["providerId"] == "pkszth")
        self.assertEqual(manifest["segments"], ["media/knoxatlas/pkszth.json"])
        self.assertFalse(manifest["runtimeNetwork"])
        self.assertFalse(manifest["compatibility"]["verified"])
        data = json.loads((DEST / "pkszth.json").read_text())
        self.assertEqual(len(data["records"]), 794)
        self.assertEqual(sum(len(value["properties"]["publishedRows"]) for value in data["records"]), 810)
        for value in data["records"]:
            self.assertEqual(value["kind"], "reference")
            self.assertNotIn("point", value)
            self.assertEqual(value["properties"]["license"], "CC BY-NC-SA 4.0")
            self.assertEqual(value["properties"]["sourceCommit"], IMPORTER.COMMIT)
            self.assertTrue(all("point" not in claim for claim in value["claims"]))
        hashes = json.loads((DEST / "hashes.json").read_text())["files"]
        for name, expected in hashes.items():
            body = (DEST / name).read_bytes()
            self.assertEqual(hashlib.sha256(body).hexdigest(), expected["sha256"], name)
            self.assertEqual(len(body), expected["bytes"], name)
        self.assertIn(b"Treasure hunt event c 2024 by tanpOpO is licensed under CC BY-NC-SA 4.0",
                      (DEST / "licenses/PKSZ-publisher-README.txt").read_bytes())
        self.assertIn(b"Section 8 -- Interpretation.", (DEST / "licenses/CC-BY-NC-SA-4.0.txt").read_bytes())

    def test_record_rows_preserve_json_values_and_bound_the_installed_native_reader_lines(self):
        records = [{"id": "reference:unicode", "hint": "Bücherlager\n\"quote\"\\", "floor": None,
                    "values": [0, False, "中", "𐐀"]}]
        self.assertEqual(json.loads(IMPORTER.record_json_bytes(records)), {"records": records})
        self.assertEqual(json.loads(IMPORTER.record_json_bytes([])), {"records": []})
        grouped = [{"rows": [{"hint": "x" * 100} for _ in range(150)]}]
        encoded = IMPORTER.record_json_bytes(grouped)
        self.assertEqual(json.loads(encoded), {"records": grouped})
        self.assertLess(max(map(len, encoded.splitlines())), 8192)
        installed = (DEST / "pkszth.json").read_bytes()
        self.assertEqual(len(installed.splitlines()), 796)
        self.assertLess(max(map(len, installed.splitlines())), 8192)

    def test_missing_floor_duplicates_and_sentinel_preserve_published_meaning(self):
        rows = b"""-- comments are data
cordListCD = error
9000,9000,0,3,None,get coordinate failed
cordListCD = food
10,20,,2,None,Unknown floor
10,20,0,1,None,Ground floor
cordListCD = supply
10,20,,4,Officeworker,Another hint
"""
        records, counts = IMPORTER.parse_coordinates(rows)
        self.assertEqual((len(records), counts["publishedRows"], counts["mergedCoordinateRows"]), (2, 3, 1))
        unknown, ground = records
        self.assertEqual(unknown["id"], "reference:pkszth.10.20.zunknown")
        self.assertEqual(ground["id"], "reference:pkszth.10.20.z0")
        self.assertIsNone(unknown["properties"]["publishedCoordinate"]["z"])
        self.assertEqual(unknown["properties"]["sourceLines"], [5, 8])
        self.assertEqual(unknown["properties"]["categories"], ["food", "supply"])
        self.assertEqual([row["spawnRadius"] for row in unknown["properties"]["publishedRows"]], [2, 4])
        self.assertEqual(counts["excludedRows"], [{"line": 3, "reason": "Publisher's coordinate-failure sentinel"}])

    def test_malformed_csv_and_executable_source_are_rejected_without_execution(self):
        with tempfile.TemporaryDirectory(prefix="community-no-exec-") as directory:
            marker = Path(directory) / "must-not-exist"
            malformed = [b"1,2,0,1,None,hint", b"cordListCD = food\n1,2,0,1,None,hint,extra",
                b"cordListCD = food\n1,2,nan,1,None,hint", b"cordListCD = food\n1,2,0,-1,None,hint",
                b"cordListCD = food\n1,2,65,1,None,hint", b"cordListCD = food\n1,2,0,1,None,\"unclosed",
                b"cordListCD = error\n1,2,0,1,None,unreviewed error",
                ("os.execute('touch " + str(marker) + "')").encode()]
            for data in malformed:
                with self.subTest(data=data), self.assertRaises((ValueError, csv.Error)):
                    IMPORTER.parse_coordinates(data)
            safe = ("cordListCD = food\n1,2,0,1,None,os.execute('touch " + str(marker) + "')").encode()
            records, _ = IMPORTER.parse_coordinates(safe)
            self.assertIn("os.execute", records[0]["properties"]["description"])
            self.assertFalse(marker.exists())

    def test_offline_check_requires_inputs_and_rejects_changed_hash_without_writes(self):
        result = subprocess.run([sys.executable, str(TOOL), "--check"], capture_output=True, text=True, timeout=15)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("requires --source-dir", result.stderr)
        with tempfile.TemporaryDirectory(prefix="community-pinned-input-") as directory:
            source = Path(directory)
            (source / "README.md").write_text("CC BY-NC-SA 4.0 changed grant")
            with patch.object(IMPORTER.urllib.request.OpenerDirector, "open", side_effect=AssertionError("Offline path attempted network")):
                with self.assertRaisesRegex(ValueError, "Pinned input changed"):
                    IMPORTER.read_inputs(source)

    def test_output_validation_and_failed_install_preserve_prior_generation(self):
        with tempfile.TemporaryDirectory(prefix="community-transaction-") as directory:
            destination = Path(directory)
            initial = {"pkszth.json": b"old data", "manifest.json": b"old manifest", "hashes.json": b"old hashes"}
            for name, body in initial.items():
                (destination / name).write_bytes(body)
            files = {"pkszth.json": b"new data", "manifest.json": b"new manifest", "hashes.json": b"new hashes"}
            with self.assertRaisesRegex(ValueError, "stale"):
                IMPORTER.publish(files, destination, True)
            self.assertEqual(contents(destination), initial)
            replace = IMPORTER.os.replace
            def interrupted(source, target):
                if Path(target).name == "manifest.json":
                    raise OSError("Synthetic interrupted publication")
                return replace(source, target)
            with patch.object(IMPORTER.os, "replace", side_effect=interrupted):
                with self.assertRaisesRegex(OSError, "interrupted"):
                    IMPORTER.publish(files, destination, False)
            self.assertEqual(contents(destination), initial)

    def test_toolkit_wiki_refresh_retains_other_providers_data_notices_and_hashes(self):
        spec = importlib.util.spec_from_file_location("reference_refresh", ROOT / "tools/fetch_snapshots.py")
        refresh = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(refresh)
        responses = {
            refresh.TOOLKIT_POLICY: b"free to download and reuse; credit Knox Toolkit with a link; our compilation and the effect descriptions",
            refresh.WIKI_POLICY: b'except for developer-owned images, art, and lore; CC BY-NC-SA 3.0; unless otherwise stated; <script>"wgRevisionId":1156861</script>',
            refresh.CC_TEXT: b"Attribution-NonCommercial-ShareAlike 3.0 Unported",
            refresh.TOOLKIT_URLS["meta"]: json.dumps({"built": "2026-11-09", "game_scripts_version": "42.fixture", "game_code_version": "42.fixture"}).encode(),
        }
        for family in ("traits", "occupations", "skills"):
            responses[refresh.TOOLKIT_URLS[family]] = json.dumps({"license": "facts; credit knoxtoolkit.com",
                "data": [{"id": family, "name": family, "category": "fixture", "points": 0}]}).encode()
        pages = []
        for pageid, title, revid, selectors in refresh.WIKI_PAGES:
            pages.append({"pageid": pageid, "title": title, "revisions": [{"revid": revid, "timestamp": "2026-11-09T00:00:00Z",
                "slots": {"main": {"contentmodel": "wikitext", "content": "\n\n".join(value + " fixture paragraph." for value in selectors)}}}]})
        responses[refresh.WIKI_URL] = json.dumps({"query": {"pages": pages}}).encode()
        class PublicResponses:
            def open(self, request, timeout):
                return io.BytesIO(responses[request.full_url])
        with tempfile.TemporaryDirectory(prefix="community-retained-refresh-") as directory:
            destination = Path(directory)
            retained = [{"providerId": "pkszth", "license": "CC BY-NC-SA 4.0"}, {"providerId": "another-permissioned-source"}]
            (destination / "manifest.json").write_text(json.dumps({"schema": 1, "providers": retained}))
            preserved = {"pkszth.json": b'{"records":[]}', "pkszth-NOTICE.txt": b"Publisher attribution and changes"}
            for name, body in preserved.items():
                (destination / name).write_bytes(body)
            (destination / "hashes.json").write_text(json.dumps({"schema": 1, "algorithm": "sha256", "files": {name: {} for name in preserved}}))
            with patch.object(refresh, "DEST", destination), patch.object(refresh.urllib.request, "build_opener", return_value=PublicResponses()):
                result = refresh.refresh()
            self.assertEqual(result["providers"], 4)
            actual = json.loads((destination / "manifest.json").read_text())["providers"]
            self.assertEqual(actual[2:], retained)
            for name, body in preserved.items():
                self.assertEqual((destination / name).read_bytes(), body)
                self.assertEqual(result["datasetHashes"][name]["sha256"], hashlib.sha256(body).hexdigest())
            self.assertNotIn("No third provider", (destination / "NOTICE.txt").read_text())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-dir", type=Path, help="also compare the actual pinned upstream inputs offline")
    args, remaining = parser.parse_known_args()
    if args.source_dir:
        subprocess.run([sys.executable, str(TOOL), "--source-dir", str(args.source_dir), "--check"], check=True, timeout=30)
    unittest.main(argv=[sys.argv[0], *remaining])
