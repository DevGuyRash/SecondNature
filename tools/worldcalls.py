"""The Map module does not change the world or send to the server, and does not read who is playing, except where listed.

The check reads the compiled Lua of the Map folder (luac5.1 -l), not the text, so comments and strings do not count, and
refuses:

  - a method call (obj:name()) whose name is a mutator of a world class,
  - a call or read of a game global, or of a field of one (Global.field), that is a mutator or a vanilla function that
    sends to the server or queues actions,
  - a write to a field of a game global (replacing or wrapping a vanilla function): the module's own wraps go through
    Core/Runtime/Hooks (Hooks.wrap), which this check does not see, so a raw write is a wrap the module made outside it,
  - a read of a name that can name the person playing (IDENTITY: account and character names, Steam ids, the server's address,
    friends, chat),

unless the file and name are on tools/map-world-allowed.txt with the reason each is the player's own action or not the
world. A line there that no call matches any more is a problem too, so the list stays the whole truth. The mutators are
tools/world-mutators.txt, built from the game by `python3 tools/worldcalls.py --game DIR --write-mutators`:

  - every public method of the classes in CLASSES (javap -p) whose name starts with a word in VERBS (set, add, remove,
    transmit, send, sync, ...), plus EXTRA;
  - every top-level function of the vanilla Lua (media/lua client and shared) whose body calls sendClientCommand,
    sendServerCommand, a transmit method or ISTimedActionQueue.add, plus VANILLA_EXTRA.

A method call is matched by name alone, whatever it is called on (the receiver's type is not in the bytecode), which is why
the module's own UI calls with a world class's name need an entry. A game global kept in a local is followed within the
function that read it, not through an upvalue or a parameter. By hand:

    python3 tools/worldcalls.py [--list-allowed]            check the Map folder
    python3 tools/worldcalls.py --game DIR --write-mutators  rebuild tools/world-mutators.txt from the game
"""
import collections
from pathlib import Path
import re
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import lua_source as src
from lua_source import ROOT

LIST = ROOT / "tools/world-mutators.txt"
ALLOWED_FILE = ROOT / "tools/map-world-allowed.txt"

# The classes whose objects the module reads (from a survey of every call in the Lua), their supers that javap -p does not
# repeat, and the ones whose mutators matter most.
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
# Not caught by a verb: creates the table in the save's ModData; rolls a pump's fuel the first time it is asked, which draws
# random numbers, may add a sign object to a neighbouring square, writes the level into the object's mod data and transmits it
# (javap of IsoObject.getPipedFuelAmount); makes the object's mod data table where it has none.
EXTRA = {"getOrCreate": "ModData", "getPipedFuelAmount": "IsoObject", "getModData": "IsoObject"}
VANILLA_SENDS = re.compile(r"\bsendClientCommand\s*\(|\bsendServerCommand\s*\(|[:.]transmit\w*\s*\(|\bISTimedActionQueue\.add(After)?\s*\(")
VANILLA_EXTRA = {"ISTimedActionQueue.add": "queues a timed action for the player",
                 "ISTimedActionQueue.addAfter": "queues a timed action for the player",
                 "ISTimedActionQueue.clear": "cancels the player's timed actions"}

# What names the person playing, read from javap -p of IsoPlayer, IsoGameCharacter, SurvivorDesc, LuaManager$GlobalObject,
# Core, ChatManager and SteamFriends: account and character names, Steam ids and profiles, the server's address and password,
# friends and chat. Map's Lua reads none of them (the map is the world's, never a character's); a file may be on the allowed
# list only for a name that is not a person's (an item script's display name).
IDENTITY = {"getUsername", "getDisplayName", "getSteamID", "getFullName", "getFullname", "getForename", "getSurname",
            "getDescriptor", "getClientUsername", "getOnlineUsername", "getCurrentUserSteamID", "getAccountUsed",
            "getServerIP", "getServerPort", "getServerName", "getServerAddressFromArgs", "getServerPasswordFromArgs",
            "getSteamIDFromUsername", "getSteamProfileNameFromSteamID", "getSteamProfileNameFromUsername",
            "getPlayerFromUsername", "getFriendsList", "GetFriendPersonaName", "GetFriendList", "getLastChatMessage",
            "getChatElement", "getChatManager", "getOnlineID", "getOnlinePlayers", "getConnectedPlayers", "getPlayerByOnlineID",
            "getPlayerByUserName", "getSteamId", "getChatMessage"}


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


def write(game, path=LIST):
    rows = generate(game)
    lines = ["# Names that change the world or send to the server, built by `python3 tools/worldcalls.py --game DIR --write-mutators`",
             "# from javap -p of the CLASSES of tools/worldcalls.py and the vanilla Lua. name<TAB>where"]
    lines += [f"{n}\t{','.join(sorted(rows[n]))}" for n in sorted(rows)]
    path.write_text("\n".join(lines) + "\n")
    return len(rows)


def load(path=LIST):
    rows = {}
    for line in path.read_text().splitlines():
        if line and not line.startswith("#"):
            name, where = line.split("\t")
            rows[name] = where
    return rows


def load_allowed(path=ALLOWED_FILE):
    """{(kind, file, name): reason} from the data file: kind<TAB>file<TAB>name<TAB>reason, file relative to the Map folder."""
    rows = {}
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if not line.strip() or line.startswith("#"):
            continue
        cells = line.split("\t")
        if len(cells) != 4 or cells[0] not in ("call", "hook", "identity") or not cells[3].strip():
            raise ValueError(f"{path.name}:{number}: a line is kind<TAB>file<TAB>name<TAB>reason, with kind call, hook or identity")
        rows[(cells[0], cells[1], cells[2])] = cells[3]
    return rows


def map_files(root=src.MAP_DIR):
    return sorted(root.rglob("*.lua"))


def check(problem, paths=None, base=src.MAP_DIR, mutators=None, allowed=None, listing=False):
    """Calls problem(text) for each refused use; returns the allowed ones as (file:line, name, why). With `paths` given
    (a scratch file) the list of entries no call matches is not checked."""
    mutators = load() if mutators is None else mutators
    allowed = load_allowed() if allowed is None else allowed
    seen, out, told = set(), [], set()
    raw = problem

    def problem(text):  # one line of the source can make the same call twice
        if text not in told:
            told.add(text)
            raw(text)

    for path in paths or map_files(base):
        name = path.relative_to(base).as_posix() if base in path.parents else path.name
        for line, kind, what in src.uses(path):
            where = f"{name}:{line}"
            short = what.rsplit(".", 1)[-1]
            if kind == "hook":
                key = ("hook", name, what)
                if key in allowed:
                    seen.add(key)
                    out.append((where, "writes " + what, allowed[key]))
                else:
                    problem(f"{where}: writes {what}, a field of a game global: wrap a game function through Hooks.wrap, or list it in tools/map-world-allowed.txt with the reason")
                continue
            if short in IDENTITY:
                key = ("identity", name, short)
                if key in allowed:
                    seen.add(key)
                    out.append((where, what, allowed[key]))
                else:
                    problem(f"{where}: reads {what}, which can name the person playing: Map reads nothing of a player's identity (tools/map-world-allowed.txt only for a name that is not a person's)")
                continue
            hit = mutators.get(what) or (mutators.get(short) if kind == "global" and "." in what else None)
            if not hit:
                continue
            key = ("call", name, what) if ("call", name, what) in allowed else ("call", name, short)
            if key in allowed:
                seen.add(key)
                out.append((where, what, allowed[key]))
            else:
                problem(f"{where}: calls {what} ({hit}), which changes the world or sends to the server: list it in tools/map-world-allowed.txt with the reason, or do not")
    if paths is None:
        for key in sorted(set(allowed) - seen):
            problem(f"tools/map-world-allowed.txt has {key[0]} {key[1]} {key[2]}, which the Map Lua no longer makes: remove the line")
    if listing:
        for where, what, why in out:
            print(f"ALLOWED {where} {what}: {why}")
    return out


# Calls planted in a scratch file, each of which the check must refuse (or, where `refused` is False, is known not to see).
# The first column is the code, the second what it is, from javap (the class that has it) or the vanilla Lua.
PLANTED = [
    ("container:setExplored(true)", "ItemContainer.setExplored", True),
    ("container:setHasBeenLooted(false)", "ItemContainer.setHasBeenLooted", True),
    ("square:AddWorldInventoryItem(item, 0, 0, 0)", "IsoGridSquare.AddWorldInventoryItem", True),
    ("obj:removeFromWorld()", "IsoObject.removeFromWorld", True),
    ("obj:transmitModData()", "IsoObject.transmitModData", True),
    ("sendClientCommand(player, 'object', 'emptyTrash', {})", "GlobalObject.sendClientCommand", True),
    ("sendServerCommand('x', 'y', {})", "GlobalObject.sendServerCommand", True),
    ("ModData.transmit('Map')", "ModData.transmit", True),
    ("ISTimedActionQueue.add(action)", "vanilla ISTimedActionQueue.add", True),
    ("ItemPickerJava.fillContainer(container, player)", "ItemPickerJava.fillContainer", True),
    ("local q = ISTimedActionQueue q.add(action)", "vanilla ISTimedActionQueue.add, through a local", True),
    ("local q = ISTimedActionQueue local function f() q.add(action) end", "a global kept in an upvalue is not followed", False),
    ("ISWorldMap.render = function() end", "a hook not on the list", True),
    ("getSandboxOptions():set('LootRespawn', 1)", "SandboxOptions.set", True),
    ("local n = player:getUsername()", "IsoPlayer.getUsername", True),
    ("local n = player:getDescriptor():getForename()", "SurvivorDesc.getForename", True),
    ("local id = getCurrentUserSteamID()", "GlobalObject.getCurrentUserSteamID", True),
    ("local ip = getServerIP()", "GlobalObject.getServerIP", True),
    ("local n = player:getDisplayName()", "IsoPlayer.getDisplayName", True),
    ("local n = getChatManager()", "the chat", True),
]


def selftest(scratch):
    """The check refuses each planted call (or, where PLANTED says so, is known not to); returns the failures."""
    failures = []
    for code, what, refused in PLANTED:
        path = scratch / "Planted.lua"
        path.write_text("local player, container, square, obj, item, action = nil, nil, nil, nil, nil, nil\n" + code + "\n")
        caught = []
        check(caught.append, [path], base=scratch)
        if bool(caught) != refused:
            failures.append(f"{code!r} ({what}): {'refused' if caught else 'not refused'}")
    return failures


def main(argv):
    game = Path(argv[argv.index("--game") + 1]).expanduser() if "--game" in argv else None
    if "--write-mutators" in argv:
        if not game:
            sys.exit("--write-mutators needs --game")
        print(f"{write(game)} names written to {LIST}")
        return 0
    problems = []
    if game and set(generate(game)) != set(load()):
        problems.append("tools/world-mutators.txt is not what this game build gives: run tools/worldcalls.py --game DIR --write-mutators")
    allowed = check(problems.append, listing="--list-allowed" in argv)
    for text in problems:
        print("PROBLEM", text)
    print(f"world calls: {len(problems)} problem(s); {len(allowed)} allowed uses, each with its reason")
    return 1 if problems else 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
