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
    "Keyboard", "GameKeyboard", "ISTimedActionQueue", "ISPanel", "isGamePaused", "getPlayerMiniMap", "getPlayer", "PZAPI", "Joypad",
    "ISMiniMapInner", "ISInventoryTransferAction", "ISBaseTimedAction", "getTimestamp", "getSandboxOptions",
    "getPlayerContextMenu", "UIFont", "ISContextMenu", "getTexture", "getTextManager", "getMouseY", "getMouseX", "getDebug",
    "wasMouseActiveMoreRecentlyThanJoypad", "ISButton", "HaloTextHelper", "getServerOptions", "getScriptManager",
    "getGameSpeed", "writeLog", "WorldMapVisited", "WorldGenParams", "ResourceType", "ProceduralDistributions", "MainScreen",
    "ISModalDialog", "getSpecificPlayer", "getModInfoByID", "getAccessLevel", "VehicleDistributions", "UIWorldMap",
    "Translator", "SuburbsDistributions", "SafeHouse", "OnScreenKeyboard", "ModData", "ItemPickerJava",
    "ISWorldObjectContextMenu", "ISToolTip", "ISTextEntryBox", "ISTextBox", "isServer", "IsoObjectPicker",
    "isMouseButtonDown", "isCtrlKeyDown", "isShiftKeyDown", "getNumActivePlayers", "getSoundManager", "getPlayerVehicleDashboard", "getPlayerLoot",
    "getPlayerHotbar", "getMouseYScaled", "getMouseXScaled", "getModFileReader", "getLotDirectories", "getFileWriter",
    "getFileReader", "getGameFilesInput", "getAverageFPS", "getActivatedMods", "fileExists", "ISMoveableSpriteProps", "ISInventoryPane", "getCell", "ItemContainer", "__classmetatables",
    "getOnlinePlayers", "IsoDoor", "getClimateManager", "SandboxVars", "Fluid", "CharacterTraitDefinition",
    "CharacterProfessionDefinition", "PerkFactory"}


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


# Module boundaries (SYS-01), from the table at the top of docs/developing.md. A module is one of
#   ui       everything under ui/: what is drawn
#   adapter  Watch, Vehicles, Game, Store, Options, Install: the only code that touches live objects,
#            files, events and native screens
#   log      Log, Snap, ActionLog
#   pure     every other module (the data modules, Index and Work, Search, Route, Trip, Memory, Places,
#            Restock, Sightings, Access, Others, and what they use): plain Lua, tested outside the game.
#            A new module is pure until this table says otherwise.
# What may require what, by any `require`, at load time or later:
#   - a pure module requires no ui and no adapter, but the edges in PURE_MAY_REQUIRE;
#   - a log module requires only log modules, Json and Util;
#   - an adapter other than Install requires no ui, but the edges in ADAPTER_MAY_REQUIRE;
#   - the requires made when a file loads (the lines at the start of a line) have no cycle at all;
#   - the requires made later (inside a function) may close a cycle only where RUNTIME_CYCLES lists it.
ADAPTERS = {"Watch", "Vehicles", "Game", "Store", "Options", "Install"}
LOG_MODULES = {"Log", "Snap", "ActionLog"}
LOG_MAY_REQUIRE = LOG_MODULES | {"Json", "Util"}
PURE_MAY_REQUIRE = {
    ("Memory", "Store"): "Memory saves and loads its own rows through Store, which only calls the file functions the tests stand in for",
    ("Places", "Store"): "Places saves and loads its own rows through Store, which only calls the file functions the tests stand in for",
}
ADAPTER_MAY_REQUIRE = {
    ("Game", "ui/Ask"): "Game asks the player a question in the game's own dialog, when a menu action needs the answer (required inside the function)",
    ("Options", "ui/Ask"): "Options asks the player to confirm starting over or resetting, when the button is pressed (required inside the function)",
}
RUNTIME_CYCLES = {
    frozenset({"Game", "Options", "Watch"}): "Game and Watch require Options when they load; Options requires Game inside the functions its buttons run, so none is needed before the others load",
    frozenset({"ui/Select", "ui/Actions"}): "ui/Actions requires ui/Select when it loads; ui/Select requires ui/Actions inside the function that opens a row's menu",
}


def module_kind(name):
    if name.startswith("ui/"):
        return "ui"
    if name in ADAPTERS:
        return "adapter"
    if name in LOG_MODULES:
        return "log"
    return "pure"


def module_graph(root):
    """{module: {required module: True when required as the file loads}} for every Lua file under
    root/client, where a require at the start of a line is made as the file loads and one inside a
    function (indented) later."""
    graph = {}
    for path in sorted((root / "client").rglob("*.lua")):
        name = str(path.relative_to(root / "client").with_suffix(""))
        if name == "KnoxAtlas":
            continue  # the entry point, which wires everything
        name = name.removeprefix("KnoxAtlas/")
        edges = graph.setdefault(name, {})
        for line in path.read_text(encoding="utf-8").splitlines():
            code = line.split("--")[0]
            for target in re.findall(r'require\(?\s*"KnoxAtlas/([^"]+)"', code):
                edges[target] = edges.get(target, False) or bool(re.match(r"(local\s+\w+\s*=\s*)?require", code))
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


def module_problems(root, cycles=None, real=False):
    """What breaks the boundaries above, as sentences. `cycles` is the run-time cycles allowed (by
    default RUNTIME_CYCLES); with `real` the lists of exceptions are also checked for ones that no
    longer apply."""
    cycles = RUNTIME_CYCLES if cycles is None else cycles
    graph = module_graph(root)
    out = []
    for name, edges in sorted(graph.items()):
        kind = module_kind(name)
        for target in sorted(edges):
            there = module_kind(target)
            if kind == "pure" and there in ("ui", "adapter") and (name, target) not in PURE_MAY_REQUIRE:
                out.append(f"{name} is plain Lua tested outside the game but requires {target}, which is {'drawn' if there == 'ui' else 'an adapter of the game'} (docs/developing.md)")
            elif kind == "log" and target not in LOG_MAY_REQUIRE:
                out.append(f"{name} is part of the log but requires {target}; the log requires only {', '.join(sorted(LOG_MAY_REQUIRE))}")
            elif kind == "adapter" and name != "Install" and there == "ui" and (name, target) not in ADAPTER_MAY_REQUIRE:
                out.append(f"{name} touches the game's objects, files or events and must not require {target}, which is drawn")
    loading = {name: {t: True for t, eager in edges.items() if eager} for name, edges in graph.items()}
    loops = set(strong_components(loading))
    for group in sorted(loops, key=sorted):
        out.append("these modules require each other as they load, so none can load first: " + ", ".join(sorted(group)))
    later = set(strong_components(graph)) - loops
    for group in sorted(later, key=sorted):
        if group not in cycles:
            out.append("these modules require each other, and the cycle is not listed in RUNTIME_CYCLES with its reason: " + ", ".join(sorted(group)))
    if real:
        # A listed exception that no longer applies is removed, so the lists stay the whole truth.
        for (a, b) in {**PURE_MAY_REQUIRE, **ADAPTER_MAY_REQUIRE}:
            if b not in graph.get(a, {}):
                out.append(f"{a} no longer requires {b}: remove that exception from tools/check.py")
        for group in cycles:
            if group not in later:
                out.append("RUNTIME_CYCLES lists a cycle that is gone, remove it: " + ", ".join(sorted(group)))
    return out


def check_modules():
    for text in module_problems(LUA, real=True):
        problem("module boundary: " + text)
    # The check itself must refuse each boundary broken in a scratch tree, and pass one that keeps them.
    import tempfile

    def tree(scratch, files):
        base = pathlib.Path(scratch) / "client/KnoxAtlas"
        for name, body in files.items():
            path = base / (name + ".lua")
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(body)
        return pathlib.Path(scratch)

    clean = {
        "Util": "return {}",
        "Log": 'local Util = require "KnoxAtlas/Util"\nreturn {}',
        "Search": 'local Util = require "KnoxAtlas/Util"\nlocal Log = require "KnoxAtlas/Log"\nreturn {}',
        "Memory": 'local Store = require "KnoxAtlas/Store"\nreturn {}',
        "Store": 'local Log = require "KnoxAtlas/Log"\nreturn {}',
        "Game": 'local Search = require "KnoxAtlas/Search"\nlocal Options = require "KnoxAtlas/Options"\nfunction f()\n    local Ask = require "KnoxAtlas/ui/Ask"\nend\nreturn {}',
        "Options": 'function f()\n    local Game = require "KnoxAtlas/Game"\nend\nreturn {}',
        "ui/Ask": "return {}",
        "ui/Rows": 'local Search = require "KnoxAtlas/Search"\nlocal Game = require "KnoxAtlas/Game"\nreturn {}',
    }
    breaks = {
        "a pure module requiring a ui module": {"Search": 'local Rows = require "KnoxAtlas/ui/Rows"\nreturn {}'},
        "a pure module requiring a ui module inside a function": {"Search": 'function f()\n    local Rows = require "KnoxAtlas/ui/Rows"\nend\nreturn {}'},
        "a pure module requiring an adapter": {"Search": 'local Game = require "KnoxAtlas/Game"\nreturn {}'},
        "the log requiring a module that is not the log's": {"Log": 'local Search = require "KnoxAtlas/Search"\nreturn {}'},
        "an adapter requiring a ui module it has no exception for": {"Store": 'local Rows = require "KnoxAtlas/ui/Rows"\nreturn {}'},
        "two modules requiring each other as they load": {"Search": 'local Memory = require "KnoxAtlas/Memory"\nreturn {}', "Memory": 'local Search = require "KnoxAtlas/Search"\nreturn {}'},
        "two modules requiring each other, one of them later, with no reason listed": {"Search": 'local Memory = require "KnoxAtlas/Memory"\nreturn {}', "Memory": 'function f()\n    local Search = require "KnoxAtlas/Search"\nend\nreturn {}'},
    }
    with tempfile.TemporaryDirectory() as scratch:
        base = pathlib.Path(scratch)
        listed = {frozenset({"Game", "Options"}): "its buttons call Game when pressed"}
        refused = module_problems(tree(base / "clean", clean), listed)
        if refused:
            problem("the module check refuses a tree that keeps the boundaries: " + "; ".join(refused))
        for what, change in breaks.items():
            if not module_problems(tree(base / what.replace(" ", "_"), {**clean, **change}), listed):
                problem("the module check misses a planted violation: " + what)
    print(f"module boundaries: {len(module_graph(LUA))} modules, {len(RUNTIME_CYCLES)} run-time cycles listed with a reason; {len(breaks)} planted violations refused")


# Live objects (SYS-01): only adapters touch them. The rule has two halves, both read from the compiled
# Lua with tools/worldcalls.py's reader (luac5.1 -l), so a comment or a string never counts.
#
#   Globals. Every game global a module reads is one of three kinds:
#     SERVICES  the clock, the translation and the run mode: any module may read them, and none hands out
#               an object the module would keep;
#     TOOLKIT   what is drawn or typed on (ISPanel, getTexture, Keyboard, ...): modules under ui/ only;
#     live      every other game global (getWorld, getPlayer, getSandboxOptions, SafeHouse, ModData, ...):
#               an adapter only. A global not listed here is live until a person says otherwise.
#     What is outside the rule is on LIVE_ALLOWED, each with its reason.
#   Methods. A method called on an object the module was handed (item:getName(), square:getX()) is a call
#     into the engine when the mod defines no method of that name; the bytecode does not say what the
#     receiver is, so it is judged by name against the names the Lua of the mod defines and the string
#     library's. Only an adapter, a ui module (drawing calls and the game's own widgets are all methods),
#     or a module on READERS may make such a call: a READER turns an object an adapter hands over into
#     plain data, and gets it as a parameter, never from a global. Anything else is on METHOD_ALLOWED.
#   Not checked: which object a method is called on (a method on a table of the mod's own that shares a
#     name with an engine method is not told apart), and the engine calls a ui module makes.
SERVICES = {"getTimestampMs", "getTimestamp", "getText", "getTextOrNull", "getGameTime", "isClient", "isServer",
            "instanceof", "KnoxAtlas"}
TOOLKIT = {"ISWorldMap", "ISWorldMap_instance", "ISPanel", "ISPanelJoypad", "ISButton", "ISModalDialog", "ISTextBox",
           "ISTextEntryBox", "ISToolTip", "ISContextMenu", "ISMiniMapInner", "UIFont", "getTexture", "getTextManager",
           "Keyboard", "GameKeyboard", "Joypad", "JoypadState", "setJoypadFocus", "getMouseX", "getMouseY", "getMouseXScaled",
           "getMouseYScaled", "isCtrlKeyDown", "isShiftKeyDown", "isMouseButtonDown", "getSoundManager", "getPlayerHotbar",
           "getPlayerVehicleDashboard", "getPlayerContextMenu", "getPlayerLoot", "wasMouseActiveMoreRecentlyThanJoypad",
           "getCore", "Translator", "OnScreenKeyboard", "getPlayerMiniMap", "HaloTextHelper", "getAverageFPS"}
LIVE_ALLOWED = {
    ("Log", "getPlayer"): "the log's header says whether a player exists; the object is read for that and dropped",
    ("Log", "writeLog"): "the one place the mod writes to the game's own log file; every line goes through Log.redact first",
    ("Snap", "getPlayer"): "the log's snapshot of the player's state, read when a log line is written and not kept",
    ("Snap", "isGamePaused"): "a flag in the log line",
    ("Snap", "ISTimedActionQueue"): "the log's snapshot of the player's queued actions: reads the queue, never adds to it",
    ("Snap", "ISWorldMap_instance"): "the log's snapshot of whether the map is open and where; reads it, never changes it",
    ("ActionLog", "ISBaseTimedAction"): "the log wraps the game's timed-action methods to record them (tools/worldcalls.py HOOKS); each wrapper calls the original",
    ("ActionLog", "ISTimedActionQueue"): "the log wraps the queue's add and reset to record them (tools/worldcalls.py HOOKS); each wrapper calls the original",
    ("Restock", "SafeHouse"): "Restock.place asks whether a square is in a safehouse, as the restock rule asks; read only; moving these reads to Game is the follow-up that would end this entry",
    ("Restock", "getSandboxOptions"): "the restock rule's sandbox options, read when the rules are asked for; read only",
    ("Restock", "getServerOptions"): "the restock rule's server options on a client; read only",
    ("Restock", "getWorld"): "Restock.place reads the zone a square is in from the meta grid; read only",
    ("Restock", "getCore"): "the game's version, for the table check at start-up",
    ("World", "getWorld"): "World.at asks the meta grid for the building at a point; read only (the rest of World reads the definitions Game hands over)",
    ("Recipes", "ResourceType"): "the game's enum, compared with a recipe input's type; no object is kept",
    ("KnoxAtlas", "getActivatedMods"): "the entry point reads the list of active mods once to log it",
}
READERS = {
    "Items": "turns the game's item scripts, which Game hands over, into the index's rows",
    "Recipes": "turns the game's recipe scripts into rows",
    "Models": "turns the game's vehicle scripts into rows",
    "Defs": "turns the game's fluid and other definition objects into rows",
    "World": "turns the game's building and room definitions into rows, and reads the meta grid for a point",
    "Gas": "reads the squares and objects of a station through Gas.env, which Game sets",
    "Restock": "reads the sandbox and server options and the zone of a square (see LIVE_ALLOWED)",
    "Snap": "describes a live object in a log line and keeps nothing of it",
    "ActionLog": "describes the objects of a timed action in a log line and keeps nothing of them",
    "Log": "reads the fields of the game's clock for a line's stamp",
}
METHOD_ALLOWED = {
    ("Search", "getActualWeight"): "the weight of an item the index holds, asked of its script only when a query filters or sorts by weight (inside a pcall; the index keeps the script, not the weight, to spare the memory)",
}
STRING_METHODS = {"find", "sub", "gsub", "gmatch", "match", "lower", "upper", "format", "rep", "len", "byte", "char", "reverse"}
DEFINED = [r"function\s+[\w.:]*?(\w+)\s*\(", r"(\w+)\s*=\s*function\b", r"\.(\w+)\s*=[^=]", r"[{,]\s*(\w+)\s*=[^=]", r"local\s+(\w+)\s*="]


def live_problems(root, real=False):
    """What breaks the live-object rule above, as sentences, for every Lua file under root/client."""
    import worldcalls
    files = {}
    for path in sorted((root / "client").rglob("*.lua")):
        name = str(path.relative_to(root / "client").with_suffix("")).removeprefix("KnoxAtlas/")
        files[name] = path
    defined = set()
    for path in files.values():
        text = re.sub(r"--[^\n]*", "", path.read_text(encoding="utf-8"))
        for pattern in DEFINED:
            defined |= set(re.findall(pattern, text))
    out, used_allowed, used_readers, used_methods = [], set(), set(), set()
    for name, path in files.items():
        kind = module_kind(name)
        for line, use, what in worldcalls.uses(path):
            if use == "global" and "." not in what:
                if what in LUA_GLOBALS or what in SERVICES or (what in TOOLKIT and kind == "ui") or kind == "adapter":
                    continue
                if (name, what) in LIVE_ALLOWED:
                    used_allowed.add((name, what))
                elif what in TOOLKIT:
                    out.append(f"{name}:{line}: reads {what}, a toolkit global, outside ui/ and the adapters")
                else:
                    out.append(f"{name}:{line}: reads {what}, a live object of the game, but {name} is not an adapter: read it in an adapter and hand the data over, or list it in LIVE_ALLOWED with the reason")
            elif use == "method" and what not in defined and what not in STRING_METHODS and kind not in ("adapter", "ui"):
                if name in READERS:
                    used_readers.add(name)
                elif (name, what) in METHOD_ALLOWED:
                    used_methods.add((name, what))
                else:
                    out.append(f"{name}:{line}: calls :{what}(), a method the mod does not define, so on an object of the game; {name} is not an adapter or a reader: have an adapter hand over the data, or list it in METHOD_ALLOWED with the reason")
    if real:
        for key in sorted(set(LIVE_ALLOWED) - used_allowed):
            out.append(f"LIVE_ALLOWED has {key}, which the shipped Lua no longer reads: remove it from tools/check.py")
        for key in sorted(set(READERS) - used_readers):
            out.append(f"READERS has {key}, which makes no call into the engine any more: remove it from tools/check.py")
        for key in sorted(set(METHOD_ALLOWED) - used_methods):
            out.append(f"METHOD_ALLOWED has {key}, which the shipped Lua no longer calls: remove it from tools/check.py")
    return out


def check_live():
    for text in live_problems(LUA, real=True):
        problem("live objects: " + text)
    # The check must refuse each use planted in a scratch tree, and pass a tree that keeps the rule.
    import tempfile

    def tree(scratch, files):
        base = pathlib.Path(scratch) / "client/KnoxAtlas"
        for name, body in files.items():
            path = base / (name + ".lua")
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(body)
        return pathlib.Path(scratch)

    clean = {
        "Util": "local M = {}\nfunction M.now() return getTimestampMs() end\nreturn M",
        "Search": 'local M = {}\nfunction M.step(s) return s:thing(), ("x"):find("x"), getText("a") end\nfunction M:thing() return 1 end\nreturn M',
        "Game": "local M = {}\nfunction M.at() return getWorld():getMetaGrid(), getPlayer():getX() end\nreturn M",
        "ui/Dock": "local M = {}\nfunction M.draw(p) return getTexture('x'), ISPanel, p:drawRect(1), getGameTime():getWorldAgeHours() end\nreturn M",
        "Items": "local M = {}\nfunction M.row(script) return script:getDisplayName() end\nreturn M",
    }
    breaks = {
        "a plain module reading getWorld": {"Search": "local M = {}\nfunction M.at() return getWorld() end\nreturn M"},
        "a plain module reading getPlayer inside a function": {"Search": "local M = {}\nfunction M.at()\n    local p = getPlayer()\n    return p end\nreturn M"},
        "a plain module reading the sandbox options": {"Search": "local M = {}\nlocal o = getSandboxOptions()\nreturn M"},
        "a plain module calling a method of a game object": {"Search": "local M = {}\nfunction M.w(item) return item:getWeight() end\nreturn M"},
        "a plain module reading a toolkit global": {"Search": "local M = {}\nfunction M.w() return getTexture('x') end\nreturn M"},
        "a plain module reading a global no list names": {"Search": "local M = {}\nfunction M.w() return SomethingNew.get() end\nreturn M"},
        "a log module reading the world": {"Log": "local M = {}\nfunction M.at() return getCell() end\nreturn M"},
        "a ui module reading the world": {"ui/Dock": "local M = {}\nfunction M.at() return getWorld() end\nreturn M"},
        "a ui module reading the player": {"ui/Dock": "local M = {}\nfunction M.at() return getSpecificPlayer(0) end\nreturn M"},
        "a reader reading a live global it has no entry for": {"Items": "local M = {}\nfunction M.at() return getPlayer() end\nreturn M"},
    }
    with tempfile.TemporaryDirectory() as scratch:
        base = pathlib.Path(scratch)
        refused = live_problems(tree(base / "clean", clean))
        if refused:
            problem("the live-object check refuses a tree that keeps the rule: " + "; ".join(refused))
        for what, change in breaks.items():
            if not live_problems(tree(base / what.replace(" ", "_"), {**clean, **change})):
                problem("the live-object check misses a planted violation: " + what)
    print(f"live objects: {len(LIVE_ALLOWED)} reads and {len(METHOD_ALLOWED)} calls outside the adapters listed with a reason, {len(READERS)} readers; {len(breaks)} planted violations refused")


# The game's own console (SYS-09): the mod cannot redact what the engine writes there, so what it can do is
# send nothing there that has not been through Log.redact. Only Log.lua reads print, writeLog or DebugLog
# (and it redacts the line first); no other module may name one, and no module may read the game's log
# streams or write to the standard streams.
CONSOLE = {"print", "writeLog", "DebugLog", "DebugLogStream", "io"}


def console_problems(files):
    out = []
    for path in files:
        if path.stem == "Log":
            continue
        listing = subprocess.run(["luac5.1", "-l", "-p", str(path)], capture_output=True, text=True).stdout
        for name in sorted(set(re.findall(r"GETGLOBAL\s+-?\d+\s+-?\d+\s*;\s*(\w+)", listing)) & CONSOLE):
            out.append(f"{path.name} reads {name}, which writes to the game's console or log outside Log.redact: write through Log")
    return out


def check_console():
    for text in console_problems(sources()):
        problem("console: " + text)
    import tempfile
    with tempfile.TemporaryDirectory() as scratch:
        base = pathlib.Path(scratch)
        clean = base / "Clean.lua"
        clean.write_text("local Log = require 'KnoxAtlas/Log'\nLog.warn('x', {})\nreturn {}\n")
        if console_problems([clean]):
            problem("the console check refuses a file that writes through Log")
        for what, code in {"print": "print('x')", "writeLog": "writeLog('KnoxAtlas', 'x')", "DebugLog": "DebugLog.log('x')",
                           "print in a function": "local function f(s) print(s) end"}.items():
            planted = base / "Planted.lua"
            planted.write_text(code + "\nreturn {}\n")
            if not console_problems([planted]):
                problem(f"the console check misses a planted {what}")
    print("console: only Log.lua writes to the game's console or log; 4 planted writes refused")


# Keys assembled at run time, as prefix -> the values that can follow it.
DYNAMIC = {
    "cat_": r'id = "(\w+)", icon = "map_\w+", rooms',
    "chance": None, "color_": None, "icon_": None, "kind_": None, "layer_": None, "obj_": None, "opt_": None,
    "progress_": None, "restock_never_": None, "restock_": None, "road_": None, "stop_": None, "turn_": None, "turnShort_": None, "why": None, "found_": None, "floor": None, "opt_group_": None, "settingNotHere_": None, "source_": None, "source_first_": None, "revisit_": None, "flt_allOfChip_": None, "flt_allOf_": None, "flt_known_": None, "flt_unknown_": None, "recipe_": None, "facet_": None, "facet_evidence_": None, "facet_detour_": None, "facet_access_": None, "way_": None, "facet_fresh_": None, "facet_state_": None, "ev_": None, "roadClass_": None,
    "profileApplied_": None, "profileApplyAsk_": None, "profileApply_": None, "profileFlag_": None, "profileRefused_": None, "profileUndoAsk_": None, "profileUndoFollows_": None,
}


def check_text():
    table = json.loads((LUA / "shared/Translate/EN/UI.json").read_text())
    text = "\n".join(p.read_text() for p in sources())
    used = {k for k in re.findall(r'(?<![\w.])t\("(\w+)"', text)} | {k for k in re.findall(r'Theme\.t\("(\w+)"', text)}
    # Keys a pure module passes to the `say` it is given, and the loot tags Why names one by one.
    used |= {k for k in re.findall(r'(?<![\w.])say\("(\w+)"\s*[,)]', text)} | {k for k in re.findall(r'"(lootTag_\w+)"', text)}
    used |= {k for k in re.findall(r'"UI_KnoxAtlas_(\w+)"', text)} | {k for k in re.findall(r'Game\.tel{1,2}d?\("(\w+)"', text)} | {k for k in re.findall(r'Game\.told\("(\w+)"', text)}
    # What is said of exactly one (key + "One", chosen where the count is known: `n == 1 and "xOne" or "x"`) is used with the text for any other number.
    for one, many in re.findall(r'== 1 and "(\w+)" or "(\w+)"', text):
        used |= {one, many}
    ones = {k for k in re.findall(r'"(\w+One)"', text) if "UI_KnoxAtlas_" + k in table}
    used |= ones | {k.removesuffix("One") for k in ones if "UI_KnoxAtlas_" + k.removesuffix("One") in table}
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


# The oracle of lab/oracle.lua reads the engine's truth and compares it with what the mod says (REL-03). It may use only
# the mod's public read-only surface, may write nothing, and no shipped Lua may name it, so what it knows cannot reach
# what the mod observes or keeps. (The run-time half, the mod's whole state the same before and after, is lab/oracle.lua.)
ORACLE_SURFACE = {"Memory": {"find", "holding", "cells", "total", "buildings", "itemsOf", "countOf"}, "World": {"at", "fromDef", "roomsOf", "roomCount", "roomTotal"}, "Restock": {"rules", "verdict"}}
ORACLE_BANNED = ("getFileWriter", "getFileOutput", "ModData.getOrCreate", "ModData.add", "ModData.create", "ModData.transmit", "ModData.remove",
                 "writeLog", "sendClientCommand", "sendServerCommand", "Events.", "rawset", "setmetatable", "loadstring", "debug.", "os.", "io.")


def oracle_problems(text):
    """What in the text of an oracle breaks the rules above."""
    found = []
    code = "\n".join(line.split("--")[0] for line in text.splitlines())
    aliases = {}
    for alias, module in re.findall(r'^local (\w+) = require "KnoxAtlas/(\w+)"', code, re.M):
        aliases[alias] = module
        if module not in ORACLE_SURFACE:
            found.append(f"requires KnoxAtlas/{module}, which is not in the read-only surface")
    for line in code.splitlines():
        if re.search(r"\brequire\b", line) and not re.match(r'local \w+ = require "KnoxAtlas/\w+"$', line.strip()) and "pcall(require, name)" not in line:
            found.append("a require that is not one of the listed modules: " + line.strip())
    for alias, module in aliases.items():
        for use in re.findall(r"\b%s\.(\w+)" % alias, code):
            if use not in ORACLE_SURFACE.get(module, set()):
                found.append(f"{alias}.{use} is not in the read-only surface of {module}")
        if re.search(r"\b%s\s*[:\[]" % alias, code):
            found.append(f"{alias} is indexed or called as a method")
        if re.search(r"\b%s\.[\w.\[\]\"']*\s*=[^=]" % alias, code):
            found.append(f"assigns to something of {module}")
        if re.search(r"table\.(insert|remove|sort)\(\s*%s\b" % alias, code):
            found.append(f"changes a table of {module}")
    for banned in ORACLE_BANNED:
        if banned in code:
            found.append("uses " + banned)
    return found


def check_oracle():
    path = ROOT / "lab/oracle.lua"
    for text in oracle_problems(path.read_text()):
        problem(f"lab/oracle.lua: {text}")
    # The rules catch what they are for.
    good = 'local Memory = require "KnoxAtlas/Memory"\nlocal r = Memory.find(k, 1, 2)\nlocal n = Memory.total\nif Memory.total == 3 then end\n'
    mem = 'local Memory = require "KnoxAtlas/Memory"\n'
    bad = {
        mem + "Memory.observe(a, b)\n": "a call outside the surface",
        mem + "Memory.total = 3\n": "an assignment",
        mem + 'Memory.cells["1_1"].x = 3\n': "an assignment through the surface",
        'local Log = require "KnoxAtlas/Log"\n': "a module outside the surface",
        mem + "table.insert(Memory.cells, 1)\n": "a change of a table",
        'local w = getFileWriter("x", true, false)\n': "a file writer",
        'local d = ModData.getOrCreate("KnoxAtlas")\n': "mod data created",
        "local m = require(name)\n": "an unlisted require",
        mem + 'local f = Memory["observe"]\n': "an index by a string",
    }
    if oracle_problems(good):
        problem("oracle rules refuse a read of the surface: " + "; ".join(oracle_problems(good)))
    for text, what in bad.items():
        if not oracle_problems(text):
            problem("oracle rules do not catch " + what)
    # The lab's Lua parses, and the explorer's driver turns a failure into a regression (REL-04).
    for name in ("oracle.lua", "explore.lua", "membytes.lua", "bench.lua"):
        result = subprocess.run(["luac5.1", "-p", str(ROOT / "lab" / name)], capture_output=True, text=True)
        if result.returncode:
            problem(f"lab/{name}: {result.stderr.strip()}")
    result = subprocess.run([sys.executable, str(ROOT / "lab/explore_run.py"), "--selftest"], capture_output=True, text=True)
    if result.returncode:
        problem("lab/explore_run.py self-test\n" + result.stdout + result.stderr)
    # And no shipped Lua may name it.
    for path in sources() + sorted((LUA / "shared").rglob("*.lua")):
        text = path.read_text(errors="replace")
        for marker in ("oracle", "ORACLE_"):
            if marker in text:
                problem(f"{path.relative_to(ROOT)}: names {marker}, the lab's ground truth")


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
    check_modules()
    check_live()
    check_console()
    check_text()
    check_world_calls(args.game.expanduser() if args.game else None, args.list_allowed)
    if args.game:
        check_game(args.game.expanduser())
        check_mechanics(args.game.expanduser())
    check_tests(args.game.expanduser() if args.game else None)
    check_regex_fuzz()
    check_oracle()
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
    # The paired benchmarks run and agree with themselves, and their comparison is right by hand (SYS-05; tools/bench.py).
    result = subprocess.run([sys.executable, str(ROOT / "tools/bench.py"), "--selftest"], cwd=ROOT, capture_output=True, text=True)
    print((result.stdout.strip().splitlines() or [result.stderr.strip()])[-1])
    if result.returncode:
        problem("bench self-test\n" + result.stdout + result.stderr)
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
