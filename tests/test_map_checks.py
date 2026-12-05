"""The Map checks (tools/map_checks.py, tools/worldcalls.py) and the way tools/verify.py wires Map's suites, against trees and calls
made for the purpose: a tree that keeps the rules passes and one violation planted in it is refused, for each rule."""
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
import lua_source as src
import map_checks as mc
import verify
import worldcalls as wc

NO_CORE = Path("/nonexistent-core")

CLEAN = {
    "Util": "return {}",
    "Search": 'local Util = require "SecondNature/Map/Util"\nlocal M = {}\nfunction M.step(s) return s:thing(), ("x"):find("x"), getText("a") end\nfunction M:thing() return 1 end\nreturn M',
    "Memory": 'local Files = require "SecondNature/Map/Files"\nreturn {}',
    "Files": 'local Util = require "SecondNature/Map/Util"\nreturn {}',
    "Game": 'local Search = require "SecondNature/Map/Search"\nlocal Options = require "SecondNature/Map/Options"\nlocal M = {}\nfunction M.at() return getWorld():getMetaGrid(), getPlayer():getX() end\nfunction f()\n    local Ask = require "SecondNature/Map/UI/Ask"\nend\nreturn M',
    "Options": 'function f()\n    local Game = require "SecondNature/Map/Game"\nend\nreturn {}',
    "Install": 'local Rows = require "SecondNature/Map/UI/Rows"\nreturn {}',
    "UI/Ask": "return {}",
    "UI/Rows": 'local Search = require "SecondNature/Map/Search"\nlocal Game = require "SecondNature/Map/Game"\nlocal M = {}\nfunction M.draw(p) return getTexture("x"), ISPanel, p:drawRect(1), getGameTime():getWorldAgeHours() end\nreturn M',
    "Items": "local M = {}\nfunction M.row(script) return script:getDisplayName() end\nreturn M",
}
# The cycle of this tree that is allowed, with its reason: Options asks Game inside a function its buttons run.
LISTED = {frozenset({"Game", "Options"}): "its buttons call Game when pressed"}
PURE_EDGES = {("Memory", "Files"): "saves through Files"}
ADAPTER_EDGES = {("Game", "UI/Ask"): "asks in the game's own dialog, inside a function"}
READERS = {"Items": "turns the game's item scripts into rows"}


class Folder:
    def __init__(self, files):
        self.folder = tempfile.TemporaryDirectory()
        self.base = Path(self.folder.name) / "client/SecondNature/Map"
        for name, body in files.items():
            path = self.base / (name + ".lua")
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(body, encoding="utf-8")

    def files(self):
        return sorted(self.base.rglob("*.lua"))


class MapChecks(unittest.TestCase):
    def tree(self, change=None):
        built = Folder({**CLEAN, **(change or {})})
        self.addCleanup(built.folder.cleanup)
        return built

    def boundaries(self, change=None):
        return mc.boundary_problems(self.tree(change).base, LISTED, PURE_EDGES, ADAPTER_EDGES)

    def live(self, change=None, **lists):
        return mc.live_problems(self.tree(change).base, core=NO_CORE, live_allowed=lists.get("allowed", {}), readers=READERS, method_allowed={})

    def test_a_tree_that_keeps_the_boundaries_passes(self):
        self.assertEqual(self.boundaries(), [])

    def test_a_pure_file_requires_no_ui_and_no_adapter(self):
        broken = {
            "a ui file": {"Search": 'local Rows = require "SecondNature/Map/UI/Rows"\nreturn {}'},
            "a ui file inside a function": {"Search": 'function f()\n    local Rows = require "SecondNature/Map/UI/Rows"\nend\nreturn {}'},
            "an adapter": {"Search": 'local Game = require "SecondNature/Map/Game"\nreturn {}'},
            "an adapter in a subfolder": {"Search": 'local Load = require "SecondNature/Map/Game/Load"\nreturn {}', "Game/Load": "return {}"},
        }
        for what, change in broken.items():
            with self.subTest(what):
                self.assertTrue(self.boundaries(change), what)

    def test_an_adapter_other_than_the_entry_requires_no_ui(self):
        self.assertTrue(self.boundaries({"Files": 'local Rows = require "SecondNature/Map/UI/Rows"\nreturn {}'}))
        self.assertEqual(self.boundaries({"Feature": 'local Rows = require "SecondNature/Map/UI/Rows"\nreturn {}'}), [])

    def test_files_may_not_require_each_other_as_they_load(self):
        loop = {"Search": 'local Memory = require "SecondNature/Map/Memory"\nreturn {}', "Memory": 'local Search = require "SecondNature/Map/Search"\nreturn {}'}
        self.assertTrue(any("as they load" in p for p in self.boundaries(loop)))

    def test_a_cycle_made_later_needs_a_reason_listed(self):
        later = {"Search": 'local Items = require "SecondNature/Map/Items"\nreturn {}', "Items": 'function f()\n    local Search = require "SecondNature/Map/Search"\nend\nreturn {}'}
        self.assertTrue(any("not listed in RUNTIME_CYCLES" in p for p in self.boundaries(later)))
        listed = {frozenset({"Search", "Items"}): "why"}
        self.assertEqual(mc.boundary_problems(self.tree(later).base, {**LISTED, **listed}, PURE_EDGES, ADAPTER_EDGES), [])

    def test_a_require_of_a_missing_file_is_refused(self):
        self.assertTrue(any("no file" in p for p in self.boundaries({"Search": 'local X = require "SecondNature/Map/Nothing"\nreturn {}'})))

    def test_an_exception_that_no_longer_applies_is_a_problem_in_a_real_run(self):
        tree = self.tree()
        self.assertEqual(mc.boundary_problems(tree.base, LISTED, PURE_EDGES, ADAPTER_EDGES, real=True), [])
        self.assertTrue(mc.boundary_problems(tree.base, LISTED, {**PURE_EDGES, ("Items", "Util"): "gone"}, ADAPTER_EDGES, real=True))
        self.assertTrue(mc.boundary_problems(tree.base, {**LISTED, frozenset({"Search", "Items"}): "gone"}, PURE_EDGES, ADAPTER_EDGES, real=True))

    def test_a_tree_that_keeps_the_live_object_rule_passes(self):
        self.assertEqual(self.live(), [])

    def test_only_adapters_touch_the_games_live_objects(self):
        broken = {
            "a pure file reading getWorld": {"Search": "local M = {}\nfunction M.at() return getWorld() end\nreturn M"},
            "a pure file reading getPlayer in a function": {"Search": "local M = {}\nfunction M.at()\n    local p = getPlayer()\n    return p end\nreturn M"},
            "a pure file reading the sandbox options": {"Search": "local M = {}\nlocal o = getSandboxOptions()\nreturn M"},
            "a pure file calling a method of a game object": {"Search": "local M = {}\nfunction M.w(item) return item:getWeight() end\nreturn M"},
            "a pure file reading a toolkit global": {"Search": "local M = {}\nfunction M.w() return getTexture('x') end\nreturn M"},
            "a pure file reading a global no list names": {"Search": "local M = {}\nfunction M.w() return SomethingNew.get() end\nreturn M"},
            "a ui file reading the world": {"UI/Rows": "local M = {}\nfunction M.at() return getWorld() end\nreturn M"},
            "a ui file reading the player": {"UI/Rows": "local M = {}\nfunction M.at() return getSpecificPlayer(0) end\nreturn M"},
            "a reader reading a live global": {"Items": "local M = {}\nfunction M.at() return getPlayer() end\nreturn M"},
        }
        for what, change in broken.items():
            with self.subTest(what):
                self.assertTrue(self.live(change), what)

    def test_a_listed_live_read_is_allowed_and_a_stale_entry_is_not(self):
        change = {"Search": "local M = {}\nfunction M.at() return getSandboxOptions() end\nreturn M"}
        self.assertEqual(self.live(change, allowed={("Search", "getSandboxOptions"): "why"}), [])
        stale = mc.live_problems(self.tree().base, True, {("Search", "getWorld"): "gone"}, READERS, {}, core=NO_CORE)
        self.assertTrue(any("LIVE_ALLOWED has" in p for p in stale))

    def test_a_method_the_core_defines_is_not_a_call_into_the_engine(self):
        core = Path(tempfile.mkdtemp())
        self.addCleanup(lambda: __import__("shutil").rmtree(core, ignore_errors=True))
        (core / "Log.lua").write_text("local L = {}\nfunction L:event(name) end\nreturn L\n", encoding="utf-8")
        change = {"Search": "local M = {}\nfunction M.w(log, item) log:event('x') return item:getWeight() end\nreturn M"}
        only = mc.live_problems(self.tree(change).base, core=core, readers=READERS, method_allowed={}, live_allowed={})
        self.assertEqual(len(only), 1)
        self.assertIn("getWeight", only[0])

    def test_map_writes_nothing_to_the_console_or_a_file_of_its_own(self):
        def console(change, **options):
            return mc.console_problems(self.tree(change).files(), Path("/"), **options)
        self.assertEqual(console({}), [])
        for name, code in {"print": "print('x')", "writeLog": "writeLog('map', 'x')", "DebugLog": "DebugLog.log('x')", "io": "io.write('x')",
                           "a file writer": "local w = getFileWriter('x', true, false)", "a file output": "local w = getFileOutput('x')"}.items():
            with self.subTest(name):
                self.assertTrue(console({"Search": "local function f(s) " + code + " end\nreturn {}"}), name)
        self.assertEqual(console({"Search": "-- print('x')\nlocal s = 'print(1)'\nreturn s"}), [])

    def test_an_allowed_console_use_is_listed_with_its_file_and_a_stale_one_is_a_problem(self):
        change = {"Files": "local function w() return getFileWriter('x', true, false) end\nreturn {}"}
        tree = self.tree(change)
        allowed = {("Files", "getFileWriter"): "the player's export"}
        self.assertEqual(mc.console_problems(tree.files(), Path("/"), allowed, tree.base), [])
        self.assertTrue(mc.console_problems(tree.files(), Path("/"), {}, tree.base))
        self.assertTrue(mc.console_problems(self.tree().files(), Path("/"), allowed, tree.base, real=True))

    def test_map_data_is_the_worlds_never_a_characters(self):
        def keyed(code):
            return mc.console_problems(self.tree({"Search": code}).files(), Path("/"))
        self.assertTrue(keyed('local Owner = require "SecondNature/Core/Data/Owner"\nlocal k = Owner.character(c)\nreturn k'))
        self.assertTrue(keyed('local Owner = require "SecondNature/Core/Data/Owner"\nlocal k = Owner.player(c)\nreturn k'))
        self.assertTrue(keyed('local State = require "SecondNature/Core/Data/State"\nreturn State'))
        self.assertEqual(keyed('local Owner = require "SecondNature/Core/Data/Owner"\nlocal k = Owner.world()\nreturn k'), [])

    def test_no_shipped_file_names_the_test_harness(self):
        for code in ("local x = require('tests/map/lib')", "-- the oracle\nlocal o = 'oracle'", "local s = 'lab/Driver'", "local ORACLE_X = 1"):
            with self.subTest(code=code):
                self.assertTrue(mc.marker_problems(self.tree({"Search": code + "\nreturn {}"}).files(), Path("/")), code)
        self.assertEqual(mc.marker_problems(self.tree({"Search": "-- an oracle in a comment\nreturn {}"}).files(), Path("/")), [])

    def test_the_map_symbols_and_textures_named_must_exist(self):
        game = Path(tempfile.mkdtemp())
        self.addCleanup(lambda: __import__("shutil").rmtree(game, ignore_errors=True))
        (game / "media/ui/LootableMaps").mkdir(parents=True)
        (game / "media/ui/LootableMaps/map_star.png").write_bytes(b"x")
        (game / "media/lua/client").mkdir(parents=True)
        (game / "media/lua/client/Named.lua").write_text('local t = "media/ui/InVanilla.png"\n', encoding="utf-8")
        ok = 'local a = "map_star"\nTheme.setAccent("map_pin", {})\nlocal b = "media/ui/InVanilla.png"\nreturn a\n'
        tree = self.tree({"Search": ok})
        none = Path("/nonexistent-mod-media")
        self.assertEqual(mc.game_problems(game, tree.files(), none), [])
        self.assertTrue(mc.game_problems(game, self.tree({"Search": 'local a = "map_nothing"\nreturn a'}).files(), none))
        self.assertTrue(mc.game_problems(game, self.tree({"Search": 'local a = "media/ui/Nothing.png"\nreturn a'}).files(), none))


class WorldCalls(unittest.TestCase):
    def scratch(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        return Path(folder.name)

    def run_check(self, code, allowed=None):
        base = self.scratch()
        path = base / "Planted.lua"
        path.write_text("local player, container, square, obj, item, action = nil, nil, nil, nil, nil, nil\n" + code + "\n", encoding="utf-8")
        found = []
        wc.check(found.append, [path], base=base, allowed=allowed or {})
        return found

    def test_every_planted_call_is_refused_except_the_limit_that_is_stated(self):
        self.assertEqual(wc.selftest(self.scratch()), [])

    def test_a_clean_file_passes_and_a_comment_or_string_is_not_a_call(self):
        self.assertEqual(self.run_check("local n = obj:getName()\nreturn n, '-- obj:removeFromWorld()'"), [])
        self.assertEqual(self.run_check("-- obj:removeFromWorld()\nreturn 1"), [])

    def test_a_listed_use_is_allowed_by_file_and_name(self):
        code = "obj:removeFromWorld()"
        self.assertTrue(self.run_check(code))
        self.assertEqual(self.run_check(code, {("call", "Planted.lua", "removeFromWorld"): "why"}), [])
        self.assertTrue(self.run_check(code, {("call", "Other.lua", "removeFromWorld"): "why"}))

    def test_a_name_that_can_name_the_player_is_refused_and_allowed_only_by_an_identity_entry(self):
        code = "local n = player:getUsername()"
        self.assertTrue(self.run_check(code))
        self.assertTrue(self.run_check(code, {("call", "Planted.lua", "getUsername"): "wrong kind"}))
        self.assertEqual(self.run_check(code, {("identity", "Planted.lua", "getUsername"): "an item's"}), [])

    def test_a_listed_line_no_call_matches_any_more_is_a_problem_in_a_real_run(self):
        base = self.scratch() / "Map"
        base.mkdir()
        (base / "Fine.lua").write_text("return {}\n", encoding="utf-8")
        found = []
        wc.check(found.append, None, base=base, allowed={("call", "Fine.lua", "setX"): "gone"})
        self.assertTrue(any("no longer makes" in text for text in found), found)

    def test_the_data_file_is_well_formed(self):
        rows = wc.load_allowed()
        self.assertTrue(rows)
        self.assertTrue(all(reason.strip() for reason in rows.values()))
        self.assertTrue(wc.load())

    def test_a_malformed_line_of_the_data_file_is_refused(self):
        path = self.scratch() / "allowed.txt"
        for line in ("call\tFile.lua\tsetX", "other\tFile.lua\tsetX\twhy", "call\tFile.lua\tsetX\t "):
            path.write_text(line + "\n", encoding="utf-8")
            with self.subTest(line=line), self.assertRaises(ValueError):
                wc.load_allowed(path)


class VerifyWiring(unittest.TestCase):
    """map_suites: one plain and one native check per spec, long timeouts where listed, plain-only specs left out of the native lane."""

    def run_lane(self, specs, native=None, **tables):
        calls = []

        def record(evidence, name, command, **options):
            calls.append((name, command, options))
            return {"name": name, "passed": True}

        with mock.patch.object(verify, "check", record), mock.patch.object(verify, "MAP_TIMEOUTS", tables.get("timeouts", {})), \
                mock.patch.object(verify, "MAP_PLAIN_ONLY", tables.get("plain", frozenset())), mock.patch.object(verify, "MAP_GAME_SPECS", tables.get("game", frozenset())):
            verify.map_suites(Path("/e"), "lua5.1", specs, game=tables.get("folder"), native=native)
        return calls

    def test_an_empty_list_makes_no_check(self):
        self.assertEqual(self.run_lane(()), [])
        with mock.patch.object(verify, "check", side_effect=AssertionError):
            self.assertEqual(verify.map_suites(Path("/e"), "lua5.1", ()), [])

    def test_the_plain_lane_runs_each_spec_from_the_root_with_its_own_timeout(self):
        calls = self.run_lane(("search_query", "route_display_steps"), timeouts={"route_display_steps": 1500})
        self.assertEqual([(n, c) for n, c, _ in calls], [("map-search-query", ["lua5.1", "tests/map/search_query.lua"]),
                                                          ("map-route-display-steps", ["lua5.1", "tests/map/route_display_steps.lua"])])
        self.assertEqual([o["timeout"] for _, _, o in calls], [180, 1500])

    def test_the_native_lane_runs_the_kahlua_runner_and_leaves_plain_only_specs_out(self):
        game = Path("/game")
        native = ("/game/jre64/bin/java", "classes:jar", game, {"A": "1"})
        calls = self.run_lane(("search_query", "store_files"), native=native, plain=frozenset({"store_files"}), timeouts={"search_query": 600})
        self.assertEqual(len(calls), 1)
        name, command, options = calls[0]
        self.assertEqual(name, "native-map-search-query")
        self.assertEqual(command[-4:], ["KahluaCheck", str(verify.ROOT), "-", "map/search_query.lua"])
        self.assertEqual((options["timeout"], options["cwd"], options["env"]), (600, game, {"A": "1"}))

    def test_a_spec_that_reads_the_games_lua_is_given_the_game(self):
        game = Path("/game")
        plain = self.run_lane(("stock",), game=frozenset({"stock"}), folder=game)
        self.assertEqual(plain[0][1], ["lua5.1", "tests/map/stock.lua", "/game/media"])
        native = self.run_lane(("stock",), native=("java", "cp", game, {}), game=frozenset({"stock"}))
        self.assertEqual(native[0][1][-4:], ["KahluaCheck", str(verify.ROOT), "/game/media", "map/stock.lua"])

    def test_check_keeps_its_old_default_timeout_and_honours_a_given_one(self):
        import inspect
        import subprocess
        self.assertEqual(inspect.signature(verify.check).parameters["timeout"].default, 180)
        with tempfile.TemporaryDirectory() as folder, self.assertRaises(subprocess.TimeoutExpired):
            verify.check(Path(folder), "slow", [sys.executable, "-c", "import time; time.sleep(20)"], timeout=1)
        with tempfile.TemporaryDirectory() as folder:
            self.assertTrue(verify.check(Path(folder), "quick", [sys.executable, "-c", "pass"], timeout=60)["passed"])


class VerifyChildrenTests(unittest.TestCase):
    def test_the_spec_selector_never_reaches_a_check_and_a_skip_for_want_of_the_game_is_said(self):
        with tempfile.TemporaryDirectory() as folder:
            evidence = Path(folder)
            env = {"SN_MAP_TEST_ONLY": "x", "PATH": "/usr/bin:/bin"}
            row = verify.check(evidence, "probe", ["sh", "-c", 'echo "selector=${SN_MAP_TEST_ONLY-unset}"; echo "SKIP a case: no game media folder given (it was not run)"'], env=env)
            log = (evidence / "probe.log").read_text()
            self.assertIn("selector=unset", log)
            self.assertTrue(row["passed"])
            self.assertIn("media folder", row["skipped"])
            plain = verify.check(evidence, "plain", ["sh", "-c", "echo fine"], env=env)
            self.assertNotIn("skipped", plain)

    def test_the_forecast_check_refuses_a_limit_comparison_that_is_off_by_one(self):
        self.assertEqual(mc.forecast_problems(src.MAP_DIR / "Restock.lua", True), [])
        self.assertTrue(mc.forecast_problems(src.MAP_DIR / "Restock.lua", False))


if __name__ == "__main__":
    unittest.main()
