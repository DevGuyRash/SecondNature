"""The source checks of the whole mod (tools/source_checks.py), against trees made for the purpose: a clean tree passes and each
violation planted in one is refused. Expected results are what each rule says, not what the checks happen to answer."""
from pathlib import Path
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
import lua_source as src
import source_checks as sc

CLEAN = {
    "client/SecondNature.lua": "SecondNature = SecondNature or {}\nreturn SecondNature\n",
    "client/SecondNature/Core/Lang/Num.lua": "local Num = {}\nfunction Num.of(x) return tonumber(x) end\nreturn Num\n",
    "client/SecondNature/Map/Words.lua": 'local Num = require "SecondNature/Core/Lang/Num"\nlocal Words = {}\nfunction Words.t(id) return getText("UI_SecondNature_map_" .. id) end\nreturn Words\n',
    "client/SecondNature/Map/Random.lua": "local R = {}\nfunction R.below(n) return ZombRand(n) end\nreturn R\n",
    "client/SecondNature/Map/Search.lua": 'local Words = require "SecondNature/Map/Words"\nlocal t = Words.t\nlocal S = {}\nfunction S.title() return t("title") end\nreturn S\n',
    "client/SecondNature/Autopilot/Care.lua": 'local Num = require "SecondNature/Core/Lang/Num"\nreturn {}\n',
    "shared/SecondNature/Actions.lua": "SNCloseDoor = {}\nreturn SNCloseDoor\n",
    "shared/Translate/EN/UI.json": '{\n"UI_SecondNature_map_title": "Title"\n}\n',
}


class Tree:
    """A scratch tree laid out like the mod, with a clean base that a test changes."""

    def __init__(self, change=None, remove=()):
        self.folder = tempfile.TemporaryDirectory()
        self.root = Path(self.folder.name)
        self.files = {**{k: v for k, v in CLEAN.items() if k not in remove}, **(change or {})}
        for name, text in self.files.items():
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text, encoding="utf-8")

    def lua(self):
        return sorted(self.root.rglob("*.lua"))

    def close(self):
        self.folder.cleanup()


class SourceChecks(unittest.TestCase):
    def tree(self, change=None, remove=()):
        built = Tree(change, remove)
        self.addCleanup(built.close)
        return built

    def syntax(self, change):
        tree = self.tree(change)
        return sc.syntax_problems(tree.lua(), tree.root)

    def test_a_clean_tree_passes_every_check(self):
        tree = self.tree()
        self.assertEqual(sc.syntax_problems(tree.lua(), tree.root), [])
        self.assertEqual(sc.created_problems(tree.lua(), tree.root, tree.root / "shared"), [])
        self.assertEqual(sc.read_problems(tree.lua(), tree.root), [])
        self.assertEqual(sc.require_problems(tree.lua(), tree.root, tree.root / "client", tree.root / "shared"), [])
        self.assertEqual(sc.text_problems(tree.lua(), tree.root, tree.root / "shared/Translate/EN/UI.json", dynamic={}, defaults=set()), [])

    def test_syntax_refuses_what_kahlua_cannot_run(self):
        cases = {
            "a file that does not compile": "local x =\n",
            "non-ASCII text": "-- café\nreturn {}\n",
            "next()": "local k = next(t)\nreturn {}\n",
            "a coroutine": "local c = coroutine.create(function() end)\nreturn {}\n",
            "a goto": "do goto done ::done:: end\nreturn {}\n",
        }
        for what, code in cases.items():
            with self.subTest(what):
                self.assertTrue(self.syntax({"client/SecondNature/Map/Search.lua": code}), what)

    def test_syntax_does_not_read_comments_or_strings_as_code(self):
        quiet = '-- next(x) goto coroutine ZombRand(1)\nlocal s = "goto next( coroutine. math.random"\nreturn s\n'
        self.assertEqual(self.syntax({"client/SecondNature/Map/Search.lua": quiet}), [])

    def test_random_numbers_belong_to_map_random_alone(self):
        for code in ("local n = ZombRand(5)\nreturn n\n", "local n = math.random(5)\nreturn n\n", "math.randomseed(1)\nreturn 1\n"):
            with self.subTest(code=code):
                self.assertTrue(self.syntax({"client/SecondNature/Map/Search.lua": code}))
        # The core and the module's own random file draw on their own account.
        self.assertEqual(self.syntax({"client/SecondNature/Core/Lang/Num.lua": "local n = ZombRand(5)\nreturn n\n"}), [])
        self.assertEqual(self.syntax({"client/SecondNature/Map/Random.lua": "local n = math.random(5)\nreturn n\n"}), [])

    def test_only_the_mods_own_globals_may_be_created(self):
        def created(change):
            tree = self.tree(change)
            return sc.created_problems(tree.lua(), tree.root, tree.root / "shared")
        self.assertTrue(created({"client/SecondNature/Map/Search.lua": "function helper() end\nreturn {}\n"}))
        self.assertTrue(created({"client/SecondNature/Map/Search.lua": "Counter = 1\nreturn {}\n"}))
        # A server-checked action class is the mod's only where it lives in shared/.
        self.assertTrue(created({"client/SecondNature/Map/Search.lua": "SNOther = {}\nreturn {}\n"}))
        self.assertEqual(created({"shared/SecondNature/Actions.lua": "SNOpenVehicleDoor = {}\nSNCloseDoor = {}\nreturn {}\n"}), [])

    def test_a_global_read_must_be_lua_the_game_or_the_mod(self):
        def reads(code):
            tree = self.tree({"client/SecondNature/Map/Search.lua": code})
            return sc.read_problems(tree.lua(), tree.root)
        # A local function used above its definition reads nil: the classic mistake the check is for.
        self.assertTrue(reads("local function a() return later() end\nlocal function later() return 1 end\nreturn a\n"))
        self.assertTrue(reads("return SomethingMadeUp\n"))
        self.assertTrue(reads("return io.open('x')\n"))
        self.assertEqual(reads("local t = getText('x')\nreturn string.format('%s', t), ISPanel, SecondNature\n"), [])

    def test_every_require_resolves_and_features_depend_only_on_the_core(self):
        def requires(change):
            tree = self.tree(change)
            return sc.require_problems(tree.lua(), tree.root, tree.root / "client", tree.root / "shared")
        self.assertTrue(requires({"client/SecondNature/Map/Search.lua": 'local X = require "SecondNature/Map/Missing"\nreturn {}\n'}))
        self.assertTrue(requires({"client/SecondNature/Map/Search.lua": 'local X = require("SecondNature/Map/Missing")\nreturn {}\n'}))
        self.assertTrue(requires({"client/SecondNature/Map/Search.lua": 'local X = require "SecondNature/Autopilot/Care"\nreturn {}\n'}))
        self.assertTrue(requires({"client/SecondNature/Core/Lang/Num.lua": 'local X = require "SecondNature/Map/Words"\nreturn {}\n'}))
        # The same module required twice into the same top-level local is a copy; a local of another name or an inner one is not.
        twice = 'local Num = require "SecondNature/Core/Lang/Num"\nlocal R = {}\nlocal Num = require "SecondNature/Core/Lang/Num"\nreturn R\n'
        self.assertEqual(len(requires({"client/SecondNature/Map/Random.lua": twice})), 1)
        once = 'local Num = require "SecondNature/Core/Lang/Num"\nlocal N = require("SecondNature/Core/Lang/Num")\nlocal function f()\n    local Num = require "SecondNature/Core/Lang/Num"\n    return Num\nend\nreturn f\n'
        self.assertEqual(requires({"client/SecondNature/Map/Random.lua": once}), [])
        # A name built at run time is not read, and a require in a comment or a string is not one.
        quiet = 'local n = "x"\nlocal X = require("SecondNature/Map/" .. n)\n-- require "SecondNature/Map/Missing"\nlocal s = \'require "SecondNature/Map/Missing"\'\nreturn {}\n'
        self.assertEqual(requires({"client/SecondNature/Map/Search.lua": quiet}), [])

    def text(self, change=None, table=None, dynamic=None, remove=()):
        change = dict(change or {})
        if table is not None:
            change["shared/Translate/EN/UI.json"] = table
        tree = self.tree(change, remove)
        return sc.text_problems(tree.lua(), tree.root, tree.root / "shared/Translate/EN/UI.json", dynamic={} if dynamic is None else dynamic, defaults=set())

    def test_a_text_key_used_must_be_defined_and_one_defined_must_be_used(self):
        used_missing = self.text({"client/SecondNature/Map/Search.lua": 'local t = require("SecondNature/Map/Words").t\nlocal a, b = t("title"), t("missing")\nreturn a\n'})
        self.assertEqual(len(used_missing), 1)
        self.assertIn("map_missing", used_missing[0])
        defined_unused = self.text(table='{\n"UI_SecondNature_map_title": "T",\n"UI_SecondNature_map_spare": "S"\n}\n')
        self.assertEqual(len(defined_unused), 1)
        self.assertIn("map_spare", defined_unused[0])
        literal = self.text({"client/SecondNature/Map/Search.lua": 'return getText("UI_SecondNature_map_nothing")\n'})
        self.assertTrue(any("map_nothing" in problem for problem in literal))

    def test_a_key_built_at_run_time_needs_its_start_listed(self):
        built = {"client/SecondNature/Map/Search.lua": 'local Words = require "SecondNature/Map/Words"\nreturn Words.t("kind_" .. 1), Words.t("title")\n'}
        table = '{\n"UI_SecondNature_map_title": "T",\n"UI_SecondNature_map_kind_a": "A"\n}\n'
        unlisted = self.text(built, table)
        self.assertTrue(any("not in DYNAMIC" in problem for problem in unlisted), unlisted)
        self.assertTrue(any("kind_a" in problem and "never used" in problem for problem in unlisted), unlisted)
        self.assertEqual(self.text(built, table, dynamic={"map_kind_": "per kind"}), [])
        # A listed start that no key begins with is itself a problem.
        self.assertTrue(self.text(built, table, dynamic={"map_kind_": "per kind", "map_gone_": "none"}))

    def test_json_must_be_valid_without_duplicate_keys_and_with_the_prefix(self):
        self.assertTrue(any("not valid JSON" in p for p in self.text(table='{"UI_SecondNature_map_title": "T",}')))
        twice = self.text(table='{\n"UI_SecondNature_map_title": "T",\n"UI_SecondNature_map_title": "U"\n}\n')
        self.assertTrue(any("twice" in problem for problem in twice))
        self.assertTrue(any("does not start with" in p for p in self.text(table='{\n"UI_SecondNature_map_title": "T",\n"Other_title": "x"\n}\n')))

    def test_a_module_with_no_text_written_yet_is_not_checked(self):
        # Autopilot text may be asked for before its keys exist in the file: only a module that has any key is held to the rule.
        code = {"client/SecondNature/Autopilot/Care.lua": 'return getText("UI_SecondNature_autopilot_hello")\n'}
        self.assertEqual(self.text(code), [])
        both = self.text(code, table='{\n"UI_SecondNature_map_title": "T",\n"UI_SecondNature_autopilot_other": "O"\n}\n')
        self.assertTrue(any("autopilot_hello" in p for p in both) and any("autopilot_other" in p for p in both), both)

    def test_the_real_tree_has_every_name_on_the_read_list_once(self):
        self.assertGreater(len(sc.known_globals()), 300)
        self.assertEqual(sc.known_globals()["getText"].split(":")[0], "game function")


if __name__ == "__main__":
    unittest.main()
