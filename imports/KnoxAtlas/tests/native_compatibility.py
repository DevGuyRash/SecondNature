#!/usr/bin/env python3
import subprocess
import sys
import tempfile
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]


class NativeGlobalCompatibility(unittest.TestCase):
    def check_source(self, source, expected, diagnostic="Tables.any"):
        with tempfile.TemporaryDirectory(prefix="atlas-native-global-") as temporary:
            path = Path(temporary) / "source.lua"
            path.write_text(source, encoding="utf-8")
            result = subprocess.run([sys.executable, str(ROOT / "tools/check_native_lua.py"), str(path)],
                                    text=True, capture_output=True, timeout=20)
        self.assertEqual(result.returncode, expected, result.stdout + result.stderr)
        if expected:
            self.assertIn(diagnostic, result.stderr)

    def test_rejects_the_actual_missing_global_call(self):
        self.check_source("return next({})", 1)

    def test_rejects_a_missing_global_passed_as_a_function(self):
        self.check_source("local run=next; return run({})", 1)

    def test_preserves_native_iterator_methods(self):
        self.check_source("local iterator={next=function() return 1 end}; return iterator:next()", 0)

    def test_preserves_explicit_local_bindings(self):
        self.check_source("local next=function(value) return value[1] end; return next({1})", 0)

    def test_does_not_treat_fixture_text_or_comments_as_code(self):
        self.check_source('-- next({})\nlocal text="next({})"; return text', 0)

    def test_does_not_treat_an_ordinary_field_as_a_global(self):
        self.check_source("local node={next=2}; return node.next", 0)


class NativeOwnedDependencies(unittest.TestCase):
    check_source = NativeGlobalCompatibility.check_source

    def test_rejects_missing_literal_owned_modules(self):
        for source in ('require "KnoxAtlas/DefinitelyAbsent"',
                       "return require('KnoxAtlas/DefinitelyAbsent')",
                       'require [[KnoxAtlas/DefinitelyAbsent]]'):
            with self.subTest(source=source):
                self.check_source(source, 1, "missing owned Lua module KnoxAtlas/DefinitelyAbsent")

    def test_preserves_existing_literal_owned_modules(self):
        self.check_source('return require "KnoxAtlas/Json"', 0)

    def test_preserves_game_modules(self):
        self.check_source('require "ISUI/ISPanel"', 0)

    def test_preserves_local_parameter_and_method_shadows(self):
        sources = (
            'local require=function(value) return value end; return require "KnoxAtlas/Absent"',
            'local function run(require) return require("KnoxAtlas/Absent") end; return run',
            'local require=function() end; return function() return require("KnoxAtlas/Absent") end',
            'local owner={}; return owner:require("KnoxAtlas/Absent")',
            'local owner={}; return owner.require("KnoxAtlas/Absent")',
            'require "KnoxAtlas/Json"; do local require=function(value) return value end; require "KnoxAtlas/Absent" end',
        )
        for source in sources:
            with self.subTest(source=source):
                self.check_source(source, 0)

    def test_does_not_treat_fixture_text_or_comments_as_dependencies(self):
        self.check_source('-- require "KnoxAtlas/Absent"\n--[=[ require(\'KnoxAtlas/Absent\') ]=]\nlocal text="require \\"KnoxAtlas/Absent\\""; return text', 0)

    def test_does_not_claim_to_resolve_computed_modules(self):
        for source in ('local name="Json"; return require("KnoxAtlas/" .. name)',
                       'return require("KnoxAtlas/" .. "Absent")',
                       'local name="KnoxAtlas/Absent"; return require(name)'):
            with self.subTest(source=source):
                self.check_source(source, 0)

    def test_checks_a_global_call_after_a_local_scope(self):
        self.check_source('do local require=function() end end; require "KnoxAtlas/DefinitelyAbsent"',
                          1, "missing owned Lua module KnoxAtlas/DefinitelyAbsent")


if __name__ == "__main__":
    unittest.main()
