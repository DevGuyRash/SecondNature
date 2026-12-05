"""Source checks of tools/verify.py that cover the Map module only (the folder mods/.../client/SecondNature/Map). Like
tools/source_checks.py each `*_problems` function returns sentences, so a test can plant a violation in a scratch tree. By hand:

    python3 tools/map_checks.py [boundaries|live|console|test-markers|game|mechanics ...] [--game DIR]

  boundaries   which Map file may require which (ui, adapters of the game, plain modules) and no load-time cycle
  live         which Map file may touch the live objects of the game: only adapters, ui files, and listed readers
  console      Map writes nothing to the game's console or its files except through the core (print, writeLog, DebugLog, io,
               getFileWriter are not read), and no file of Map uses a key made from a character's name (privacy)
  test-markers no shipped Map Lua names the test harness or the lab
  game         with --game: every map symbol and texture Map names exists in the game or the mod
  mechanics    with --game: Restock.MECHANICS agrees with the bytecode of the game's own zombie.LootRespawn

The world-call allow list (what Map may do that changes the world, and which names it may not read) is tools/worldcalls.py;
the checks of the whole mod (syntax, globals, requires, text) are tools/source_checks.py.
"""
from pathlib import Path
import re
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import lua_source as src
import source_checks as general
from lua_source import ROOT

PREFIX = "SecondNature/Map/"

# Module boundaries. Map's files are one of
#   ui       everything under Map/UI/: what is drawn (the core's Kit, Theme and Menu do the drawing; these are Map's windows)
#   adapter  Game and Game/*, Watch, Vehicles, Install, Feature, Options, Files: the only code that touches live objects, files,
#            events and the native screens; Feature and Install are the module's entry (Feature.install wires the rest)
#   pure     every other file: plain Lua, tested outside the game. A new file is pure until this table says otherwise.
# What may require what, by any `require`, at load time or later:
#   - a pure file requires no ui and no adapter, but the edges in PURE_MAY_REQUIRE;
#   - an adapter other than Install and Feature requires no ui, but the edges in ADAPTER_MAY_REQUIRE;
#   - the requires made when a file loads (a require at the start of a line) have no cycle at all;
#   - the requires made later (inside a function) may close a cycle only where RUNTIME_CYCLES lists it.
ADAPTERS = {"Game", "Watch", "Vehicles", "Install", "Feature", "Options", "Files"}
ENTRY = {"Install", "Feature"}
PURE_MAY_REQUIRE = {
    (name, "Files"): name + " saves and loads its own rows through Files, which only calls the core Store the tests stand in for"
    for name in ("Access", "Memory", "Places", "Sightings", "Travel")
}
ADAPTER_MAY_REQUIRE = {}
RUNTIME_CYCLES = {
    frozenset({"Game", "Game/Exchange", "Game/Load", "Game/Save", "Options", "Watch"}):
        "Game, its parts and Watch require Options when they load; Options requires Game inside the functions its buttons run, so none is needed before the others load",
    frozenset({"UI/Select", "UI/Actions"}):
        "UI/Actions requires UI/Select when it loads; UI/Select requires UI/Actions inside the function that opens a row's menu",
}


def module_kind(name):
    if name.startswith("UI/"):
        return "ui"
    return "adapter" if name.split("/")[0] in ADAPTERS else "pure"


def module_graph(base):
    """{module: {required module: True when required as the file loads}} for every Lua file under base (the Map folder), a
    require at the start of a line being made as the file loads and one inside a function (indented) later."""
    graph = {}
    for path in sorted(base.rglob("*.lua")):
        name = path.relative_to(base).with_suffix("").as_posix()
        edges = graph.setdefault(name, {})
        lines = path.read_text(encoding="utf-8").splitlines()
        stripped = src.strip("\n".join(lines)).splitlines()
        for number, target in general.requires("\n".join(lines)):
            if not target.startswith(PREFIX):
                continue
            code = stripped[number - 1] if number - 1 < len(stripped) else ""
            eager = bool(re.match(r"(local\s+\w+\s*=\s*)?require", code))
            edges[target[len(PREFIX):]] = edges.get(target[len(PREFIX):], False) or eager
    return graph


def strong_components(graph):
    """The groups of modules that each reach the others (more than one member), by Tarjan's walk."""
    index, low, stack, on, found, counter = {}, {}, [], set(), [], [0]

    def visit(v):
        index[v] = low[v] = counter[0]
        counter[0] += 1
        stack.append(v)
        on.add(v)
        for w in graph.get(v, {}):
            if w not in graph:
                continue
            if w not in index:
                visit(w)
                low[v] = min(low[v], low[w])
            elif w in on:
                low[v] = min(low[v], index[w])
        if low[v] == index[v]:
            group = []
            while True:
                w = stack.pop()
                on.discard(w)
                group.append(w)
                if w == v:
                    break
            if len(group) > 1:
                found.append(frozenset(group))

    sys.setrecursionlimit(10000)
    for v in graph:
        if v not in index:
            visit(v)
    return found


def boundary_problems(base=src.MAP_DIR, cycles=None, pure_edges=None, adapter_edges=None, real=False):
    """What breaks the boundaries above, as sentences. `cycles` is the run-time cycles allowed (default RUNTIME_CYCLES); with
    `real` the lists of exceptions are also checked for ones that no longer apply."""
    cycles = RUNTIME_CYCLES if cycles is None else cycles
    pure_edges = PURE_MAY_REQUIRE if pure_edges is None else pure_edges
    adapter_edges = ADAPTER_MAY_REQUIRE if adapter_edges is None else adapter_edges
    graph = module_graph(base)
    out = []
    for name, edges in sorted(graph.items()):
        kind = module_kind(name)
        for target in sorted(edges):
            there = module_kind(target)
            if kind == "pure" and there in ("ui", "adapter") and (name, target) not in pure_edges:
                out.append(f"{name} is plain Lua tested outside the game but requires {target}, which is {'drawn' if there == 'ui' else 'an adapter of the game'}")
            elif kind == "adapter" and name.split("/")[0] not in ENTRY and there == "ui" and (name, target) not in adapter_edges:
                out.append(f"{name} touches the game's objects, files or events and must not require {target}, which is drawn")
    loading = {name: {t: True for t, eager in edges.items() if eager} for name, edges in graph.items()}
    loops = set(strong_components(loading))
    for group in sorted(loops, key=sorted):
        out.append("these modules require each other as they load, so none can load first: " + ", ".join(sorted(group)))
    later = set(strong_components(graph)) - loops
    for group in sorted(later, key=sorted):
        if group not in cycles:
            out.append("these modules require each other, and the cycle is not listed in RUNTIME_CYCLES (tools/map_checks.py) with its reason: " + ", ".join(sorted(group)))
    for name, edges in sorted(graph.items()):
        for target in sorted(edges):
            if target not in graph:
                out.append(f"{name} requires {PREFIX}{target}, which is no file")
    if real:
        # A listed exception that no longer applies is removed, so the lists stay the whole truth.
        for (a, b) in {**pure_edges, **adapter_edges}:
            if b not in graph.get(a, {}):
                out.append(f"{a} no longer requires {b}: remove that exception from tools/map_checks.py")
        for group in cycles:
            if group not in later:
                out.append("RUNTIME_CYCLES lists a cycle that is gone, remove it: " + ", ".join(sorted(group)))
    return out


# Live objects: only adapters touch them. The rule has two halves, both read from the compiled Lua (luac5.1 -l), so a comment
# or a string never counts.
#
#   Globals. Every game global a file reads is one of three kinds:
#     SERVICES  the clock, the translation and the run mode: any file may read them, and none hands out an object it would keep;
#     TOOLKIT   what is drawn or typed on (ISPanel, getTexture, Keyboard, ...): files under UI/ only;
#     live      every other game global (getWorld, getPlayer, getSandboxOptions, SafeHouse, ModData, ...): an adapter only. A
#               global not listed here is live until a person says otherwise.
#     What is outside the rule is on LIVE_ALLOWED, each with its reason.
#   Methods. A method called on an object the file was handed (item:getName(), square:getX()) is a call into the engine when the
#     module defines no method of that name; the bytecode does not say what the receiver is, so it is judged by name against
#     the names the module's Lua defines and the string library's. Only an adapter, a ui file (drawing calls and the game's
#     own widgets are all methods), or a file on READERS may make such a call: a READER turns an object an adapter hands over
#     into plain data, and gets it as a parameter, never from a global. Anything else is on METHOD_ALLOWED.
#   Not checked: which object a method is called on (a method on a table of the module's own that shares a name with an engine
#     method is not told apart), and the engine calls a ui file makes.
SERVICES = {"getTimestampMs", "getTimestamp", "getText", "getTextOrNull", "getGameTime", "isClient", "isServer", "instanceof"}
TOOLKIT = {"ISWorldMap", "ISWorldMap_instance", "ISPanel", "ISPanelJoypad", "ISButton", "ISModalDialog", "ISTextBox",
           "ISTextEntryBox", "ISToolTip", "ISContextMenu", "ISMiniMapInner", "UIFont", "getTexture", "getTextManager",
           "Keyboard", "GameKeyboard", "Joypad", "JoypadState", "setJoypadFocus", "getMouseX", "getMouseY", "getMouseXScaled",
           "getMouseYScaled", "isCtrlKeyDown", "isShiftKeyDown", "isMouseButtonDown", "getSoundManager", "getPlayerHotbar",
           "getPlayerVehicleDashboard", "getPlayerContextMenu", "getPlayerLoot", "wasMouseActiveMoreRecentlyThanJoypad",
           "getCore", "Translator", "OnScreenKeyboard", "getPlayerMiniMap", "HaloTextHelper", "getAverageFPS"}
LIVE_ALLOWED = {}
READERS = {
    "Items": "turns the game's item scripts, which Game hands over, into the index's rows",
    "Recipes": "turns the game's recipe scripts into rows",
    "Models": "turns the game's vehicle scripts into rows",
    "Defs": "turns the game's fluid and other definition objects into rows",
    "World": "turns the game's building and room definitions, handed over by Game, into rows",
    "Gas": "reads the squares and objects of a station through Gas.env, which Game sets",
}
METHOD_ALLOWED = {}
STRING_METHODS = {"find", "sub", "gsub", "gmatch", "match", "lower", "upper", "format", "rep", "len", "byte", "char", "reverse"}
DEFINED = [r"function\s+[\w.:]*?(\w+)\s*\(", r"(\w+)\s*=\s*function\b", r"\.(\w+)\s*=[^=]", r"[{,]\s*(\w+)\s*=[^=]", r"local\s+(\w+)\s*="]


def core_methods(core=src.MOD_DIR / "Core"):
    """The names the core's Lua defines as functions (log:event, trace:step, timer:due ...): a call of one of them on a table
    the core handed over is not a call into the engine."""
    names = set()
    for path in sorted(core.rglob("*.lua")):
        text = src.strip(path.read_text(encoding="utf-8"))
        for pattern in DEFINED[:2]:
            names |= set(re.findall(pattern, text))
    return names


def live_problems(base=src.MAP_DIR, real=False, live_allowed=None, readers=None, method_allowed=None, core=src.MOD_DIR / "Core"):
    """What breaks the live-object rule above, as sentences, for every Lua file under base (the Map folder)."""
    live_allowed = LIVE_ALLOWED if live_allowed is None else live_allowed
    readers = READERS if readers is None else readers
    method_allowed = METHOD_ALLOWED if method_allowed is None else method_allowed
    files = {path.relative_to(base).with_suffix("").as_posix(): path for path in sorted(base.rglob("*.lua"))}
    defined = core_methods(core) if core.is_dir() else set()
    for path in files.values():
        text = src.strip(path.read_text(encoding="utf-8"))
        for pattern in DEFINED:
            defined |= set(re.findall(pattern, text))
    out, used_allowed, used_readers, used_methods = [], set(), set(), set()
    for name, path in files.items():
        kind = module_kind(name)
        for line, use, what in src.uses(path):
            if use == "global" and "." not in what:
                if what in SERVICES or (what in TOOLKIT and kind == "ui") or kind == "adapter":
                    continue
                if (name, what) in live_allowed:
                    used_allowed.add((name, what))
                elif what in TOOLKIT:
                    out.append(f"{name}:{line}: reads {what}, a toolkit global, outside UI/ and the adapters")
                else:
                    out.append(f"{name}:{line}: reads {what}, a live object of the game, but {name} is not an adapter: read it in an adapter and hand the data over, or list it in LIVE_ALLOWED (tools/map_checks.py) with the reason")
            elif use == "method" and what not in defined and what not in STRING_METHODS and kind not in ("adapter", "ui"):
                if name in readers:
                    used_readers.add(name)
                elif (name, what) in method_allowed:
                    used_methods.add((name, what))
                else:
                    out.append(f"{name}:{line}: calls :{what}(), a method the module does not define, so on an object of the game; {name} is not an adapter or a reader: have an adapter hand over the data, or list it in METHOD_ALLOWED (tools/map_checks.py) with the reason")
    if real:
        for key in sorted(set(live_allowed) - used_allowed):
            out.append(f"LIVE_ALLOWED has {key}, which the Map Lua no longer reads: remove it from tools/map_checks.py")
        for key in sorted(set(readers) - used_readers):
            out.append(f"READERS has {key}, which makes no call into the engine any more: remove it from tools/map_checks.py")
        for key in sorted(set(method_allowed) - used_methods):
            out.append(f"METHOD_ALLOWED has {key}, which the Map Lua no longer calls: remove it from tools/map_checks.py")
    return sorted(set(out), key=out.index)


# The game's own console and files. Map logs through the core (Core/Runtime/Log redacts, rotates and flushes), keeps its data
# through Files (the core Store), and so reads no print, writeLog, DebugLog or io, and no file writer of its own. A key of the
# core made from a character's name (Owner.player, Owner.character, the per-character State) is never Map's: its data is the
# world's. Identity getters (names, Steam ids, the server's address, chat) are refused by tools/worldcalls.py.
CONSOLE = {"print", "writeLog", "DebugLog", "DebugLogStream", "io", "getFileWriter", "getFileOutput"}
CONSOLE_ALLOWED = {
    ("Files", "getFileWriter"): "the one place Map writes a file the core Store does not own: the player's own export (Files.writeFile)",
}


def console_problems(files, root=ROOT, allowed=None, base=src.MAP_DIR, real=False):
    allowed = CONSOLE_ALLOWED if allowed is None else allowed
    out, used = [], set()
    for path in files:
        module = path.relative_to(base).with_suffix("").as_posix() if base in path.parents else path.stem
        for line, name in src.global_lines(path, "GETGLOBAL"):
            if name in CONSOLE and (module, name) in allowed:
                used.add((module, name))
            elif name in CONSOLE:
                out.append(f"{src.rel(path, root)}:{line}: reads {name}, which writes to the game's console, log or a file outside the core: log with Log.module(\"map\"), save through Files")
        text = path.read_text(encoding="utf-8")
        for number, line in enumerate(src.strip(text).splitlines(), 1):
            if re.search(r"\bOwner\.(player|character)\b", line):
                out.append(f"{src.rel(path, root)}:{number}: uses a key made from a character's name; Map's data is the world's, never a character's")
        for number, name in general.requires(text):
            if name == "SecondNature/Core/Data/State":
                out.append(f"{src.rel(path, root)}:{number}: requires the per-character State; Map's data is the world's, never a character's")
    if real:
        out += [f"CONSOLE_ALLOWED has {key}, which the Map Lua no longer reads: remove it from tools/map_checks.py" for key in sorted(set(allowed) - used)]
    return out


# What a shipped file must not name: the test harness and the lab (what they know must not reach what the module observes).
TEST_MARKERS = re.compile(r"\boracle\b|\bORACLE_|\bstagehand\b|tests/map|\blab/|\bEXPLORE_SEED\b", re.I)


def marker_problems(files, root=ROOT):
    out = []
    for path in files:
        for number, line in enumerate(src.strip(path.read_text(encoding="utf-8")).splitlines(), 1):
            if TEST_MARKERS.search(line):
                out.append(f"{src.rel(path, root)}:{number}: names the test harness or the lab, which no shipped file may")
        for number, value in src.strings(path.read_text(encoding="utf-8")):
            if TEST_MARKERS.search(value):
                out.append(f"{src.rel(path, root)}:{number}: a string names the test harness or the lab, which no shipped file may")
    return out


def game_problems(game, files=None, mod_media=src.LUA.parent):
    """Every map symbol and texture Map names must be in the game (or the mod's own media)."""
    files = files if files is not None else sorted(src.MAP_DIR.rglob("*.lua"))
    media = game / "media"
    art = {p.stem for p in (media / "ui/LootableMaps").glob("map_*.png")}
    text = "\n".join(p.read_text(encoding="utf-8") for p in files)
    # A module's own accent colours are named like its symbols (Theme.setAccent("map_pin", ...)) but are not art.
    symbols = re.sub(r'\w*[aA]ccent\(\s*"[^"]*"', "", text)
    out = []
    for name in sorted(set(re.findall(r'"(map_\w+)"', symbols))):
        if name not in art:
            out.append(f"the game has no map symbol {name}")
    vanilla = "\n".join(p.read_text(errors="replace") for p in (media / "lua/client").rglob("*.lua"))
    for name in sorted(set(re.findall(r'"(media/ui/[^"]+\.png)"', text))):
        # Some textures live in packs; the game's own Lua naming one is proof enough.
        if not (game / name).is_file() and not (mod_media.parent / name).is_file() and name not in vanilla:
            out.append(f"the game has no texture {name}")
    return out


def method_body(listing, name):
    """The disassembly of one method of a javap -c listing."""
    match = re.search(r"\n  [^\n]*\b" + re.escape(name) + r"\([^\n]*\n    Code:\n(.*?)(?=\n\n|\Z)", listing, re.S)
    return match.group(1) if match else ""


def forecast_problems(restock, strictly_fewer: bool, lua="lua5.1"):
    """Restock.status at one below, at and one above the limit, with what the game's comparison says: a container is refilled only
    when it holds strictly fewer items than the limit (respawnInContainer: `if_icmplt`, read above), so below the limit the forecast
    is open, and at and above it is blocked. A forecast that disagrees would otherwise pass the check of the jar alone."""
    if not strictly_fewer:
        return ["the game's limit comparison is no longer 'strictly fewer', so the forecast has nothing to be compared with"]
    code = (
        'package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path\n'
        'local R = require "SecondNature/Map/Restock"\n'
        'local rules = { interval = 24, maxItems = 5, seenHours = 0, construction = false, safehouse = false }\n'
        'local town = { zone = "TownZone" }\n'
        'for _, items in ipairs({ 4, 5, 6 }) do\n'
        '  io.write(items, " ", R.status(rules, { at = 0, items = items, looted = true }, town, 100).state, "\\n")\n'
        'end\n')
    run = subprocess.run([lua, "-e", code], capture_output=True, text=True, cwd=src.ROOT)
    got = dict(line.split() for line in run.stdout.split("\n") if line.strip())
    want = {"4": "possible", "5": "blocked", "6": "blocked"}
    return [f"Restock.status with {n} items and a limit of 5 says {got.get(n)}, the game's comparison (strictly fewer) says {w}"
            for n, w in want.items() if got.get(n) != w]


def mechanics_problems(game, restock=src.MAP_DIR / "Restock.lua"):
    """Restock.MECHANICS against the game's own zombie.LootRespawn: what can be seen in its bytecode must agree with the table,
    so a game update that changes the class is noticed when the jar is checked, not when a player is told the wrong thing."""
    jar = game / "projectzomboid.jar"
    if not jar.is_file():
        return [f"no {jar} to check the restock mechanics against"]
    listing = subprocess.run(["javap", "-p", "-c", "-cp", str(jar), "zombie.LootRespawn"], capture_output=True, text=True).stdout
    if not listing:
        return ["javap could not read zombie.LootRespawn"]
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
    out = [f"Restock.MECHANICS says this, the game's LootRespawn no longer shows it: {what}" for what, ok in facts if not ok]
    out += forecast_problems(restock, facts[9][1])
    # The table lists each fact once, in this order.
    ids = re.findall(r'\{ id = "(\w+)", rule = ', restock.read_text(encoding="utf-8"))
    if len(ids) != len(facts):
        out.append(f"Restock.MECHANICS has {len(ids)} facts and this check looks at {len(facts)} places")
    return out


def map_files():
    return sorted(src.MAP_DIR.rglob("*.lua"))


def main(argv):
    game = Path(argv[argv.index("--game") + 1]).expanduser() if "--game" in argv else None
    names = [a for a in argv if a in ("boundaries", "live", "console", "test-markers", "game", "mechanics")] or [
        "boundaries", "live", "console", "test-markers"] + (["game", "mechanics"] if game else [])
    table = {"boundaries": lambda: boundary_problems(real=True), "live": lambda: live_problems(real=True),
             "console": lambda: console_problems(map_files(), real=True), "test-markers": lambda: marker_problems(map_files()),
             "game": lambda: game_problems(game), "mechanics": lambda: mechanics_problems(game)}
    found = 0
    for name in names:
        problems = table[name]()
        found += len(problems)
        print(f"{name}: {len(problems)} problem(s)")
        for problem in problems:
            print("  " + problem)
    return 1 if found else 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
