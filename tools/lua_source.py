"""Reading the mod's Lua source for the checks of tools/verify.py: the file lists, comment and string stripping, and the
compiled form (luac5.1 -l) from which globals, method calls and writes to game globals are read. Plain functions, no state
but a cache of listings (a file does not change while a check runs)."""
from functools import lru_cache
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]
LUA = ROOT / "mods/SecondNature/common/media/lua"
CLIENT = LUA / "client"
SHARED = LUA / "shared"
MOD_DIR = CLIENT / "SecondNature"
MAP_DIR = MOD_DIR / "Map"


def lua_files(*bases: Path) -> list[Path]:
    """Every Lua file under the bases (default: the whole mod, client and shared), sorted."""
    return sorted(path for base in (bases or (CLIENT, SHARED)) for path in base.rglob("*.lua"))


def rel(path: Path, root: Path = ROOT) -> str:
    try:
        return path.relative_to(root).as_posix()
    except ValueError:
        return path.as_posix()


def module_name(path: Path) -> str:
    """The name a file is required by: 'SecondNature/Map/Game' for .../client/SecondNature/Map/Game.lua (found from the last
    path part named SecondNature, so a scratch tree laid out the same way is read the same way)."""
    parts = path.with_suffix("").parts
    for index in range(len(parts) - 1, -1, -1):
        if parts[index] == "SecondNature":
            return "/".join(parts[index:])
    return path.with_suffix("").name


def strip(text: str) -> str:
    """The text with comments removed and the inside of every string blanked (quotes kept, newlines kept), so a pattern
    searched in it matches code only. Long brackets, long comments and escapes are understood."""
    out, i, n = [], 0, len(text)
    while i < n:
        c = text[i]
        if text.startswith("--", i):
            long = re.match(r"--\[(=*)\[", text[i:])
            if long:
                end = text.find("]" + long.group(1) + "]", i)
                end = n if end < 0 else end + len(long.group(1)) + 2
                out.append("".join("\n" if ch == "\n" else " " for ch in text[i:end]))
                i = end
            else:
                end = text.find("\n", i)
                end = n if end < 0 else end
                out.append(" " * (end - i))
                i = end
        elif c in "\"'":
            j = i + 1
            while j < n and text[j] != c and text[j] != "\n":
                j += 2 if text[j] == "\\" else 1
            out.append(c + " " * max(0, j - i - 1) + (c if j < n and text[j] == c else ""))
            i = j + 1
        elif c == "[" and re.match(r"\[=*\[", text[i:]):
            equals = re.match(r"\[(=*)\[", text[i:]).group(1)
            end = text.find("]" + equals + "]", i)
            end = n if end < 0 else end + len(equals) + 2
            out.append("".join("\n" if ch == "\n" else " " for ch in text[i:end]))
            i = end
        else:
            out.append(c)
            i += 1
    return "".join(out)


def string_spans(text: str) -> list[tuple[int, str, int, int]]:
    """(line, value, start, end) of every quoted string of the source (start at the opening quote, end after the closing one),
    comments skipped; long-bracket strings are not included."""
    found, i, n, line = [], 0, len(text), 1
    while i < n:
        c = text[i]
        if c == "\n":
            line += 1
            i += 1
        elif text.startswith("--", i):
            long = re.match(r"--\[(=*)\[", text[i:])
            if long:
                end = text.find("]" + long.group(1) + "]", i)
                end = n if end < 0 else end + len(long.group(1)) + 2
                line += text.count("\n", i, end)
                i = end
            else:
                end = text.find("\n", i)
                i = n if end < 0 else end
        elif c in "\"'":
            j, value = i + 1, []
            while j < n and text[j] != c and text[j] != "\n":
                if text[j] == "\\":
                    value.append(text[j + 1:j + 2])
                    j += 2
                else:
                    value.append(text[j])
                    j += 1
            found.append((line, "".join(value), i, j + 1))
            i = j + 1
        elif c == "[" and re.match(r"\[=*\[", text[i:]):
            equals = re.match(r"\[(=*)\[", text[i:]).group(1)
            end = text.find("]" + equals + "]", i)
            end = n if end < 0 else end + len(equals) + 2
            line += text.count("\n", i, end)
            i = end
        else:
            i += 1
    return found


def strings(text: str) -> list[tuple[int, str]]:
    """(line, value) of every quoted string of the source."""
    return [(line, value) for line, value, _, _ in string_spans(text)]


@lru_cache(maxsize=None)
def _listing(path: Path, deep: bool, stamp: tuple) -> str:
    flags = ["-l", "-l"] if deep else ["-l"]
    return subprocess.run(["luac5.1", *flags, "-p", str(path)], capture_output=True, text=True).stdout


def listing(path: Path, deep: bool = False) -> str:
    """The disassembly of one file (luac5.1 -l; deep adds the constants and locals), "" when it does not compile. Cached by
    the file's size and time, so a file made again by a test is read again."""
    stat = path.stat()
    return _listing(path, deep, (stat.st_mtime_ns, stat.st_size))


def globals_read(path: Path) -> set[str]:
    return set(re.findall(r"GETGLOBAL\s+-?\d+\s+-?\d+\s*;\s*(\w+)", listing(path)))


def globals_set(path: Path) -> set[str]:
    return set(re.findall(r"SETGLOBAL\s+-?\d+\s+-?\d+\s*;\s*(\w+)", listing(path)))


def global_lines(path: Path, op: str) -> list[tuple[int, str]]:
    """(line, name) of each GETGLOBAL or SETGLOBAL instruction."""
    found = []
    for raw in listing(path).splitlines():
        m = re.match(r"^\s*\d+\s+\[(\d+)\]\s+" + op + r"\s+-?\d+\s+-?\d+\s*;\s*(\w+)", raw)
        if m:
            found.append((int(m.group(1)), m.group(2)))
    return found


# What a compiled file does with a game global, read from the instruction listing. A register that holds a game global (or a
# field of one) is followed while it is not overwritten, within one function; a method call (SELF) is a "method", a read of a
# game global (or Global.field) a "global", a write to a field of a game global a "hook".
WRITES = {"MOVE", "LOADK", "LOADBOOL", "LOADNIL", "GETUPVAL", "GETGLOBAL", "GETTABLE", "NEWTABLE", "SELF", "ADD", "SUB",
          "MUL", "DIV", "MOD", "POW", "UNM", "NOT", "LEN", "CONCAT", "CALL", "TFORLOOP", "FORLOOP", "FORPREP", "CLOSURE",
          "VARARG", "TESTSET"}
LINE = re.compile(r"^\s*\d+\s+\[(\d+)\]\s+(\w+)\s+(-?\d+)(?:\s+(-?\d+))?(?:\s+(-?\d+))?\s*(?:;\s*(.*))?$")
# Names that are Lua's own, never a game global.
NOT_GAME = {"ipairs", "pairs", "string", "math", "table", "require", "tostring", "tonumber", "type", "pcall", "error", "select",
            "setmetatable", "getmetatable", "unpack", "next", "rawget", "rawset", "print", "os", "assert", "loadstring", "debug",
            "io", "coroutine", "_G", "SecondNature"}


def uses(path: Path) -> list[tuple[int, str, str]]:
    """(line, kind, name) for every method call, game-global read and game-global field write in one file."""
    found, held = [], {}
    for raw in listing(path).splitlines():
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
            held.pop(a, None)  # SELF puts the table in a + 1 and the method in a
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
