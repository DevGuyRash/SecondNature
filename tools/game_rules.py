"""Check Second Nature's copy of the game's rules against the installed game.

Nutrition.lua runs B42's own rules forward (zombie.characters.BodyDamage.Nutrition,
and the protein band in IsoGameCharacter$XP.AddXP). The values are read live from
the survivor; the rules are constants of the game. This reads those constants from
projectzomboid.jar with javap, so a game update that changes one fails here instead
of quietly making every forecast wrong. The server clock sync interval
(GameTime.SYNC_CLOCK_MS) is checked the same way, and so are the moodle tier
lines MoodleClock.lua copies from MoodleStat (which Lua cannot read), and
the Strength and Fitness idle-decay numbers SkillDecay.lua replays from the
game's XpSystem/XpUpdate.lua, and the heal rates with and without a dressing
HealRates.lua copies from BodyPart.DamageUpdate.
"""

import argparse
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
CLIENT = ROOT / "mods/SecondNature/common/media/lua/client"
NUTRITION = "zombie.characters.BodyDamage.Nutrition"
XP = "zombie.characters.IsoGameCharacter$XP"
GAMETIME = "zombie.GameTime"
MOODLESTAT = "zombie.characters.Moodles.MoodleStat"
BODYPART = "zombie.characters.BodyDamage.BodyPart"

# Each rule and where the game keeps it: a constant field, or a literal in a method.
# A rule given as "a/b" is checked as the ratio (the game stores a multiplier).
EXPECTED = [
    ("decay.carbs", NUTRITION, "field", "carbohydratesDecreraseMale"),
    ("decay.fat", NUTRITION, "field", "lipidsDecreraseMale"),
    ("decay.protein", NUTRITION, "field", "proteinsDecreraseMale"),
    ("burn.resting", NUTRITION, "field", "caloriesDecreaseMaleNormal"),
    ("burn.running", NUTRITION, "field", "caloriesDecreaseMaleExercise"),
    ("burn.asleep", NUTRITION, "field", "caloriesDecreaseMaleSleeping"),
    ("gain.line", NUTRITION, "field", "caloriesToGainWeightMale"),
    ("gain.full", NUTRITION, "field", "caloriesToGainWeightMaxMale"),
    ("gain.rate", NUTRITION, "field", "weightGain"),
    ("loss.full", NUTRITION, "field", "caloriesDecreaseMax"),
    ("loss.rate", NUTRITION, "field", "weightLoss"),
    ("burn.walking/burn.running", NUTRITION, "updateCalories", None),
    ("burn.sprinting/burn.running", NUTRITION, "updateCalories", None),
    ("gain.slow", NUTRITION, "updateWeight", None),
    ("gain.fast", NUTRITION, "updateWeight", None),
    ("gain.perKg", NUTRITION, "updateWeight", None),
    ("gain.rich", NUTRITION, "updateWeight", None),
    ("gain.richer", NUTRITION, "updateWeight", None),
    ("gain.richBoost", NUTRITION, "updateWeight", None),
    ("gain.richerBoost", NUTRITION, "updateWeight", None),
    ("gain.slowBelow", NUTRITION, "updateWeight", None),
    ("gain.fastAbove", NUTRITION, "updateWeight", None),
    ("weight.reference", NUTRITION, "updateWeight", None),
    ("weight.reference", NUTRITION, "updateCalories", None),
    ("loss.perKg", NUTRITION, "updateWeight", None),
    ("loss.from", NUTRITION, "updateWeight", None),
    ("calories.low", NUTRITION, "setCalories", None),
    ("calories.high", NUTRITION, "setCalories", None),
    ("macros.low", NUTRITION, "setCarbohydrates", None),
    ("macros.high", NUTRITION, "setCarbohydrates", None),
    ("weight.floor", NUTRITION, "setWeight", None),
    ("bands.1", NUTRITION, "applyTraitFromWeight", None),
    ("bands.2", NUTRITION, "applyTraitFromWeight", None),
    ("bands.3", NUTRITION, "applyTraitFromWeight", None),
    ("bands.4", NUTRITION, "applyTraitFromWeight", None),
    ("bands.5", NUTRITION, "applyTraitFromWeight", None),
    ("protein.bonus", XP, "AddXP", None),
    ("protein.bonusTop", XP, "AddXP", None),
    ("protein.penalty", XP, "AddXP", None),
    ("protein.bonusXp", XP, "AddXP", None),
    ("protein.penaltyXp", XP, "AddXP", None),
    # How often a server sets the client's clock (Clock.syncMs): it bounds how far
    # a countdown can be set back.
    ("clock.syncMs", GAMETIME, "field", "SYNC_CLOCK_MS"),
]

# Prints every rule (and each band's upper weight) as one JSON object.
DUMP = r'''
package.path = "%s/?.lua;" .. package.path
local Nutrition = require "SecondNature/Autopilot/Nutrition"
local Clock = require "SecondNature/Autopilot/Clock"
local out = {string.format('"clock.syncMs": %%.17g', Clock.syncMs)}
for group, values in pairs(Nutrition.rules) do
    for key, value in pairs(values) do out[#out + 1] = string.format('"%%s.%%s": %%.17g', group, key, value) end
end
for index, band in ipairs(Nutrition.bands) do
    if band.upTo < math.huge then out[#out + 1] = string.format('"bands.%%d": %%.17g', index, band.upTo) end
end
print("{" .. table.concat(out, ", ") .. "}")
'''

NUMBER = re.compile(r"//\s*(?:float|double|int|long)\s+(-?[0-9.]+(?:E-?[0-9]+)?)[fdl]?\b|\b(?:sipush|bipush)\s+(-?[0-9]+)"
                    r"|\b[fidl]const_(\d)\b")


def disassemble(javap: str, jar: Path, cls: str):
    text = subprocess.run([javap, "-c", "-p", "-constants", "-cp", str(jar), cls],
                          check=True, capture_output=True, text=True).stdout
    fields = {name: float(value) for name, value in re.findall(
        r"^\s+(?:public|private) (?:static )?final (?:float|int|double|long) (\w+) = (-?[0-9.]+(?:E-?[0-9]+)?)[fdl]?;$", text, re.M)}
    methods, current = {}, None
    for line in text.splitlines():
        header = re.match(r"^  \S.*?\b(\w+)\(.*\);$", line)
        if header:
            current = methods.setdefault(header.group(1), set())
        elif current is not None:
            for match in NUMBER.finditer(line):
                current.add(float(match.group(1) or match.group(2) or match.group(3)))
    return fields, methods


def same(a: float, b: float) -> bool:
    return abs(a - b) <= 1e-6 * max(1.0, abs(a), abs(b))


def ours(rules: dict, key: str) -> float:
    if "/" in key:
        top, bottom = key.split("/")
        return rules[top] / rules[bottom]
    return rules[key]


# MoodleClock's tier lines, one JSON object of name -> {lines, falling}.
MOODLES = r'''
package.path = "%s/?.lua;" .. package.path
local MoodleClock = require "SecondNature/Autopilot/MoodleClock"
local out = {}
for _, kind in ipairs(MoodleClock.kinds) do
    if kind.lines then
        local lines = {}
        for index, value in ipairs(kind.lines) do lines[index] = string.format("%%.17g", value) end
        out[#out + 1] = string.format('"%%s": {"lines": [%%s], "falling": %%s}', kind.name, table.concat(lines, ", "), tostring(kind.falling == true))
    end
end
print("{" .. table.concat(out, ", ") .. "}")
'''


def moodle_stats(javap: str, jar: Path) -> dict[str, list[float]]:
    """Each MoodleType's five thresholds as MoodleStat's static initialiser registers them."""
    text = subprocess.run([javap, "-c", "-p", "-constants", "-cp", str(jar), MOODLESTAT],
                          check=True, capture_output=True, text=True).stdout
    block = text[text.index("static {};"):]
    stats, name, numbers = {}, None, []
    for line in block.splitlines():
        moodle = re.search(r"Field zombie/scripting/objects/MoodleType\.(\w+):", line)
        if moodle:
            name, numbers = moodle.group(1), []
            continue
        for match in NUMBER.finditer(line):
            numbers.append(float(match.group(1) or match.group(2) or match.group(3)))
        if name and len(numbers) == 5:
            stats[name], name = numbers, None
    return stats


def check_moodles(javap: str, jar: Path, lua: str) -> tuple[int, list[str]]:
    ours_lines = json.loads(subprocess.run([lua, "-e", MOODLES % CLIENT.as_posix()], check=True,
                                           capture_output=True, text=True).stdout)
    game = moodle_stats(javap, jar)
    problems = []
    for name, kind in ours_lines.items():
        found = game.get(name)
        # Minimum, lowest, moderate, highest, maximum: a rising moodle's tiers start
        # past the last four, a falling one's (Endurance) at the first four.
        expected = found and (found[:4] if kind["falling"] else found[1:])
        if not expected or not all(same(a, b) for a, b in zip(kind["lines"], expected)):
            problems.append(f"moodle {name} lines {kind['lines']}, but MoodleStat registers {found}")
    return len(ours_lines), problems


# SkillDecay's numbers and the XpUpdate.lua source each is read from, by the
# expression the game uses it in (strength and fitness alike).
DECAY = {
    "start": r"(strength|fitness)UpTimer > (-?\d+) and",
    "every": r"(strength|fitness)UpTimer / (-?\d+)\)",
    "reset": r"(strength|fitness)UpTimer > (-?\d+) then",
    "fresh": r"tonumber\(modData\.(strength|fitness)UpTimer\) or (-?\d+)",
    "trained": r"(strength|fitness)UpTimer = modData\.(?:strength|fitness)UpTimer - (-?\d+);",
}
DECAY_DUMP = r'''
package.path = "%s/?.lua;" .. package.path
local SkillDecay = require "SecondNature/Autopilot/SkillDecay"
print(string.format('{"start": %%d, "every": %%d, "reset": %%d, "fresh": %%d, "trained": %%d}',
    SkillDecay.start, SkillDecay.every, SkillDecay.reset, SkillDecay.fresh, SkillDecay.trained))
'''


def check_decay(game: Path, lua: str) -> tuple[int, list[str]]:
    source = (game / "media/lua/server/XpSystem/XpUpdate.lua").read_text(encoding="utf-8")
    ours_numbers = json.loads(subprocess.run([lua, "-e", DECAY_DUMP % CLIENT.as_posix()], check=True,
                                             capture_output=True, text=True).stdout)
    problems = []
    for key, pattern in DECAY.items():
        matches = re.findall(pattern, source)
        found = sorted({int(value) for _, value in matches})
        # Both skills must use the one number SkillDecay uses for both.
        if found != [ours_numbers[key]] or {skill for skill, _ in matches} != {"strength", "fitness"}:
            problems.append(f"decay.{key} = {ours_numbers[key]}, but XpUpdate.lua has {found or 'no such expression'}")
    return len(DECAY), problems


# HealRates: each kind's timer in BodyPart, and the rates printed as JSON.
HEAL_TIMERS = {"scratch": "Scratch", "cut": "Cut", "burn": "Burn", "bite": "Bite", "splint": "Fracture"}
HEAL_DUMP = r'''
package.path = "%s/?.lua;" .. package.path
local HealRates = require "SecondNature/Autopilot/HealRates"
local out = {}
for kind, rates in pairs(HealRates) do
    -- A splint is the bone's dressing; its Doctor formula is printed apart.
    out[#out + 1] = string.format('"%%s": {"dressed": %%.17g, "open": %%.17g}', kind, rates.dressed or rates.splinted, rates.open)
end
local s = HealRates.splint
out[#out + 1] = string.format('"splintFactor": {"add": %%d, "divide": %%d}', s.doctorAdd, s.doctorDivide)
print("{" .. table.concat(out, ", ") .. "}")
'''


def heal_literals(javap: str, jar: Path) -> dict[str, set[float]]:
    """Per wound timer, the numbers BodyPart.DamageUpdate uses between reading it and setting it.
    heal_literals.scaled: the numbers in a step that also multiplies by getSplintFactor."""
    text = subprocess.run([javap, "-c", "-p", "-constants", "-cp", str(jar), BODYPART],
                          check=True, capture_output=True, text=True).stdout
    start = text.index("public void DamageUpdate();")
    found, current, pending, scaled, factor = {}, None, [], {}, False
    for line in text[start:text.index("\n\n", start)].splitlines():
        getter = re.search(r"Method get(\w+)Time:\(\)F", line)
        if getter:
            current, pending, factor = getter.group(1), [], False
            continue
        if current:
            pending += [float(m.group(1)) for m in NUMBER.finditer(line) if m.group(1)]
            factor = factor or "getSplintFactor:()F" in line
            setter = re.search(r"Method set(\w+)Time:\(F\)V", line)
            if setter and setter.group(1) == current:
                found.setdefault(current, set()).update(pending)
                if factor:
                    scaled.setdefault(current, set()).update(pending)
                current = None
    heal_literals.scaled = scaled
    return found


def check_heal(javap: str, jar: Path, lua: str, game_folder: Path) -> tuple[int, list[str]]:
    ours_rates = json.loads(subprocess.run([lua, "-e", HEAL_DUMP % CLIENT.as_posix()], check=True,
                                           capture_output=True, text=True).stdout)
    game = heal_literals(javap, jar)
    problems = []
    formula = ours_rates.pop("splintFactor")
    source = (game_folder / "media/lua/shared/TimedActions/ISSplint.lua").read_text(encoding="utf-8")
    found = re.findall(r"splintFactor = \(self\.doctorLevel \+ (\d+)\) / (\d+)", source)
    if found != [(str(formula["add"]), str(formula["divide"]))]:
        problems.append(f"splint factor (Doctor + {formula['add']}) / {formula['divide']}, but ISSplint.lua has {found or 'no such line'}")
    for kind, rates in sorted(ours_rates.items()):
        timer = HEAL_TIMERS.get(kind)
        used = game.get(timer, set())
        for which in ("dressed", "open"):
            # Relative: these rates are millionths, an absolute tolerance would match anything.
            if not any(abs(value - rates[which]) <= 1e-9 * max(abs(value), abs(rates[which])) for value in used):
                problems.append(f"heal.{kind}.{which} = {rates[which]:g}, but BodyPart.DamageUpdate sets {timer}Time with {sorted(used)}")
        # The splint's rate is the one the game multiplies by the splint's factor.
        if kind == "splint" and not any(abs(v - rates["dressed"]) <= 1e-9 * v for v in heal_literals.scaled.get(timer, ())):
            problems.append(f"heal.splint.splinted = {rates['dressed']:g} is not the rate DamageUpdate multiplies by getSplintFactor")
        if not rates["dressed"] > rates["open"]:
            problems.append(f"heal.{kind}: dressed {rates['dressed']:g} should heal faster than open {rates['open']:g}")
    return 2 * len(ours_rates) + 1, problems


def check(game: Path) -> list[str]:
    jar = game / "projectzomboid.jar"
    javap = shutil.which("javap")
    lua = shutil.which("lua5.1")
    if not jar.is_file() or not javap or not lua:
        raise RuntimeError("Needs the installed game JAR, a JDK's javap and lua5.1")
    rules = json.loads(subprocess.run([lua, "-e", DUMP % CLIENT.as_posix()], check=True,
                                      capture_output=True, text=True).stdout)
    disassembled = {cls: disassemble(javap, jar, cls) for cls in {NUTRITION, XP, GAMETIME}}
    problems = []
    for key, cls, where, field in EXPECTED:
        value = ours(rules, key)
        fields, methods = disassembled[cls]
        if where == "field":
            found = fields.get(field)
            if found is None or not same(found, value):
                problems.append(f"{key} = {value:g}, but {cls}.{field} is {found}")
        elif not any(same(literal, value) for literal in methods.get(where, ())):
            problems.append(f"{key} = {value:g} is not among the numbers in {cls}.{where}")
    count, moodle_problems = check_moodles(javap, jar, lua)
    decay_count, decay_problems = check_decay(game, lua)
    heal_count, heal_problems = check_heal(javap, jar, lua, game)
    check.moodles = count + decay_count + heal_count
    return problems + moodle_problems + decay_problems + heal_problems


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game", type=Path, help="Project Zomboid install folder holding projectzomboid.jar")
    options = parser.parse_args()
    problems = check(options.game.expanduser().resolve())
    for problem in problems:
        print("MISMATCH", problem)
    total = len(EXPECTED) + getattr(check, "moodles", 0)
    print(f"{total - len(problems)} of {total} game rules match the installed game")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
