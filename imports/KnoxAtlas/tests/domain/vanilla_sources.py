#!/usr/bin/env python3
"""Exercise the developer exporter through its CLI before its parser boundaries."""

import argparse
from decimal import Decimal
import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
TOOL = ROOT / "tools/export_vanilla_sources.py"
SPEC = importlib.util.spec_from_file_location("export_vanilla_sources", TOOL)
EXPORTER = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = EXPORTER
SPEC.loader.exec_module(EXPORTER)


def contents(directory):
    return {path.relative_to(directory).as_posix(): path.read_bytes()
            for path in directory.rglob("*") if path.is_file()}


def pack(directory):
    records, relations = [], []
    manifest = json.loads((directory / "manifest.json").read_text())
    provider = next(value for value in manifest["providers"] if value["providerId"] == EXPORTER.PROVIDER)
    for segment in provider["segments"]:
        data = json.loads((directory / Path(segment).name).read_text())
        records.extend(data["records"])
        relations.extend(data["relations"])
    return provider, records, relations


def run_export(game, output, fixture_jar_sha256=None):
    command = [sys.executable, str(TOOL), "--game", str(game), "--output", str(output),
               "--steam-build", "26486631", "--effective-date", "2026-11-09"]
    if fixture_jar_sha256 is not None:
        command.extend(["--expected-jar-sha256", fixture_jar_sha256])
    result = subprocess.run(command,
                            cwd=ROOT, check=True, capture_output=True, text=True, timeout=90)
    return json.loads(result.stdout)


class ExporterTests(unittest.TestCase):
    def test_cli_facts_are_deterministic_read_only_and_never_execute_callbacks(self):
        with tempfile.TemporaryDirectory(prefix="knoxatlas-vanilla-fixture-") as directory:
            work = Path(directory)
            game, output = work / "game", work / "output"
            item_dir = game / "media/lua/server/Items"
            item_dir.mkdir(parents=True)
            scripts = game / "media/scripts"
            scripts.mkdir(parents=True)
            (scripts / "items.txt").write_text("""
module Base {
 item Hammer { Weight = 1, }
 item Screwdriver { Weight = 1, }
 item 308Box { Weight = 1, }
 item Ambiguous { Weight = 1, }
 item OldItem { Obsolete = true, }
}
module Other {
 item Ambiguous { Weight = 1, }
 item Known { Weight = 1, }
}
""")
            (game / "projectzomboid.jar").write_bytes(b"fixture jar identity")
            marker = work / "callback-ran"
            (item_dir / "ProceduralDistributions.lua").write_text("""
ProceduralDistributions = {};
ProceduralDistributions.list = {
 Tools = {
  rolls = 3, onlyOne = true,
  items = {"Hammer", 2, "Hammer", 0.5, "308Box", 4, "Other.Known", 1,
           "Missing", 1, "Ambiguous", 1, "OldItem", 1},
  junk = {rolls=1, items={"Hammer",4}},
  callback = function() os.execute("touch %s") end,
  dynamic = ClutterTables.DeskJunk,
 },
};
if unknownCondition() then ProceduralDistributions.list.Tools.rolls = 999 end
""" % marker)
            (item_dir / "Distributions.lua").write_text("""
Distributions = Distributions or {};
local distributionTable = {
 kitchen = {
  counter = {procedural=true, procList={{name="Tools", min=0, max=2,
             weightChance=25, forceForZones="Town;Farm", forceForItems="Hammer"}}},
  shelves = {procedural=true, procList={{name="Tools", min=1, max=3}}},
 },
 garage = {crate={rolls=1, items={"Screwdriver", 5}}},
 all = {bin={rolls=1, items={"Hammer", 1}}},
};
table.insert(Distributions, 1, distributionTable);
SuburbsDistributions = distributionTable;
""")
            (item_dir / "SuburbsDistributions.lua").write_text(
                'function malicious() os.execute("touch ' + str(marker) + '") end\n')
            output.mkdir()
            existing = {"providerId": "fixture_external", "lineageId": "fixture_external_origin", "custom": True}
            (output / "manifest.json").write_text(json.dumps({"schema": 1, "providers": [existing]}))
            original_game = contents(game)
            refused = subprocess.run([sys.executable, str(TOOL), "--game", str(game), "--output", str(output),
                                      "--steam-build", "26486631", "--effective-date", "2026-11-09"],
                                     cwd=ROOT, capture_output=True, text=True, timeout=10)
            self.assertNotEqual(refused.returncode, 0)
            self.assertIn("does not match the reviewed build identity", refused.stderr)
            self.assertEqual(list(output.iterdir()), [output / "manifest.json"])
            fixture_hash = hashlib.sha256(b"fixture jar identity").hexdigest()
            summary = run_export(game, output, fixture_hash)
            provider, records, relations = pack(output)
            self.assertEqual(summary["coverage"]["records"], 5)
            self.assertEqual(summary["coverage"]["relations"], 10)
            self.assertEqual(summary["coverage"]["roomClasses"], 2)
            self.assertEqual(summary["coverage"]["unresolvedItems"], 3)
            self.assertEqual(summary["coverage"]["duplicateItemEntries"], 1)
            self.assertEqual(summary["jarSha256"], hashlib.sha256(b"fixture jar identity").hexdigest())
            self.assertEqual(provider["sourceClass"], "game_snapshot")
            self.assertEqual(provider["coordinateSpec"]["mapId"], "unknown")
            self.assertFalse(provider["compatibility"]["verified"])
            self.assertEqual(provider["providerId"], "pz_base_42_21")
            self.assertEqual(provider["name"], "Project Zomboid 42.22.2 base distribution facts")
            self.assertEqual(provider["lineageId"], "theindiestone:projectzomboid:42.22.2")
            self.assertEqual(provider["compatibility"]["builds"], ["42.22.2"])
            self.assertTrue(provider["datasetVersion"].startswith("42.22.2-"))
            self.assertEqual(json.loads((output / "manifest.json").read_text())["providers"][1], existing)
            classes = [value for value in records if value["kind"] == "location_class"]
            self.assertEqual(sorted(value["properties"]["roomType"] for value in classes), ["garage", "kitchen"])
            for value in classes:
                self.assertEqual(value["properties"]["selector"], "room_type")
                self.assertEqual(value["properties"]["targetKind"], "room")
            tool_id = "distribution:pz_base_42_21:procedural:Tools"
            main_hammers = [value["conditions"] for value in relations
                            if value["from"] == "item:Base.Hammer" and value["to"] == tool_id
                            and value["conditions"]["sourcePath"].endswith("Tools.items")]
            self.assertEqual(sorted((value["nativeEntryIndex"], value["nativeWeight"])
                                    for value in main_hammers), [(1, 2), (3, 0.5)])
            self.assertTrue(all(value["nativeRolls"] == 3 and not value["weightIsProbability"]
                                for value in main_hammers))
            counter = next(value for value in relations if value["conditions"].get("containerType") == "counter")
            self.assertEqual(counter["conditions"]["forceForZones"], "Town;Farm")
            self.assertEqual(counter["conditions"]["forceForItems"], "Hammer")
            self.assertEqual((counter["conditions"]["min"], counter["conditions"]["max"]), (0, 2))
            self.assertEqual(counter["conditions"]["weightChance"], 25)
            self.assertEqual(counter["conditions"]["containerPresence"], "unverified")
            self.assertTrue(any(value["from"] == "item:Base.308Box" for value in relations))
            self.assertTrue(any(value["from"] == "item:Other.Known" for value in relations))
            self.assertFalse(any(value["kind"] == "item" or "point" in value for value in records))
            self.assertFalse(marker.exists())
            self.assertEqual(contents(game), original_game)
            first_output = contents(output)
            self.assertFalse(any(str(work).encode() in value for value in first_output.values()))
            provenance = json.loads((output / "vanilla-provenance.json").read_text())
            self.assertTrue(provenance["unsupportedRuntimeBlocks"])
            self.assertTrue(any(value["reason"] == "unresolved_table_reference:ClutterTables.DeskJunk"
                                for value in provenance["unsupportedFacts"]))
            self.assertEqual(run_export(game, output, fixture_hash), summary)
            self.assertEqual(contents(output), first_output)

    def test_parser_preserves_literal_table_semantics_without_computed_values(self):
        parser = EXPORTER.LiteralParser("""
--[=[ ignored { fake = function() end } ]=]
local distributionTable = {
 a=1, a=2, removed=5, removed=nil, ["quoted"]="x\\nY",
 values={"Hammer", 1+2, "Screwdriver", 4},
 callback=function() return {danger="not executed"} end,
 after=true,
}
""")
        result = parser.declaration("distributionTable")
        self.assertEqual(result.get("a"), Decimal(2))
        self.assertIsNone(result.get("removed"))
        self.assertEqual(result.get("quoted"), "x\nY")
        self.assertIs(result.get("after"), True)
        self.assertIsInstance(result.get("values").sequence()[1], EXPORTER.Unknown)
        self.assertEqual(result.get("values").sequence()[3], Decimal(4))
        self.assertIsInstance(result.get("callback"), EXPORTER.Unknown)

    def test_parser_refuses_unknown_roots_nested_declarations_and_resource_excess(self):
        for source in (
            "local distributionTable = makeTable()",
            "if choose() then local distributionTable = {} end",
            "local unrelated = {distributionTable={}}",
            "consume({distributionTable={}})",
            "local distributionTable = {" + "{" * 30 + "}" * 30 + "}",
            'local distributionTable = {a="' + "x" * (EXPORTER.MAX_STRING + 1) + '"}',
            "local distributionTable = {[{}]=1}",
        ):
            with self.subTest(source=source[:100]), self.assertRaises(ValueError):
                EXPORTER.LiteralParser(source).declaration("distributionTable")

    def test_sparse_or_unpaired_item_arrays_do_not_produce_guessed_edges(self):
        for source, reason in (("{[1]='Hammer',[3]=4}", "sparse_item_array"),
                               ("{'Hammer',4,'Screwdriver'}", "unpaired_item_weight")):
            table = EXPORTER.LiteralParser("local distributionTable={garage={crate={rolls=1,items=" + source + "}}}").declaration("distributionTable")
            data, _, gaps = EXPORTER.normalize(table, EXPORTER.LuaTable({}), {"Base.Hammer"}, {"Hammer": ["Base.Hammer"]})
            self.assertFalse(any(value["from"].startswith("item:") for value in data["relations"]))
            self.assertTrue(any(value["reason"] == reason for value in gaps))


def check_installed(game):
    shipped = ROOT / "Contents/mods/KnoxAtlas/42/media/knoxatlas"
    before = {path.name: path.read_bytes() for path in shipped.glob("vanilla*.json")}
    shipped_provider = next(value for value in json.loads((shipped / "manifest.json").read_text())["providers"]
                            if value["providerId"] == "pz_base_42_21")
    provenance = json.loads(before["vanilla-provenance.json"])
    if (provenance["build"] != "42.22.2" or provenance["steamBuild"] != "26486631"
            or provenance["runtimeClasspaths"] != [{"path": "projectzomboid.jar", "sha256":
                "3c4a7c5f149d784758c6fb5f8fa85f3a21d572e38bc081400e89035f8120d287"}]):
        raise AssertionError("Shipped provenance must identify the reviewed 42.22.2 public build")
    with tempfile.TemporaryDirectory(prefix="knoxatlas-vanilla-installed-") as directory:
        output = Path(directory)
        run_export(game, output)
        actual = {path.name: path.read_bytes() for path in output.glob("vanilla*.json")}
        if actual != before:
            raise AssertionError("Installed source export does not reproduce the shipped vanilla files")
        if json.loads((output / "manifest.json").read_text())["providers"] != [shipped_provider]:
            raise AssertionError("Installed source export does not reproduce the shipped vanilla manifest")
        if (output / "vanilla-NOTICE.txt").read_bytes() != (shipped / "vanilla-NOTICE.txt").read_bytes():
            raise AssertionError("Installed source export does not reproduce the shipped vanilla notice")
    print("PASS installed vanilla export reproduces every shipped segment and provenance hash")


if __name__ == "__main__":
    arguments = argparse.ArgumentParser(description=__doc__)
    arguments.add_argument("--game", type=Path)
    args, remaining = arguments.parse_known_args()
    suite = unittest.defaultTestLoader.loadTestsFromTestCase(ExporterTests)
    result = unittest.TextTestRunner(verbosity=2).run(suite)
    if result.wasSuccessful() and args.game:
        check_installed(args.game)
    raise SystemExit(0 if result.wasSuccessful() else 1)
