"""The two source checks of the item card (tools/verify.py), against files made for the purpose: each must fail on what it is for."""
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
import verify


class CardChecks(unittest.TestCase):
    def run_names(self, source):
        with tempfile.TemporaryDirectory() as folder:
            lua = Path(folder) / "Card.lua"
            lua.write_text(source, encoding="utf-8")
            evidence = Path(folder) / "evidence"
            evidence.mkdir()
            with mock.patch.object(verify, "CARD_FILES", (lua,)), mock.patch.object(verify, "ROOT", Path(folder)):
                return verify.card_names_no_mod(evidence)["passed"]

    def run_keys(self, source, keys):
        with tempfile.TemporaryDirectory() as folder:
            lua = Path(folder) / "Card.lua"
            lua.write_text(source, encoding="utf-8")
            game = Path(folder) / "game"
            translate = game / "media/lua/shared/Translate/EN"
            translate.mkdir(parents=True)
            # More than 50 keys of one family, so the family counts as the game's own.
            lines = ['"%s": "x",' % key for key in keys + ["Tooltip_filler_%d" % n for n in range(60)]]
            (translate / "Tooltip_EN.txt").write_text("\n".join(lines), encoding="utf-8")
            evidence = Path(folder) / "evidence"
            evidence.mkdir()
            with mock.patch.object(verify, "CARD_FILES", (lua,)), mock.patch.object(verify, "ROOT", Path(folder)):
                return verify.card_text_keys(evidence, game)["passed"]

    def test_the_card_names_no_other_mod_and_no_former_name(self):
        self.assertTrue(self.run_names('local Theme = require "SecondNature/Core/UI/Theme"\nreturn {}\n'))
        for name in ("AutoMindful", "NeatUI", "ShelfAware", "LootBox", "ZedWatch", "KnoxAtlas", "SecondNature/Autopilot/Options"):
            with self.subTest(name=name):
                self.assertFalse(self.run_names("-- " + name + "\nreturn {}\n"))

    def test_a_key_built_at_run_time_must_have_its_start_listed(self):
        source = 'local function t(x) return getText("Tooltip_item_" .. x) end'
        self.assertTrue(self.run_keys(source, ["Tooltip_item_weight"]))
        unlisted = 'local function t(x) return getText("Tooltip_unlisted_" .. x) end'
        # A game key does start with it, and the check still fails: the start is not one the card was said to build.
        self.assertFalse(self.run_keys(unlisted, ["Tooltip_unlisted_one"]))

    def test_a_key_that_is_not_the_games_fails(self):
        self.assertFalse(self.run_keys('return getText("Tooltip_no_such_key")', ["Tooltip_item_weight"]))
        self.assertTrue(self.run_keys('return getText("Tooltip_item_weight")', ["Tooltip_item_weight"]))


if __name__ == "__main__":
    unittest.main()
