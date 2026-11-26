#!/usr/bin/env python3
"""Everything that can be checked without starting the game.

  python3 tools/check.py [--game /path/to/ProjectZomboid/projectzomboid]
"""
import argparse, json, pathlib, re, subprocess, sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
MOD = ROOT / "Contents/mods/KnoxAtlas"
LUA = MOD / "42/media/lua"
problems = []


def problem(text):
    problems.append(text)
    print("PROBLEM", text)


def sources():
    return sorted((LUA / "client").rglob("*.lua"))


def check_lua():
    for path in sources():
        name = path.relative_to(ROOT)
        text = path.read_text(encoding="utf-8")
        result = subprocess.run(["luac5.1", "-p", str(path)], capture_output=True, text=True)
        if result.returncode:
            problem(result.stderr.strip())
        if not text.isascii():
            problem(f"{name}: Kahlua corrupts non-ASCII source text")
        for number, line in enumerate(text.splitlines(), 1):
            code = line.split("--")[0]
            if re.search(r"(?<![\w.:])next\(", code):
                problem(f"{name}:{number}: Kahlua has no next()")
            if re.search(r"coroutine\.", code):
                problem(f"{name}:{number}: a Java error inside a coroutine corrupts pcall")
            if "goto " in code:
                problem(f"{name}:{number}: not Lua 5.1")
    for path in LUA.rglob("*.lua"):
        if "client" not in path.relative_to(LUA).parts:
            problem(f"{path.relative_to(ROOT)}: executable code must be client-only")


def check_globals():
    """Nothing but the mod's one table may be created globally."""
    for path in sources():
        listing = subprocess.run(["luac5.1", "-l", "-l", "-p", str(path)], capture_output=True, text=True).stdout
        for name in set(re.findall(r"SETGLOBAL\s+-?\d+\s+-?\d+\s*;\s*(\w+)", listing)):
            if name != "KnoxAtlas":
                problem(f"{path.relative_to(ROOT)}: creates global {name}")


def check_requires():
    for path in sources():
        for name in re.findall(r'require\(?\s*"(KnoxAtlas/[^"]+)"', path.read_text()):
            if not (LUA / "client" / (name + ".lua")).is_file():
                problem(f"{path.relative_to(ROOT)}: requires missing {name}")


# Keys assembled at run time, as prefix -> the values that can follow it.
DYNAMIC = {
    "cat_": r'id = "(\w+)", icon = "map_\w+", rooms',
    "chance": None, "color_": None, "icon_": None, "kind_": None, "layer_": None, "obj_": None, "opt_": None,
    "progress_": None, "restock_never_": None, "restock_": None, "road_": None, "stop_": None, "turn_": None, "why": None, "found_": None, "floor": None, "opt_group_": None, "settingNotHere_": None, "source_": None, "source_first_": None, "revisit_": None, "flt_allOfChip_": None, "flt_allOf_": None, "flt_known_": None, "flt_unknown_": None,
}


def check_text():
    table = json.loads((LUA / "shared/Translate/EN/UI.json").read_text())
    text = "\n".join(p.read_text() for p in sources())
    used = {k for k in re.findall(r'(?<![\w.])t\("(\w+)"', text)} | {k for k in re.findall(r'Theme\.t\("(\w+)"', text)}
    used |= {k for k in re.findall(r'"UI_KnoxAtlas_(\w+)"', text)} | {k for k in re.findall(r'Game\.tel{1,2}d?\("(\w+)"', text)} | {k for k in re.findall(r'Game\.told\("(\w+)"', text)}
    used = {k for k in used if k not in DYNAMIC}
    for key in sorted(used):
        if "UI_KnoxAtlas_" + key not in table:
            problem(f"text {key} is used but not defined")
    for key in table:
        short = key.removeprefix("UI_KnoxAtlas_")
        if short not in used and not any(short.startswith(p) for p in DYNAMIC):
            problem(f"text {short} is defined but never used")
    for value in re.findall(DYNAMIC["cat_"], text):
        if "UI_KnoxAtlas_cat_" + value not in table:
            problem(f"text cat_{value} is missing")
    # Every setting needs a name, a tooltip, and a name for each of its choices.
    options = (LUA / "client/KnoxAtlas/Options.lua").read_text()
    for sid, body in re.findall(r'\{ id = "(\w+)", kind = "\w+"(.*?)\},?\n', options):
        need = [f"opt_{sid}", f"opt_{sid}_tip"]
        items = re.search(r'items = \{(.*?)\}', body)
        if items:
            need += [f"opt_{sid}_{i}" for i in re.findall(r'"(\w+)"', items.group(1))]
        for key in need:
            if "UI_KnoxAtlas_" + key not in table:
                problem(f"text {key} is missing")
        group = re.search(r'group = "(\w+)"', body)
        if group and "UI_KnoxAtlas_opt_group_" + group.group(1) not in table:
            problem(f"text opt_group_{group.group(1)} is missing")
    icons = re.search(r"Places\.icons = \{(.*?)\}", text).group(1)
    for value in re.findall(r'"(\w+)"', icons):
        if "UI_KnoxAtlas_icon_" + value not in table:
            problem(f"text icon_{value} is missing")


def check_game(game):
    media = game / "media"
    art = {p.stem for p in (media / "ui/LootableMaps").glob("map_*.png")}
    text = "\n".join(p.read_text() for p in sources())
    for name in sorted(set(re.findall(r'"(map_\w+)"', text))):
        if name not in art:
            problem(f"the game has no map symbol {name}")
    vanilla = "\n".join(p.read_text(errors="replace") for p in (media / "lua/client").rglob("*.lua"))
    for name in sorted(set(re.findall(r'"(media/ui/[^"]+\.png)"', text))):
        # Some textures live in packs; the game's own Lua naming one is proof enough.
        if not (game / name).is_file() and name not in vanilla:
            problem(f"the game has no texture {name}")


def check_tests(game):
    command = ["lua5.1", "tests/run.lua"] + ([str(game / "media")] if game else [])
    result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True)
    print(result.stdout.strip().splitlines()[-1])
    if result.returncode:
        problem("tests failed\n" + result.stdout)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--game", type=pathlib.Path)
    args = parser.parse_args()
    check_lua()
    check_globals()
    check_requires()
    check_text()
    if args.game:
        check_game(args.game.expanduser())
    check_tests(args.game.expanduser() if args.game else None)
    # Test-only data stays out of what ships: no shipped Lua may reach the lab's REPL,
    # its explorer or its test packs (REL-03).
    for path in (MOD / "42/media/lua").rglob("*.lua"):
        text = path.read_text(errors="replace")
        for marker in ("AtlasLab", "explore.lua", "KAPack", "EXPLORE_SEED", "lab/"):
            if marker in text:
                problem(f"{path.relative_to(ROOT)}: refers to test-only {marker}")
    # Every PRD requirement has a status and the report is current.
    trace = subprocess.run([sys.executable, str(ROOT / "tools/trace.py"), "--check"], capture_output=True, text=True)
    if trace.returncode != 0:
        problem("traceability: " + (trace.stderr or trace.stdout).strip())
    print("ok" if not problems else f"{len(problems)} problem(s)")
    sys.exit(bool(problems))


if __name__ == "__main__":
    main()
