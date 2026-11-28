#!/usr/bin/env python3
"""What an older KnoxAtlas does with files written by this one (SYS-07).

  python3 tools/downgrade.py

The rule (Store.open): world.txt records the format its files were written in; a
version that finds a format newer than its own Store.FORMAT is read-only: it may read,
and writes nothing. This runs, each in a Lua state of its own (tools/downgrade.lua, with
the engine replaced by stand-ins that keep files on disk):

  1. this tree: a session that makes a place, a route, a collection, a remembered
     container, a plan and a sighting and saves (Game.load, then Game.save);
  2. the last commit before Store.FORMAT became what it is now (taken from git), over
     those files: its own Game.load, the same kinds of change a player makes, its own
     Game.save;
  3. this tree again over the same files with world.txt stamped one format newer, which
     is what this version will meet after a later one.

After 2 and 3 every file must be byte for byte what 1 left, none added, no file opened
for writing at all (the engine's getFileWriter empties a file when it opens it), the
store read-only, and the player told. Needs the git history (CI checks out with
fetch-depth 0).
"""
import hashlib, pathlib, re, shutil, subprocess, sys, tarfile, io, tempfile

# What the older release is known to do, found by this test; it cannot be changed now, so
# it is held to exactly this and nothing more. Neither changes a byte of an existing file.
KNOWN_OLD = [
    (re.compile(r"^opened KnoxAtlas/ids/[^/]+\.txt for writing$"),
     "rewrites the save's id copy (emptied, then the same id) before it has read the format"),
    (re.compile(r"^opened KnoxAtlas/[^/]+/\w+\.damaged\d*\.txt for writing$"),
     "sets the rows it cannot read aside in a new .damaged file, read-only or not"),
    (re.compile(r"^Lua/KnoxAtlas/[^/]+/\w+\.damaged\d*\.txt was added$"), "the same .damaged file"),
]

ROOT = pathlib.Path(__file__).resolve().parents[1]
CLIENT = "Contents/mods/KnoxAtlas/42/media/lua/client"
STORE = CLIENT + "/KnoxAtlas/Store.lua"


def git(*args, text=True):
    return subprocess.run(["git", *args], cwd=ROOT, capture_output=True, text=text, check=True).stdout


def fmt(source):
    m = re.search(r"FORMAT = (\d+)", source)
    return int(m.group(1)) if m else None


def written(source):
    """The format a single-player world is written in: Store.FORMAT_SP where there is one
    (multiplayer worlds may be stamped newer, Store.formatWritten), else Store.FORMAT. The
    sessions here run as single player (isClient() is false in downgrade.lua)."""
    m = re.search(r"FORMAT_SP = (\d+)", source)
    return int(m.group(1)) if m else fmt(source)


def older():
    """The commit just before the single-player format took its current value, and both formats."""
    now = written((ROOT / STORE).read_text())
    for commit in git("log", "--format=%H", "-G", "FORMAT", "--", STORE).split():
        if written(git("show", f"{commit}:{STORE}")) == now:
            parent = git("rev-parse", commit + "^").strip()
            was = written(git("show", f"{parent}:{STORE}"))
            if was is not None and was < now:
                return parent, was, now
    return None, None, now


def snapshot(zomboid):
    return {p.relative_to(zomboid).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(zomboid.rglob("*")) if p.is_file()}


def session(tree, zomboid, mode):
    run = subprocess.run(["lua5.1", str(ROOT / "tools/downgrade.lua"), str(tree), str(zomboid), mode], cwd=ROOT, capture_output=True, text=True)
    lines = run.stdout.splitlines()
    return run.returncode, lines, run.stderr.strip()


def judge(name, zomboid, before, code, lines, err, problems, known=(), said=()):
    after = snapshot(zomboid)
    opened = [l.split(" ", 1)[1] for l in lines if l.startswith("OPEN ")]
    told = [l.split(" ", 1)[1] for l in lines if l.startswith("TOLD ")]
    found = []
    if code != 0:
        found.append(f"the session failed: {err.splitlines()[-1] if err else code}")
    if "READONLY true" not in lines:
        found.append("the store was not read-only")
    if "LOADED true" not in lines:
        found.append("loading did not finish")
    if "readOnly" not in told:
        found.append("the player was not told")
    for words in said:
        if not any(words in l for l in lines):
            found.append(f"the log never said {words!r}")
    for path in opened:
        found.append(f"opened {path} for writing")
    for path in sorted(set(before) | set(after)):
        if path not in after:
            found.append(f"{path} is gone")
        elif path not in before:
            found.append(f"{path} was added")
        elif before[path] != after[path]:
            found.append(f"{path} changed")
    files = sum(1 for p in before if p.startswith("Lua/"))
    excused = []
    for f in list(found):
        why = next((w for pattern, w in known if pattern.match(f)), None)
        if why:
            found.remove(f)
            excused.append(f"{f}: known, {why}")
    if found:
        verdict = f"{len(found)} problem(s)"
    elif excused:
        verdict = f"every byte kept, read-only, the player told; {len(excused)} known finding(s) of that release, below"
    else:
        verdict = "every byte kept, nothing opened for writing, read-only, the player told"
    print(f"downgrade {name}: {files} files written by this version; {verdict}")
    for f in excused:
        print("   ", f)
    for f in found:
        print("  ", f)
        problems.append(f"{name}: {f}")


def main():
    problems = []
    old, was, now = older()
    if not old:
        print("downgrade: no commit before the current Store.FORMAT in the git history (a shallow clone?); not tested")
        return 1
    with tempfile.TemporaryDirectory() as scratch:
        scratch = pathlib.Path(scratch)
        tar = tarfile.open(fileobj=io.BytesIO(git("archive", "--format=tar", old, CLIENT, text=False)))
        tar.extractall(scratch / "old", filter="data")
        zomboid = scratch / "zomboid"
        zomboid.mkdir()
        code, lines, err = session(ROOT / CLIENT, zomboid, "write")
        if code != 0 or "SAVED" not in lines:
            print("this version's session failed:", err)
            return 1
        stamped = [p for p in (zomboid / "Lua/KnoxAtlas").glob("*/world.txt")]
        if not stamped or f'"format":{now}' not in stamped[0].read_text():
            print(f"this version did not stamp format {now} in world.txt")
            return 1
        written = zomboid.parent / "written"
        shutil.copytree(zomboid, written)
        before = snapshot(zomboid)

        code, lines, err = session(scratch / "old" / CLIENT, zomboid, "reread")
        judge(f"to {old[:10]} (format {was}) from format {now}", zomboid, before, code, lines, err, problems, KNOWN_OLD)

        # This version meeting a later one's files: world.txt (both copies) one format newer than
        # any this version writes (Store.FORMAT + 1; FORMAT_SP may be older than FORMAT).
        newer = fmt((ROOT / STORE).read_text()) + 1
        shutil.rmtree(zomboid)
        shutil.copytree(written, zomboid)
        for path in (zomboid / "Lua/KnoxAtlas").glob("*/world*.txt"):
            path.write_text(path.read_text().replace(f'"format":{now}', f'"format":{newer}'))
        # and a kind of row this version does not know, as a later one may add.
        for path in (zomboid / "Lua/KnoxAtlas").glob("*/places*.txt"):
            path.write_text(path.read_text().replace("#end", '{"t":"from a later version","x":1}\n#end'))
        before = snapshot(zomboid)
        code, lines, err = session(ROOT / CLIENT, zomboid, "reread")
        judge(f"to this version (format {newer - 1}) from format {newer}", zomboid, before, code, lines, err, problems,
              said=("rows not read, left where they are",))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
