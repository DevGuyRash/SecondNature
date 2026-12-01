"""DEP-04: the shipped Lua does not change the world or send to the server.

The check reads the compiled Lua (luac5.1 -l), not the text, so comments and strings
do not count, and refuses:

  - a method call (obj:name()) whose name is a mutator of a world class,
  - a call or read of a game global, or of a field of one (Global.field, Global.a.b),
    that is a mutator or a vanilla function that sends to the server or queues actions,
  - a write to a field of a game global (replacing or wrapping a vanilla function),

unless the file and name are on ALLOWED or HOOKS below, each with the reason it is
the player's own action or not the world. The mutators are tools/world-mutators.txt,
built from the game by `tools/check.py --game DIR --write-mutators`:

  - every public method of the classes in CLASSES (javap -p) whose name starts with a
    word in VERBS (set, add, remove, transmit, send, sync, ...), plus EXTRA;
  - every top-level function of the vanilla Lua (media/lua/client and shared) whose
    body calls sendClientCommand, sendServerCommand, a transmit method or
    ISTimedActionQueue.add, plus VANILLA_EXTRA.

A method call is matched by name alone, whatever it is called on (the receiver's type
is not in the bytecode), which is why UI calls with a world class's name need an entry.
A game global kept in a local is followed within the function that read it, not
through an upvalue or a parameter: ActionLog's before(ISBaseTimedAction, "begin", ...)
writes class[method] on its parameter and is not seen (it calls the original; read by
hand). Watch.installAsking wraps the engine's ItemContainer:requestServerItemsForContainer through its class's
metatable (a table read from __classmetatables, kept in a local) and is not seen either: the wrapper calls the
original first with the same arguments and only notes the time (read by hand). The reasons below were read from the code by hand; the check does not prove that
a wrapper calls its original.
"""
import collections, pathlib, re, subprocess

ROOT = pathlib.Path(__file__).resolve().parents[1]
CLIENT = ROOT / "Contents/mods/KnoxAtlas/42/media/lua/client"
LIST = ROOT / "tools/world-mutators.txt"

# The classes whose objects the mod reads (from a survey of every call in the shipped Lua),
# their supers that javap -p does not repeat, and the ones whose mutators matter most.
CLASSES = """zombie.iso.IsoObject zombie.iso.IsoGridSquare zombie.iso.IsoMovingObject zombie.iso.IsoCell
zombie.iso.IsoWorld zombie.iso.IsoMetaGrid zombie.iso.IsoMetaChunk zombie.iso.RoomDef zombie.iso.BuildingDef
zombie.iso.areas.IsoRoom zombie.iso.areas.IsoBuilding zombie.iso.areas.SafeHouse zombie.inventory.ItemContainer
zombie.inventory.InventoryItem zombie.inventory.types.Food zombie.inventory.ItemPickerJava
zombie.characters.IsoPlayer zombie.characters.IsoGameCharacter zombie.characters.IsoZombie
zombie.iso.objects.IsoDeadBody zombie.vehicles.BaseVehicle zombie.vehicles.VehiclePart zombie.SandboxOptions
zombie.network.ServerOptions zombie.GameTime zombie.world.moddata.ModData zombie.worldMap.WorldMapVisited
zombie.worldMap.symbols.WorldMapSymbols zombie.worldMap.UIWorldMapV1 zombie.worldMap.UIWorldMapV3
zombie.worldMap.streets.WorldMapStreetsV1 zombie.worldMap.streets.EditStreetsV1
zombie.Lua.LuaManager$GlobalObject""".split()
VERBS = ("set add remove transmit send sync request spawn put clear delete destroy create use fill replace place drop "
         "dump damage burn kill explode empty take give move teleport reset change apply consume break repair unlock "
         "lock open close toggle center").split()
VERB = re.compile(r"^(" + "|".join(VERBS) + r")($|[A-Z_0-9])", re.I)
# Not caught by a verb: creates the table in the save's ModData; rolls a pump's fuel the first time it
# is asked, which draws random numbers, may add a sign object to a neighbouring square, writes the level
# into the object's mod data and transmits it (javap of IsoObject.getPipedFuelAmount); makes the object's
# mod data table where it has none.
EXTRA = {"getOrCreate": "ModData", "getPipedFuelAmount": "IsoObject", "getModData": "IsoObject"}
VANILLA_SENDS = re.compile(r"\bsendClientCommand\s*\(|\bsendServerCommand\s*\(|[:.]transmit\w*\s*\(|\bISTimedActionQueue\.add(After)?\s*\(")
VANILLA_EXTRA = {"ISTimedActionQueue.add": "queues a timed action for the player",
                 "ISTimedActionQueue.addAfter": "queues a timed action for the player",
                 "ISTimedActionQueue.clear": "cancels the player's timed actions"}

# Calls on the list that the shipped Lua makes, and why each is allowed: (file under
# KnoxAtlas/, name) -> reason. An entry that no longer matches a call is a problem too.
ALLOWED = {
    ("Gas.lua", "getModData"): "read only, and only after hasModData() says the pump's table is there, so none is made; the pump's level is never asked for with getPipedFuelAmount",
    ("Install.lua", "ISWorldMap.onConfirmForget"): "the original Forget, called by the mod's wrapper of it with the player's own answer, exactly as the game would call it",
    ("ui/Ask.lua", "addChild"): "ISUIElement:addChild on the mod's own dialog, not IsoObject",
    ("ui/Dock.lua", "addChild"): "ISUIElement:addChild on the mod's own panel",
    ("ui/SearchBox.lua", "addChild"): "ISUIElement:addChild on the mod's own search panel",
    ("Install.lua", "addChild"): "ISUIElement:addChild putting the mod's panels on the player's map",
    ("Options.lua", "addItem"): "a ModOptions combo box's item, not ItemContainer",
    ("Options.lua", "create"): "PZAPI.ModOptions:create, the mod's own options page, not ModData",
    ("ui/Menus.lua", "addOption"): "ISContextMenu:addOption in the player's right-click menu, not ServerOptions",
    ("ui/Menus.lua", "clear"): "ISContextMenu:clear of a submenu the mod fills",
    ("ui/Chips.lua", "setHeight"): "the mod's own panel",
    ("ui/Chips.lua", "ISPanel.setWidth"): "Chips:setWidth calling its base class ISPanel for the mod's own panel",
    ("ui/Rows.lua", "ISPanelJoypad.setWidth"): "Rows:setWidth calling its base class ISPanelJoypad for the mod's own list",
    ("ui/Dock.lua", "setHeight"): "the mod's own panel",
    ("ui/Hud.lua", "setHeight"): "the mod's own panel", ("ui/SearchBox.lua", "setHeight"): "the mod's own panel",
    ("ui/Dock.lua", "setWidth"): "the mod's own panel", ("ui/Hud.lua", "setWidth"): "the mod's own panel",
    ("ui/SearchBox.lua", "setWidth"): "the mod's own panel",
    ("ui/Dock.lua", "setX"): "the mod's own panel", ("ui/Hud.lua", "setX"): "the mod's own panel",
    ("ui/SearchBox.lua", "setX"): "the mod's own panel",
    ("ui/Dock.lua", "setY"): "the mod's own panel", ("ui/Hud.lua", "setY"): "the mod's own panel",
    ("ui/SearchBox.lua", "setY"): "the mod's own panel",
    ("ui/Dock.lua", "setTitle"): "the mod's own panel's title, not SafeHouse",
    ("Install.lua", "setZoom"): "the player's map view: zoom to a result they picked, or with speed while they follow a route (Trip.zoomWithSpeed)",
    ("Install.lua", "centerOn"): "the player's map view: a result they picked, or their own position while they follow a route",
    ("Install.lua", "setBoolean"): "the map's HideUnvisited drawing flag, for the player's full-atlas setting (in multiplayer only where the server makes the map known)",
    ("Game.lua", "addStreetData"): "a private UIWorldMap the mod makes to read the street files; never shown",
    ("Game.lua", "setStreetData"): "the same private map's street editor, to read the junctions",
    ("Store.lua", "ModData.getOrCreate"): "single player only: an id for the save kept in its own ModData, so a restored backup finds its history; never sent",
    ("Watch.lua", "ISInventoryPane.onConfirmDelete"): "read to wrap it: the wrapper calls the original, which sends emptyTrash only when the player says yes",
    ("Watch.lua", "ISMoveableSpriteProps.pickUpMoveableInternal"): "read to wrap it: the wrapper calls the original with the same arguments when the player picks furniture up",
    ("Watch.lua", "ISMoveableSpriteProps.placeMoveableInternal"): "read to wrap it: the wrapper calls the original with the same arguments when the player puts furniture down",
    ("Install.lua", "ISWorldMap.ToggleWorldMap"): "the game's own way to open the map (the M key; it queues ISReadWorldMap for the player), called when the player asks the mod to show something on the map",
}

# Writes to fields of game globals (wrapping vanilla functions), and why each is allowed.
HOOKS = {
    ("Install.lua", "ISWorldMap.ShowWorldMap"): "calls the original, then puts the mod's panels on the map it opened",
    ("Install.lua", "ISWorldMap.prerender"): "wraps the map's drawing for the mod's layer; calls the original",
    ("Install.lua", "ISWorldMap.close"): "closes the mod's search, then calls the original",
    ("Install.lua", "ISWorldMap.onConfirmForget"): "calls the original (the player's own Forget, which the game asked them to confirm), then, where they said yes, has the route's stretches worked out again; adds nothing to what the game does",
    ("Install.lua", "ISWorldMap.onRightMouseUp"): "calls the original first; where it showed nothing, the mod's menu for the player's right-click",
    ("Install.lua", "ISWorldMap.onMouseUp"): "the player's click on one of the mod's own targets is the mod's; any other goes to the original",
    ("Install.lua", "ISWorldMap.onKeyRelease"): "keys typed into the mod's search are the mod's; any other goes to the original",
    ("Install.lua", "ISWorldMap.onKeyPress"): "keys a list of the mod's panel acts on when it has the keyboard (Rows.onKey) are the mod's; any other goes to the original",
    ("Install.lua", "ISWorldMap.isKeyConsumed"): "says the map consumes the keys of a list of the mod's panel that has the keyboard (Rows.takes); otherwise the original's answer",
    ("Install.lua", "ISWorldMap.onMouseDown"): "a click on the map gives the keyboard back from the mod's panel lists (Rows.focused = nil), then calls the original",
    ("Install.lua", "ISWorldMap.onJoypadDown"): "joypad buttons on the mod's search are the mod's; any other goes to the original",
    ("Install.lua", "ISMiniMapInner.prerender"): "calls the original, then draws the mod's layer on the minimap",
    ("Install.lua", "ISMiniMapInner.onRightMouseUp"): "calls the original, then offers the route menu for the player's right-click",
    ("Watch.lua", "ISInventoryPane.onConfirmDelete"): "calls the original with the same arguments; after the player's yes, looks at the container once it is empty",
    ("Watch.lua", "ISInventoryTransferAction.checkQueueList"): "notes transfers the game merges into one; calls the original first with the same arguments",
    ("Watch.lua", "ISInventoryTransferAction.?"): "wrap(name) for start, stop and perform: notes the player's own transfer (only when the character is the local player) and calls the original with the same arguments",
    ("Watch.lua", "ISMoveableSpriteProps.pickUpMoveableInternal"): "follows furniture the player picks up; calls the original",
    ("Watch.lua", "ISMoveableSpriteProps.placeMoveableInternal"): "follows furniture the player puts down; calls the original",
    ("ActionLog.lua", "ISTimedActionQueue.addToQueue"): "logs a timed action queued; calls the original",
    ("ActionLog.lua", "ISTimedActionQueue.resetQueue"): "logs the queue cleared; calls the original",
}

# SYS-09: what names the person playing, read from javap -p of IsoPlayer, IsoGameCharacter,
# SurvivorDesc, LuaManager$GlobalObject, Core, ChatManager and SteamFriends: account and
# character names, Steam IDs and profiles, the server's address and password, friends and
# chat. None may be read by the shipped Lua except as IDENTITY_ALLOWED says.
IDENTITY = {"getUsername", "getDisplayName", "getSteamID", "getFullName", "getFullname", "getForename", "getSurname",
            "getDescriptor", "getClientUsername", "getOnlineUsername", "getCurrentUserSteamID", "getAccountUsed",
            "getServerIP", "getServerPort", "getServerName", "getServerAddressFromArgs", "getServerPasswordFromArgs",
            "getSteamIDFromUsername", "getSteamProfileNameFromSteamID", "getSteamProfileNameFromUsername",
            "getPlayerFromUsername", "getFriendsList", "GetFriendPersonaName", "GetFriendList", "getLastChatMessage",
            "getChatElement", "getChatManager", "getOnlinePlayers", "getConnectedPlayers"}
IDENTITY_ALLOWED = {
    ("Items.lua", "getDisplayName"): "an item script's name (Item:getDisplayName), not a player's",
    ("Items.lua", "getFullName"): "an item script's module.name, not a player's",
    ("Recipes.lua", "getDisplayName"): "a recipe input or output item's name, not a player's",
    ("Recipes.lua", "getFullName"): "a recipe input or output item's module.name, not a player's",
    ("Snap.lua", "getDisplayName"): "an inventory item's name in a log line, not a player's",
    ("Models.lua", "getFullName"): "a vehicle script's module.name, not a player's",
    ("Defs.lua", "getDisplayName"): "a fluid's translated name (Fluid:getDisplayName), not a player's",
    ("Game.lua", "getOnlinePlayers"): "Game.others reads only where other players stand (getX, getY, the building of their square) and whether they are dead or in a vehicle; no name, id or account is read or kept (Others.lua stores places and times only)",
}

NOT_GAME = {"KnoxAtlas", "ipairs", "pairs", "string", "math", "table", "require", "tostring", "tonumber", "type", "pcall",
            "error", "select", "setmetatable", "getmetatable", "unpack", "next", "rawget", "rawset", "print", "os", "assert",
            "loadstring", "debug", "io", "coroutine", "_G"}


def generate(game):
    """name -> where it comes from, read from the game: javap and the vanilla Lua."""
    out = collections.defaultdict(set)
    jar = game / "projectzomboid.jar"
    for c in CLASSES:
        listing = subprocess.run(["javap", "-p", "-cp", str(jar), c], capture_output=True, text=True)
        if listing.returncode:
            raise SystemExit(f"javap could not read {c}")
        short = c.rsplit(".", 1)[-1].replace("LuaManager$", "")
        for name in re.findall(r"^\s+public [^(=]*?\b(\w+)\(", listing.stdout, re.M):
            if VERB.match(name):
                out[name].add(short)
    for name, where in EXTRA.items():
        out[name].add(where)
    head = re.compile(r"^(?:function\s+([A-Za-z_]\w*)[.:]([A-Za-z_]\w*)\s*\(|([A-Za-z_]\w*)\.([A-Za-z_]\w*)\s*=\s*function\b)", re.M)
    for folder in ("client", "shared"):
        for path in sorted((game / "media/lua" / folder).rglob("*.lua")):
            text = path.read_text(errors="replace")
            heads = list(head.finditer(text))
            for i, m in enumerate(heads):
                body = text[m.end():heads[i + 1].start() if i + 1 < len(heads) else len(text)]
                if VANILLA_SENDS.search(body):
                    out[(m.group(1) or m.group(3)) + "." + (m.group(2) or m.group(4))].add("vanilla " + path.relative_to(game / "media/lua").as_posix())
    for name in VANILLA_EXTRA:
        out[name].add("vanilla")
    return out


def write(game):
    rows = generate(game)
    lines = ["# Names that change the world or send to the server, built by tools/check.py --game DIR --write-mutators",
             "# from javap -p of tools/worldcalls.py CLASSES and the vanilla Lua. name<TAB>where"]
    lines += [f"{n}\t{','.join(sorted(rows[n]))}" for n in sorted(rows)]
    LIST.write_text("\n".join(lines) + "\n")
    return len(rows)


def load():
    rows = {}
    for line in LIST.read_text().splitlines():
        if line and not line.startswith("#"):
            name, where = line.split("\t")
            rows[name] = where
    return rows


WRITES = {"MOVE", "LOADK", "LOADBOOL", "LOADNIL", "GETUPVAL", "GETGLOBAL", "GETTABLE", "NEWTABLE", "SELF", "ADD", "SUB",
          "MUL", "DIV", "MOD", "POW", "UNM", "NOT", "LEN", "CONCAT", "CALL", "TFORLOOP", "FORLOOP", "FORPREP", "CLOSURE", "VARARG", "TESTSET"}
LINE = re.compile(r"^\s*\d+\s+\[(\d+)\]\s+(\w+)\s+(-?\d+)(?:\s+(-?\d+))?(?:\s+(-?\d+))?\s*(?:;\s*(.*))?$")


def uses(path):
    """(line, kind, name) for every method call, game-global read and game-global field
    write in one file. kind is "method", "global" or "hook"."""
    listing = subprocess.run(["luac5.1", "-l", "-p", str(path)], capture_output=True, text=True, check=True).stdout
    found, held = [], {}
    for raw in listing.splitlines():
        if raw.startswith(("main <", "function <")):
            held = {}
            continue
        m = LINE.match(raw)
        if not m:
            continue
        line, op, a, b, c, note = int(m.group(1)), m.group(2), int(m.group(3)), m.group(4), m.group(5), m.group(6) or ""
        consts = re.findall(r'"((?:[^"\\]|\\.)*)"', note)
        if op == "GETGLOBAL":
            name = note.strip()
            if name not in NOT_GAME:
                found.append((line, "global", name))
                held[a] = name
            else:
                held.pop(a, None)
            continue
        if op in ("GETTABLE", "SELF"):
            base = held.get(int(b))
            key = consts[-1] if int(c) < 0 and consts else None
            if op == "SELF" and key:
                found.append((line, "method", key))
            if base and key:
                found.append((line, "global", base + "." + key))
            # SELF puts the table in a + 1 and the method in a.
            held.pop(a, None)
            if op == "SELF":
                held.pop(a + 1, None)
            elif base and key:
                held[a] = base + "." + key
            continue
        if op == "SETTABLE":
            base = held.get(a)
            if base:
                key = consts[0] if int(b) < 0 and consts else "?"
                found.append((line, "hook", base + "." + key))
            continue
        if op in WRITES:
            held.pop(a, None)
    return found


def check(problem, paths=None, listing=False):
    """Calls problem(text) for each refused use; returns the allowed ones as (file:line, name, why)."""
    mutators = load()
    allowed, used_allowed, used_hooks = [], set(), set()
    for path in paths or sorted(CLIENT.rglob("*.lua")):
        rel = path.relative_to(CLIENT / "KnoxAtlas").as_posix() if (CLIENT / "KnoxAtlas") in path.parents else path.name
        for line, kind, name in uses(path):
            where = f"{rel}:{line}"
            if kind == "hook":
                why = HOOKS.get((rel, name))
                if why:
                    used_hooks.add((rel, name))
                    allowed.append((where, "writes " + name, why))
                else:
                    problem(f"{where}: writes {name}, a field of a game global (DEP-04): add it to HOOKS in tools/worldcalls.py with the reason, or do not")
                continue
            short = name.rsplit(".", 1)[-1] if kind == "global" else name
            hit = mutators.get(name) or (mutators.get(short) if kind == "global" and "." in name else None)
            if not hit:
                continue
            key = (rel, name) if (rel, name) in ALLOWED else (rel, short)
            why = ALLOWED.get(key)
            if why:
                used_allowed.add(key)
                allowed.append((where, name, why))
            else:
                problem(f"{where}: calls {name} ({hit}), which changes the world or sends to the server (DEP-04): add it to ALLOWED in tools/worldcalls.py with the reason, or do not")
    used_identity = set()
    for path in paths or sorted(CLIENT.rglob("*.lua")):
        rel = path.relative_to(CLIENT / "KnoxAtlas").as_posix() if (CLIENT / "KnoxAtlas") in path.parents else path.name
        for line, kind, name in uses(path):
            short = name.rsplit(".", 1)[-1]
            if kind == "hook" or short not in IDENTITY:
                continue
            why = IDENTITY_ALLOWED.get((rel, short))
            if why:
                used_identity.add((rel, short))
                allowed.append((f"{rel}:{line}", name, why))
            else:
                problem(f"{rel}:{line}: reads {name}, which can name the person playing (SYS-09): add it to IDENTITY_ALLOWED in tools/worldcalls.py with the reason, or do not")
    if paths is None:
        for key in sorted(set(IDENTITY_ALLOWED) - used_identity):
            problem(f"tools/worldcalls.py IDENTITY_ALLOWED has {key}, which the shipped Lua no longer calls")
        for key in sorted(set(ALLOWED) - used_allowed):
            problem(f"tools/worldcalls.py ALLOWED has {key}, which the shipped Lua no longer calls")
        for key in sorted(set(HOOKS) - used_hooks):
            problem(f"tools/worldcalls.py HOOKS has {key}, which the shipped Lua no longer writes")
    if listing:
        for where, name, why in allowed:
            print(f"ALLOWED {where} {name}: {why}")
    return allowed


# Calls planted in a scratch file, each of which the check must refuse. The first column is
# what it is, from javap (the class that has it) or the vanilla Lua.
PLANTED = [
    ("container:setExplored(true)", "ItemContainer.setExplored"),
    ("container:setHasBeenLooted(false)", "ItemContainer.setHasBeenLooted"),
    ("square:AddWorldInventoryItem(item, 0, 0, 0)", "IsoGridSquare.AddWorldInventoryItem"),
    ("obj:removeFromWorld()", "IsoObject.removeFromWorld"),
    ("obj:transmitModData()", "IsoObject.transmitModData"),
    ("sendClientCommand(player, 'object', 'emptyTrash', {})", "GlobalObject.sendClientCommand"),
    ("sendServerCommand('x', 'y', {})", "GlobalObject.sendServerCommand"),
    ("ModData.transmit('KnoxAtlas')", "ModData.transmit"),
    ("ISTimedActionQueue.add(action)", "vanilla ISTimedActionQueue.add"),
    ("ItemPickerJava.fillContainer(container, player)", "ItemPickerJava.fillContainer"),
    ("local q = ISTimedActionQueue q.add(action)", "vanilla ISTimedActionQueue.add, through a local"),
    ("local q = ISTimedActionQueue local function f() q.add(action) end", "a global kept in an upvalue is not followed: not refused"),
    ("ISWorldMap.render = function() end", "a hook not on HOOKS"),
    ("getSandboxOptions():set('LootRespawn', 1)", "SandboxOptions.set"),
    ("local n = player:getUsername()", "SYS-09: IsoPlayer.getUsername"),
    ("local n = player:getDescriptor():getForename()", "SYS-09: SurvivorDesc.getForename"),
    ("local id = getCurrentUserSteamID()", "SYS-09: GlobalObject.getCurrentUserSteamID"),
    ("local ip = getServerIP()", "SYS-09: GlobalObject.getServerIP"),
    ("local n = player:getDisplayName()", "SYS-09: IsoPlayer.getDisplayName outside the files allowed it"),
]


def selftest(scratch):
    """The check refuses each planted call (or, where PLANTED says so, is known not to)."""
    failures = []
    for code, what in PLANTED:
        path = scratch / "Planted.lua"
        path.write_text("local player, container, square, obj, item, action = nil, nil, nil, nil, nil, nil\n" + code + "\n")
        caught = []
        check(caught.append, [path])
        expect_caught = "not refused" not in what
        if bool(caught) != expect_caught:
            failures.append(f"{code!r} ({what}): {'refused' if caught else 'not refused'}")
    return failures
