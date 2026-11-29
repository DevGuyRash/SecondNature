#!/usr/bin/env python3
"""Everything that can be checked without starting the game.

  python3 tools/check.py [--game /path/to/ProjectZomboid/projectzomboid] [--list-allowed] [--write-mutators]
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
            if re.search(r"\bZombRand\w*\s*\(|\bmath\.random(seed)?\b", code):
                problem(f"{name}:{number}: draws from a random stream the game and other mods share; use Util.random")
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


# Globals the shipped code may read: Lua's own, and the game's (each one read today was
# looked up in the vanilla Lua or with javap). A name read as a global that is in neither is
# almost always a local used before the line that defines it (in Lua a later "local function"
# is not seen by code above it): it reads nil, and fails only when that line runs.
LUA_GLOBALS = {"ipairs", "pairs", "string", "math", "table", "require", "tostring", "tonumber", "type", "pcall",
    "error", "select", "setmetatable", "getmetatable", "unpack", "next", "rawget", "rawset", "print", "os", "assert", "loadstring"}
GAME_GLOBALS = {"getTimestampMs", "getGameTime", "getText", "isClient", "getCore", "ISWorldMap_instance", "ISWorldMap",
    "instanceof", "getWorld", "Events", "KnoxAtlas", "ISPanelJoypad", "getTextOrNull", "JoypadState", "setJoypadFocus",
    "Keyboard", "ISTimedActionQueue", "ISPanel", "isGamePaused", "getPlayerMiniMap", "getPlayer", "PZAPI", "Joypad",
    "ISMiniMapInner", "ISInventoryTransferAction", "ISBaseTimedAction", "getTimestamp", "getSandboxOptions",
    "getPlayerContextMenu", "UIFont", "ISContextMenu", "getTexture", "getTextManager", "getMouseY", "getMouseX", "getDebug",
    "wasMouseActiveMoreRecentlyThanJoypad", "ISButton", "HaloTextHelper", "getServerOptions", "getScriptManager",
    "getGameSpeed", "writeLog", "WorldMapVisited", "WorldGenParams", "ResourceType", "ProceduralDistributions", "MainScreen",
    "ISModalDialog", "getSpecificPlayer", "getModInfoByID", "getAccessLevel", "VehicleDistributions", "UIWorldMap",
    "Translator", "SuburbsDistributions", "SafeHouse", "OnScreenKeyboard", "ModData", "ItemPickerJava",
    "ISWorldObjectContextMenu", "ISToolTip", "ISTextEntryBox", "ISTextBox", "isServer", "IsoObjectPicker",
    "isMouseButtonDown", "isCtrlKeyDown", "isShiftKeyDown", "getNumActivePlayers", "getSoundManager", "getPlayerVehicleDashboard", "getPlayerLoot",
    "getPlayerHotbar", "getMouseYScaled", "getMouseXScaled", "getModFileReader", "getLotDirectories", "getFileWriter",
    "getFileReader", "getAverageFPS", "getActivatedMods", "fileExists", "ISMoveableSpriteProps", "ISInventoryPane", "getCell",
    "getOnlinePlayers", "IsoDoor"}


def check_global_reads():
    """Every global the shipped code reads is Lua's or the game's: anything else is a local
    read before it is defined, which is nil at run time."""
    for path in sources():
        listing = subprocess.run(["luac5.1", "-l", "-p", str(path)], capture_output=True, text=True).stdout
        for name in sorted(set(re.findall(r"GETGLOBAL\s+-?\d+\s+-?\d+\s*;\s*(\w+)", listing))):
            if name not in LUA_GLOBALS and name not in GAME_GLOBALS:
                problem(f"{path.relative_to(ROOT)}: reads global {name}, which is neither Lua's nor the game's (a local used before it is defined?)")


def check_requires():
    for path in sources():
        for name in re.findall(r'require\(?\s*"(KnoxAtlas/[^"]+)"', path.read_text()):
            if not (LUA / "client" / (name + ".lua")).is_file():
                problem(f"{path.relative_to(ROOT)}: requires missing {name}")


# Keys assembled at run time, as prefix -> the values that can follow it.
DYNAMIC = {
    "cat_": r'id = "(\w+)", icon = "map_\w+", rooms',
    "chance": None, "color_": None, "icon_": None, "kind_": None, "layer_": None, "obj_": None, "opt_": None,
    "progress_": None, "restock_never_": None, "restock_": None, "road_": None, "stop_": None, "turn_": None, "why": None, "found_": None, "floor": None, "opt_group_": None, "settingNotHere_": None, "source_": None, "source_first_": None, "revisit_": None, "flt_allOfChip_": None, "flt_allOf_": None, "flt_known_": None, "flt_unknown_": None, "recipe_": None, "facet_": None, "facet_evidence_": None, "facet_detour_": None, "facet_access_": None, "way_": None, "facet_fresh_": None, "facet_state_": None, "ev_": None,
}


def check_text():
    table = json.loads((LUA / "shared/Translate/EN/UI.json").read_text())
    text = "\n".join(p.read_text() for p in sources())
    used = {k for k in re.findall(r'(?<![\w.])t\("(\w+)"', text)} | {k for k in re.findall(r'Theme\.t\("(\w+)"', text)}
    # Keys a pure module passes to the `say` it is given, and the loot tags Why names one by one.
    used |= {k for k in re.findall(r'(?<![\w.])say\("(\w+)"\s*[,)]', text)} | {k for k in re.findall(r'"(lootTag_\w+)"', text)}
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
    # The words of each state of a way in (Why.WAYS) and each access value.
    ways = re.search(r'Why\.WAYS = \{(.*?)\}', text, re.S)
    for value in re.findall(r'= "(\w+)"', ways.group(1) if ways else ""):
        if "UI_KnoxAtlas_way_" + value not in table:
            problem(f"text way_{value} is missing")
    for value in ("open", "closed"):
        if "UI_KnoxAtlas_facet_access_" + value not in table:
            problem(f"text facet_access_{value} is missing")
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


def method_body(listing, name):
    """The disassembly of one method of a javap -c listing."""
    match = re.search(r"\n  [^\n]*\b" + re.escape(name) + r"\([^\n]*\n    Code:\n(.*?)(?=\n\n|\Z)", listing, re.S)
    return match.group(1) if match else ""


def check_mechanics(game):
    """Restock.MECHANICS (RSP-02) against the game's own zombie.LootRespawn: what can be seen in
    its bytecode must agree with the table, so a game update that changes the class is noticed
    when the jar is checked, not when a player is told the wrong thing."""
    jar = game / "projectzomboid.jar"
    if not jar.is_file():
        problem(f"no {jar} to check the restock mechanics against")
        return
    listing = subprocess.run(["javap", "-p", "-c", "-cp", str(jar), "zombie.LootRespawn"], capture_output=True, text=True).stdout
    if not listing:
        problem("javap could not read zombie.LootRespawn")
        return
    update, chunk, area, container = (method_body(listing, n) for n in ("update", "checkChunk", "respawnInChunk", "respawnInContainer"))
    facts = [
        ("a client never respawns loot (update)", "GameClient.client" in update.split("\n")[0]),
        ("an interval of 0 or less is off (checkChunk)", re.search(r"getRespawnInterval.*?istore_1\s+\d+: iload_1\s+\d+: ifgt", chunk, re.S) is not None),
        ("no check before one interval of world age (checkChunk)", re.search(r"getWorldAgeHours.*?dcmpg\s+\d+: ifge", chunk, re.S) is not None),
        ("hour = 7 + int(age / interval) * interval (checkChunk)", re.search(r"bipush\s+7.*?ddiv\s+\d+: d2i\s+\d+: iload_1\s+\d+: imul\s+\d+: iadd", chunk, re.S) is not None),
        ("only TownZone, TownZones and TrailerPark (respawnInChunk)", all(f"String {z}\n" in area for z in ("TownZone", "TownZones", "TrailerPark")) and area.count("ldc") == 3),
        ("the zone is looked up at ground level, then every level is walked (respawnInChunk)", "getGridSquare:(III)" in area and "iconst_0\n" in area and "getMinLevel" in area and "getMaxLevel" in area),
        ("construction, seen hours and safehouse (respawnInChunk)", all(w in area for w in ("constructionPreventsLootRespawn", "seenHoursPreventLootRespawn", "safehousePreventsLootRespawn", "haveConstruction", "getHoursSinceLastSeen", "SafeHouse.getSafeHouse"))),
        ("looted containers only, not corpses, player-built or composters (respawnInChunk)", all(w in area for w in ("isHasBeenLooted", "IsoDeadBody", "IsoThumpable", "IsoCompost")) and "ItemContainer.explored" in area),
        ("strictly fewer than the limit (respawnInContainer)", re.search(r"maxItemsForLootRespawn.*?getValue:\(\)I\s+\d+: istore_3\s+\d+: iload_2\s+\d+: iload_3\s+\d+: if_icmplt", container, re.S) is not None),
        ("the refill is the ordinary loot roll, and looted is cleared only when it added something (respawnInContainer)", re.search(r"fillContainer.*?if_icmpne\s+\d+\s+\d+: return.*?setHasBeenLooted:\(Z\)V", container, re.S) is not None),
    ]
    for what, ok in facts:
        if not ok:
            problem(f"Restock.MECHANICS says this, the game's LootRespawn no longer shows it: {what}")
    # The table lists each fact once, in this order.
    text = (LUA / "client/KnoxAtlas/Restock.lua").read_text()
    ids = re.findall(r'\{ id = "(\w+)", rule = ', text)
    if len(ids) != len(facts):
        problem(f"Restock.MECHANICS has {len(ids)} facts and this check looks at {len(facts)} places")


def check_tests(game):
    command = ["lua5.1", "tests/run.lua"] + ([str(game / "media")] if game else [])
    result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True)
    print(result.stdout.strip().splitlines()[-1])
    if result.returncode:
        problem("tests failed\n" + result.stdout)


def check_regex_fuzz():
    """The pattern matcher against Python's re (QRY-05), a modest seeded run; tools/fuzz_regex.py
    --count 8000 --long --seed N is the long one."""
    result = subprocess.run([sys.executable, str(ROOT / "tools/fuzz_regex.py"), "--count", "400"], cwd=ROOT, capture_output=True, text=True)
    print(result.stdout.strip().splitlines()[0] if result.stdout.strip() else result.stderr.strip())
    if result.returncode:
        problem("regex fuzz\n" + result.stdout + result.stderr)


def check_world_calls(game, listing):
    """No call that changes the world or sends to the server, but those allowed (DEP-04,
    tools/worldcalls.py); the check itself must refuse calls planted in a scratch file."""
    import tempfile
    import worldcalls
    if game:
        fresh = worldcalls.generate(game)
        if set(fresh) != set(worldcalls.load()):
            problem("tools/world-mutators.txt is not what this game build gives: run tools/check.py --game DIR --write-mutators")
    allowed = worldcalls.check(problem, listing=listing)
    with tempfile.TemporaryDirectory() as scratch:
        for failure in worldcalls.selftest(pathlib.Path(scratch)):
            problem("the world-call check misses a planted call: " + failure)
    print(f"world calls: none refused; {len(allowed)} allowed, each with its reason (--list-allowed)")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--game", type=pathlib.Path)
    parser.add_argument("--write-mutators", action="store_true", help="with --game: rebuild tools/world-mutators.txt from javap and the vanilla Lua")
    parser.add_argument("--list-allowed", action="store_true", help="print every allowed call that changes something outside the mod, and why")
    args = parser.parse_args()
    if args.write_mutators:
        import worldcalls
        if not args.game:
            sys.exit("--write-mutators needs --game")
        print(f"{worldcalls.write(args.game.expanduser())} names written to {worldcalls.LIST}")
    check_lua()
    check_globals()
    check_global_reads()
    check_requires()
    check_text()
    check_world_calls(args.game.expanduser() if args.game else None, args.list_allowed)
    if args.game:
        check_game(args.game.expanduser())
        check_mechanics(args.game.expanduser())
    check_tests(args.game.expanduser() if args.game else None)
    check_regex_fuzz()
    # Test-only data stays out of what ships: no shipped Lua may reach the lab's REPL,
    # its explorer or its test packs (REL-03).
    for path in (MOD / "42/media/lua").rglob("*.lua"):
        text = path.read_text(errors="replace")
        for marker in ("AtlasLab", "explore.lua", "KAPack", "EXPLORE_SEED", "lab/"):
            if marker in text:
                problem(f"{path.relative_to(ROOT)}: refers to test-only {marker}")
    # An older KnoxAtlas over this one's files writes nothing (SYS-07); needs the git history.
    result = subprocess.run([sys.executable, str(ROOT / "tools/downgrade.py")], cwd=ROOT, capture_output=True, text=True)
    for line in result.stdout.strip().splitlines():
        if line.startswith("downgrade"):
            print(line)
    if result.returncode:
        problem("downgrade\n" + result.stdout + result.stderr)
    # The Workshop package's checks catch what they are for (REL-07; tools/package.py builds it).
    result = subprocess.run([sys.executable, str(ROOT / "tools/package.py"), "--selftest"], cwd=ROOT, capture_output=True, text=True)
    print((result.stdout.strip().splitlines() or [result.stderr.strip()])[-1])
    if result.returncode:
        problem("package self-test\n" + result.stdout + result.stderr)
    # The release archive is built from the commit, never the working tree (tools/build.py).
    result = subprocess.run([sys.executable, str(ROOT / "tools/build.py"), "--selftest"], cwd=ROOT, capture_output=True, text=True)
    print((result.stdout.strip().splitlines() or [result.stderr.strip()])[-1])
    if result.returncode:
        problem("build self-test\n" + result.stdout + result.stderr)
    # Every PRD requirement has a status and the report is current.
    trace = subprocess.run([sys.executable, str(ROOT / "tools/trace.py"), "--check"], capture_output=True, text=True)
    if trace.returncode != 0:
        problem("traceability: " + (trace.stderr or trace.stdout).strip())
    print("ok" if not problems else f"{len(problems)} problem(s)")
    sys.exit(bool(problems))


if __name__ == "__main__":
    main()
