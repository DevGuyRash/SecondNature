#!/usr/bin/env python3
"""What an older KnoxAtlas does with files written by this one (SYS-07).

  python3 tools/downgrade.py

The rule (Store.open): world.txt records the format its files were written in; a
version that finds a format newer than its own Store.FORMAT is read-only: it may read,
and writes nothing. A version of the same format reads and writes them as its own. This
runs, each in a Lua state of its own (tools/downgrade.lua, with the engine replaced by
stand-ins that keep files on disk):

  1. this tree: a session that makes a place, a route, a collection, a remembered
     container, a journal entry, a revisit, a plan, a sighting (and in multiplayer another
     player seen) and saves (Game.load, then Game.save), in single player and, in a folder
     of its own, as a client of a server (format 4);
  2. older trees, taken from git, over those files: its own Game.load, the same kinds of
     change a player makes, its own Game.save:
       - the last commit before the single-player Store.FORMAT became what it is now, over
         the single-player files;
       - the previous release (the last commit before mod.info's modversion became the one
         it is now) and the last release before Store.FORMAT took its current value (2.2.0
         today), each over the single-player and the multiplayer files;
  3. this tree again over the single-player files with world.txt stamped one format newer,
     which is what this version will meet after a later one.

Where the older tree's format is older than the files' (and in 3): every file must be byte
for byte what 1 left, none added, no file opened for writing at all (the engine's
getFileWriter empties a file when it opens it), the store read-only, and the player told.
Where it is the same format: the store is not read-only, no file is gone, nothing is set
aside as unreadable, the format is not lowered, and every row this version wrote is still
in its file (numbers may have moved on, as counts and ages do in a session, and fields
may have been added; text, flags and lists of what was there must be kept). Files this
version writes must not name the home folder. Needs the git history (CI checks out with
fetch-depth 0).
"""
import hashlib, io, json, pathlib, re, shutil, subprocess, sys, tarfile, tempfile

# What the older releases are known to do, found by this test; they cannot be changed now, so
# they are held to exactly this and nothing more.
KNOWN_OLD = [
    (re.compile(r"^opened KnoxAtlas/ids/[^/]+\.txt for writing$"),
     "rewrites the save's id copy (emptied, then the same id) before it has read the format"),
    (re.compile(r"^opened KnoxAtlas/[^/]+/\w+\.damaged\d*\.txt for writing$"),
     "sets the rows it cannot read aside in a new .damaged file, read-only or not"),
    (re.compile(r"^Lua/KnoxAtlas/[^/]+/\w+\.damaged\d*\.txt was added$"), "the same .damaged file"),
]
# A release before 2.3.1 keeps each mod's absolute folder in the manifest; it reads the folders
# as this version writes them as other folders, says once that the mods changed, and (where it
# may write) writes its own back. This version reads those as the same folders (Game.modFolder).
KNOWN_SAME = [
    (re.compile(r"^Lua/KnoxAtlas/[^/]+/world(\.new)?\.txt: a row this version wrote is not there: .*\"rounds\": \d+"),
     "writes world.txt without the `rounds` field (that this world has had a ledger); the ledger file itself is left alone, so it is still read"),
    (re.compile(r"^Lua/KnoxAtlas/[^/]+/otherslost(\.new)?\.txt: a row this version wrote is not there: .*\"by\": \"rounds\""),
     "empties otherslost.txt once it has written the sightings, which then hold the span (checked: the failed save below)"),
    (re.compile(r"^Lua/KnoxAtlas/[^/]+/manifest(\.new)?\.txt: a row this version wrote is not there: .*\"layout\""),
     "writes the mods' absolute folders back into the manifest (said once as the mods changed)"),
]

# Keys of a row that an older release rewrites without, because it does not know them: only these, and only where
# the rest of the row is there. The road pace is `driveRoad` (and what is left of its prior, `driveRoadPrior`) in the
# prefs row, beside `drive`, the plain pace the older release reads and writes as its own; without them this version
# seeds the road pace again from `drive`, as a prior, and its trips do not count in the statistics until it has learned.
# `turns` is the turn rules a new plan starts with (Route.turns, NAV-23): without it this version reads none (no field is
# none), so a plan made after such a downgrade starts without turn rules until the player chooses again. What an older
# release does with a plan's own rules (`plan.turns`) is not checked here: the plans written by this test have none.
IGNORE_SAME = [(re.compile(r"/prefs(\.new)?\.txt$"), ("driveRoad", "driveRoadPrior", "turns"))]

# Rows the older release's own session replaces with a newer one of the same kind, because the session does what this
# version's did (tools/downgrade.lua): a release that knows the file passes the same building's door later (a row of the
# access file is the newest passage of a building, by its id and kind), and starts a trip of its own that waits in the
# road estimate's file in place of the one waiting before (the round trip below says the same of a trip waiting), and,
# with the save ledger, takes the span a marker file held for a journal or sightings file back out once that file is
# written whole (Game's mirrorsFor: the marker is for 2.3.x, which has no ledger; the failed save's own checks below still
# ask that the gap be shown). Each applies only to a release whose code has what makes such rows (the word given is
# looked for in its client code): a row this version wrote that is gone otherwise is still a row lost.
def _without(row, keys):
    return {k: v for k, v in row.items() if k not in keys}


def _newer_passage(row, new, old=()):
    """A row of the same building and kind that holds the rest of the row and a passage of its own (`u`, the way through,
    and `w`, the ways, each a non-empty string where the row had one), as Access.passed writes it."""
    def holds(r):
        if not (isinstance(r, dict) and r.get("id") == row.get("id") and r.get("t") == row.get("t")):
            return False
        for k in ("u", "w"):
            if k in row and not (isinstance(r.get(k), str) and r.get(k) != ""):
                return False
        at, was = r.get("at"), row.get("at")
        if isinstance(was, (int, float)) and not (isinstance(at, (int, float)) and at >= was):
            return False
        return covers(_without(row, ("u", "w")), r)
    return any(holds(r) for r in new)


def _own_waiting(row, new, old=()):
    """In place of a trip waiting, one waiting of the session's own (the driver names them "<tag>waiting"), the rest of the
    row held."""
    if row.get("t") != "pending":
        return False
    return any(isinstance(r, dict) and r.get("t") == "pending" and isinstance(r.get("trip"), str) and r["trip"].endswith("waiting")
               and r.get("trip") != row.get("trip") and covers(_without(row, ("trip",)), r) for r in new)


# Hypotheses.lua: six candidate intervals plus never and something else (SIZE), four phases a period, at most 32 periods.
HYPO_SIZE, HYPO_PHASES, HYPO_MAX_PERIODS = 8, 4, 32


def _num(v, lo=None, hi=None):
    if isinstance(v, bool) or not isinstance(v, (int, float)) or v != v or v in (float("inf"), float("-inf")):
        return False
    return (lo is None or v >= lo) and (hi is None or v <= hi)


def _proof_ok(text):
    """A proof as Revisit.lua's proofList reads it: JSON text of a list of [scope, whole count] pairs, every entry there (a
    null is one the Lua decoder would drop), nothing else in a pair. `{}`, an empty object, is the empty list in Lua."""
    try:
        value = json.loads(text)
    except (TypeError, ValueError):
        return False
    if value == {}:
        return True
    return isinstance(value, list) and all(
        isinstance(p, list) and len(p) == 2 and isinstance(p[0], str) and _num(p[1], 0, 1e12) and p[1] == int(p[1])
        for p in value)


def _mechanics_row(r):
    """Whether r is a whole mechanics row, by the checks Revisit.lua's Mechanics.accept makes: a string id, a proof and a
    weighed proof each none or a whole list of counts (_proof_ok), a whole count; a legacy row's eight shares in [0, 1] summing above 0; an expanded row's 2 to 32 periods, each
    positive and larger than the one before, a phase weight in [0, 1] for each of the four phases of each period, never and
    other in [0, 1], all of them summing to 1 within 1e-4."""
    if not isinstance(r, dict) or not isinstance(r.get("id"), str):
        return False
    for field in ("proof", "weighed"):
        if r.get(field) is not None and not (isinstance(r[field], str) and _proof_ok(r[field])):
            return False
    h = r.get("h")
    if not isinstance(h, dict) or not _num(h.get("n"), 0, 1e12) or h["n"] != int(h["n"]):
        return False
    if h.get("c") is None:
        w = h.get("w")
        return ((r["id"] == "unknown legacy" or r["id"].startswith("legacy/")) and isinstance(w, list) and len(w) == HYPO_SIZE
                and all(_num(x, 0, 1) for x in w) and sum(w) > 0)
    c, phase = h.get("c"), h.get("phase")
    if not isinstance(c, list) or not 2 <= len(c) <= HYPO_MAX_PERIODS or not all(_num(x, 1e-12, 1e12) for x in c):
        return False
    if any(c[i] <= c[i - 1] for i in range(1, len(c))):
        return False
    if not isinstance(phase, list) or len(phase) != len(c) * HYPO_PHASES or not all(_num(x, 0, 1) for x in phase):
        return False
    if not _num(h.get("never"), 0, 1) or not _num(h.get("other"), 0, 1):
        return False
    return abs(sum(phase) + h["never"] + h["other"] - 1) <= 1e-4


def _newer_mechanics(row, new, old=()):
    """A hypothesis this version wrote, rewritten by the release's own session after it weighed again: the same id with a
    count at least as large (the count only grows; Revisit's Mechanics rows), and a whole row (_mechanics_row) that keeps a
    proof where this version's had one: a row stripped of its periods, weights or proof is a row lost, not a newer one. Nor
    when the release set this row aside (an `unpaired/` row of its id that this version's file, `old`, did not hold): its row of
    the id is then one it started afresh."""
    h = row.get("h") if isinstance(row, dict) else None
    if not isinstance(h, dict) or not isinstance(h.get("n"), (int, float)) or row.get("id") is None:
        return False
    aside = "unpaired/" + str(row["id"])
    if any(isinstance(r, dict) and r.get("id") == aside for r in new) and not any(isinstance(r, dict) and r.get("id") == aside for r in old):
        return False
    return any(isinstance(r, dict) and r.get("id") == row["id"] and _mechanics_row(r) and r["h"]["n"] >= h["n"]
               and (row.get("proof") is None or isinstance(r.get("proof"), str)) for r in new)


def check_newer_mechanics(problems):
    """The excuse above, on rows planted by hand: an expanded row of two periods (24 and 48 hours, eight phase weights of 1/16,
    never and other 1/4 each: 8/16 + 1/2 = 1) rewritten with a larger count is excused; the same rewritten without its
    periods, weights and proof, with weights that sum to 0.9, or with its periods out of order is not."""
    ours = {"id": "?/s0/w0", "proof": "[]", "h": {"n": 1, "c": [24, 48], "phase": [1 / 16] * 8, "never": 0.25, "other": 0.25, "w": []}}
    newer = json.loads(json.dumps(ours))
    newer["h"]["n"] = 2
    stripped = {"id": "?/s0/w0", "h": {"n": 2}}
    short = json.loads(json.dumps(newer))
    short["h"]["never"] = 0.15
    unordered = json.loads(json.dumps(newer))
    unordered["h"]["c"] = [48, 24]
    aside = json.loads(json.dumps(ours))
    aside["id"] = "unpaired/" + ours["id"]
    found = []
    if _newer_mechanics(ours, [newer, aside], [ours]):
        found.append("a row the release set aside (unpaired/) and started afresh is excused")
    # This version's own set-aside row of the id, which the release keeps: not the release's doing.
    if not _newer_mechanics(ours, [newer, aside], [ours, aside]):
        found.append("a whole newer row is refused for an unpaired/ row this version wrote itself")
    if not _newer_mechanics(ours, [newer]):
        found.append("a whole row with a larger count is not excused")
    bad_proofs = []
    for text in ("[", "", "[null]", '[["?|mp",1],null]', '[["?|mp"]]', '[["?|mp",1.5]]', "{}x"):
        r = json.loads(json.dumps(newer))
        r["proof"] = text
        bad_proofs.append((f"whose proof is {text!r}", r))
    for what, r in [("stripped of its periods, weights and proof", stripped), ("whose weights sum to 0.9", short),
                    ("whose periods are out of order", unordered)] + bad_proofs:
        if _newer_mechanics(ours, [r]):
            found.append(f"a row {what} is excused")
    for f in found:
        problems.append("superseded mechanics check: " + f)
        print("PROBLEM superseded mechanics check: " + f)
    if not found:
        print("downgrade: superseded mechanics rows: a whole newer row excused, also beside a set-aside row this version wrote; one stripped, one not summing to 1, one out of order, one set aside and started afresh, seven with a proof that is not a whole list of counts refused")


SUPERSEDED_SAME = [
    (re.compile(r"/mechanics(\.new)?\.txt$"), b"Mechanics.rowsJob", _newer_mechanics,
     "the release's own session weighed the same hypothesis again: its whole row of that id, with a count at least as large, is the row"),
    (re.compile(r"/access(\.new)?\.txt$"), b"Access.passed", _newer_passage,
     "the release's own session passed the same building's door later: its newer passage, whole, is the row of that building"),
    (re.compile(r"/roadtravel(\.new)?\.txt$"), b"roadtravel", _own_waiting,
     "the release's own session left a trip of its own waiting in place of the one waiting before, the rest of the row held"),
    (re.compile(r"/(unsaved|otherslost)(\.new)?\.txt$"), b"mirrorsFor", lambda row, new, old=(): row.get("by") == "rounds",
     "the release has the save ledger and took its marker's span back out once the file it stood for was written whole"),
]

ROOT = pathlib.Path(__file__).resolve().parents[1]
CLIENT = "Contents/mods/KnoxAtlas/42/media/lua/client"
STORE = CLIENT + "/KnoxAtlas/Store.lua"
MODINFO = "Contents/mods/KnoxAtlas/42/mod.info"
HOME = "/home/player"  # the home folder of tools/downgrade.lua's stand-in getVersionDir


def git(*args, text=True):
    return subprocess.run(["git", *args], cwd=ROOT, capture_output=True, text=text, check=True).stdout


def show(commit, path):
    try:
        return git("show", f"{commit}:{path}")
    except subprocess.CalledProcessError:
        return None


def fmt(source):
    m = re.search(r"FORMAT = (\d+)", source or "")
    return int(m.group(1)) if m else None


def written(source, mp=False):
    """The format a world is written in: in multiplayer Store.FORMAT; in single player
    Store.FORMAT_SP where there is one (Store.formatWritten), else Store.FORMAT."""
    if mp:
        return fmt(source)
    m = re.search(r"FORMAT_SP = (\d+)", source or "")
    return int(m.group(1)) if m else fmt(source)


def modversion(text):
    m = re.search(r"^modversion=(\S+)", text or "", re.M)
    return m.group(1) if m else None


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


def releases():
    """This version's modversion, and the last commit of each release before it, newest first, as
    (commit, modversion): the commit just before mod.info's modversion changed (HEAD itself when the
    working tree's mod.info names a version HEAD does not)."""
    current = modversion((ROOT / MODINFO).read_text())
    out = []
    head = git("rev-parse", "HEAD").strip()
    if modversion(show(head, MODINFO)) != current:
        out.append((head, modversion(show(head, MODINFO))))
    for commit in git("log", "--format=%H", "-G", "modversion", "--", MODINFO).split():
        try:
            parent = git("rev-parse", commit + "^").strip()
        except subprocess.CalledProcessError:
            continue
        was = modversion(show(parent, MODINFO))
        if was and was != modversion(show(commit, MODINFO)):
            out.append((parent, was))
    return current, [r for r in out if r[1] != current]


def snapshot(zomboid):
    return {p.relative_to(zomboid).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(zomboid.rglob("*")) if p.is_file()}


def rows(zomboid):
    """Each file under Lua/ as its JSON rows (a line that is not JSON is kept as its text)."""
    out = {}
    for p in sorted((zomboid / "Lua").rglob("*.txt")):
        found = []
        for line in p.read_text(errors="replace").splitlines():
            if line and line != "#end":
                try:
                    found.append(json.loads(line))
                except ValueError:
                    found.append(line)
        out[p.relative_to(zomboid).as_posix()] = found
    return out


def covers(a, b):
    """Whether b still holds what a held: the same keys with what they held (fields may be added), the
    same text and flags, every element of a list (more may have been added), and a number where there
    was a number (counts and ages move on in a session)."""
    if isinstance(a, dict):
        return isinstance(b, dict) and all(k in b and covers(v, b[k]) for k, v in a.items())
    if isinstance(a, list):
        return isinstance(b, list) and all(any(covers(x, y) for y in b) for x in a)
    if isinstance(a, bool) or a is None:
        return a == b
    if isinstance(a, (int, float)):
        return isinstance(b, (int, float)) and not isinstance(b, bool)
    return a == b


def session(tree, zomboid, mode, mp=False):
    run = subprocess.run(["lua5.1", str(ROOT / "tools/downgrade.lua"), str(tree), str(zomboid), mode, "mp" if mp else "sp"], cwd=ROOT, capture_output=True, text=True)
    lines = run.stdout.splitlines()
    return run.returncode, lines, run.stderr.strip()


def excuse(found, known):
    excused = []
    for f in list(found):
        why = next((w for pattern, w in known if pattern.match(f)), None)
        if why:
            found.remove(f)
            excused.append(f"{f[:160]}: known, {why}")
    return excused


def report(name, files, verdict, found, excused, told, problems):
    print(f"downgrade {name}: {files} files written by this version; {verdict}")
    if told:
        print("    told the player:", ", ".join(told))
    for f in excused:
        print("   ", f)
    for f in found:
        print("  ", f)
        problems.append(f"{name}: {f}")


def judge(name, zomboid, before, code, lines, err, problems, known=(), said=()):
    """A tree that must leave the files alone: read-only, nothing opened for writing, every byte kept."""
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
    excused = excuse(found, known)
    if found:
        verdict = f"{len(found)} problem(s)"
    elif excused:
        verdict = f"every byte kept, read-only, the player told; {len(excused)} known finding(s) of that release, below"
    else:
        verdict = "every byte kept, nothing opened for writing, read-only, the player told"
    report(name, files, verdict, found, excused, [t for t in told if t != "readOnly"], problems)


def judge_same(name, zomboid, before, kept, now, code, lines, err, problems, known=(), release=b""):
    """`release` is the older release's client code (a tar of it), for the rows it supersedes (SUPERSEDED_SAME)."""
    """A tree of the same format: it writes, and must keep every row this version wrote."""
    after = rows(zomboid)
    told = [l.split(" ", 1)[1] for l in lines if l.startswith("TOLD ")]
    found, knownlost = [], []
    if code != 0:
        found.append(f"the session failed: {err.splitlines()[-1] if err else code}")
    if "LOADED true" not in lines:
        found.append("loading did not finish")
    if "READONLY false" not in lines:
        found.append("the store was read-only over files of its own format")
    for path in sorted(set(before) - set(snapshot(zomboid))):
        found.append(f"{path} is gone")
    for path in sorted(after):
        if ".damaged" in path:
            found.append(f"{path} was added: rows this version wrote were set aside as unreadable")
    count = 0
    for path, old in kept.items():
        new = after.get(path, [])
        ignored = next((keys for pattern, keys in IGNORE_SAME if pattern.search(path)), ())
        for row in old:
            count += 1
            if ignored and isinstance(row, dict):
                dropped = [k for k in ignored if k in row and not any(isinstance(r, dict) and k in r for r in new)]
                if dropped:
                    row = {k: v for k, v in row.items() if k not in dropped}
                    note = f"{path}: the release rewrote the row without {', '.join(dropped)}, which it does not know; the rest of the row is there"
                    if note not in knownlost:
                        knownlost.append(note)
            if not any(covers(row, r) for r in new):
                superseded = next((why for pattern, word, test, why in SUPERSEDED_SAME
                                   if word in release and pattern.search(path) and isinstance(row, dict) and test(row, new, old)), None)
                if superseded:
                    note = f"{path}: {superseded}"
                    if note not in knownlost:
                        knownlost.append(note)
                else:
                    found.append(f"{path}: a row this version wrote is not there: {json.dumps(row, sort_keys=True)}")
        if re.search(r"/world(\.new)?\.txt$", path):
            was = [r.get("format") for r in old if isinstance(r, dict)]
            is_ = [r.get("format") for r in new if isinstance(r, dict)]
            if is_ and was and (is_[0] or 0) < (was[0] or 0):
                found.append(f"{path}: the format went down from {was[0]} to {is_[0]}")
    files = sum(1 for p in before if p.startswith("Lua/"))
    excused = excuse(found, known) + [f"known, {n}" for n in knownlost]
    if found:
        verdict = f"{len(found)} problem(s)"
    else:
        superseded = sum(1 for n in knownlost if "the release's own session" in n or "took its marker's span" in n)
        verdict = (f"all {count} rows still there or superseded by the release's own newer ones (said below)" if superseded
                   else f"all {count} rows still there") + f" (numbers moved on and fields added only), nothing set aside, format {now} kept"
        if excused:
            verdict += f"; {len(excused)} known finding(s) of that release, below"
    report(name, files, verdict, found, excused, told, problems)


def extract(commit, scratch):
    folder = scratch / commit[:12]
    if not folder.exists():
        tar = tarfile.open(fileobj=io.BytesIO(git("archive", "--format=tar", commit, CLIENT, text=False)))
        tar.extractall(folder, filter="data")
    return folder / CLIENT


def write(zomboid, mp, problems, mode="write"):
    """This version's session ("fail": with the journal and the sightings files taking nothing); the folder it
    left, or None when it failed."""
    zomboid.mkdir()
    code, lines, err = session(ROOT / CLIENT, zomboid, mode, mp)
    mode = ("failed save, " if mode == "fail" else "") + ("multiplayer" if mp else "single player")
    if code != 0 or "SAVED" not in lines:
        problems.append(f"this version's {mode} session failed: {err}")
        print(f"this version's {mode} session failed:", err)
        return None
    want = written((ROOT / STORE).read_text(), mp)
    stamped = list((zomboid / "Lua/KnoxAtlas").glob("*/world.txt"))
    if not stamped or f'"format":{want}' not in stamped[0].read_text():
        problems.append(f"this version did not stamp format {want} in a {mode} world")
        print(f"this version did not stamp format {want} in world.txt ({mode})")
        return None
    for p in sorted((zomboid / "Lua").rglob("*")):
        if p.is_file() and HOME in p.read_text(errors="replace"):
            problems.append(f"this version wrote the home folder into {p.relative_to(zomboid)} ({mode})")
            print(f"downgrade: this version wrote the home folder into {p.relative_to(zomboid)} ({mode})")
    return zomboid


def over(written_dir, zomboid):
    if zomboid.exists():
        shutil.rmtree(zomboid)
    shutil.copytree(written_dir, zomboid)


TRAVEL_OLD = ("eta", "pending", "cover")


def round_trip(name, zomboid, mode, problems):
    """2.4.0 -> an older release -> 2.4.0: this version reads what the older one left (it wrote its own estimate rows
    into travel.txt, and left the road estimate's file alone). The older release's rows of the estimate must come back
    exactly as it wrote them (never converted, never turned into a sample), the road estimate's rows must still be there,
    the road pace, whose key the older release dropped, must be seeded again, and a trip waiting in the road estimate's file
    (which the older release may have driven part of) must end as no sample."""
    mid = rows(zomboid)
    code, lines, err = session(ROOT / CLIENT, zomboid, "reread", mode)
    after = rows(zomboid)
    found = []
    if code != 0 or "LOADED true" not in lines:
        found.append(f"the session failed: {err.splitlines()[-1] if err else code}")
    travel = [p for p in mid if re.search(r"/travel\.txt$", p)]
    road = [p for p in mid if re.search(r"/roadtravel\.txt$", p)]
    if not travel or not road:
        found.append("the session left no travel.txt or no roadtravel.txt (trips were not timed)")
    for path in travel:
        was = [r for r in mid[path] if isinstance(r, dict) and r.get("t") in TRAVEL_OLD]
        now = [r for r in after.get(path, []) if isinstance(r, dict) and r.get("t") in TRAVEL_OLD]
        if not was:
            found.append(f"{path}: the older release wrote no row of the estimate (nothing to round-trip)")
        # Written by the older release, read and written back by this one: the same rows (this version adds none to this file).
        key = lambda r: json.dumps(r, sort_keys=True)
        if sorted(map(key, was)) != sorted(map(key, now)):
            found.append(f"{path}: the older release's rows of the estimate did not come back as they were: {sorted(map(key, was))} -> {sorted(map(key, now))}")
    for path in road:
        for row in mid[path]:
            # (A trip waiting is replaced by the one this version's session then starts: not a loss.)
            if isinstance(row, dict) and row.get("t") == "pending":
                continue
            if not any(covers(row, r) for r in after.get(path, [])):
                found.append(f"{path}: a row of the road estimate is not there after the round trip: {json.dumps(row, sort_keys=True)}")
    if "PACE 1" not in lines:
        found.append("the road pace was not seeded again, with all of the prior's share, after the older release dropped its key")
    # A trip waiting in the road estimate's file from before the downgrade: the older release may have driven some of it, which
    # this version never saw, so it cannot be known to be whole. It is read as one that ends as no sample, and the file marked to be written again ("PENDING true true").
    waiting = [r for p in road for r in mid[p] if isinstance(r, dict) and r.get("t") == "pending"]
    if not waiting:
        found.append("no trip was waiting in the road estimate's file to round-trip")
    elif "PENDING true true" not in lines:
        found.append("a trip waiting from before the downgrade is not marked as no sample, and could become one")
    back = name.replace("to ", "round trip through ", 1)
    if found:
        for f in found:
            print("  ", f)
            problems.append(f"{back}: {f}")
    else:
        print(f"    {back}: its own rows of the estimate came back as written, the road estimate's rows kept, the road pace seeded again, the trip waiting marked as no sample")


def main():
    problems = []
    check_newer_mechanics(problems)
    old, was, now = older()
    if not old:
        print("downgrade: no commit before the current Store.FORMAT in the git history (a shallow clone?); not tested")
        return 1
    current, past = releases()
    store = (ROOT / STORE).read_text()
    # The previous release, and the last release before the current Store.FORMAT (the same one when
    # the previous release had an older format).
    picked = []
    if past:
        picked.append(("previous release", past[0]))
    before_format = next((r for r in past if (fmt(show(r[0], STORE)) or 0) < fmt(store)), None)
    if before_format and before_format not in [p[1] for p in picked]:
        picked.append((f"last release before format {fmt(store)}", before_format))
    if not before_format:
        print(f"downgrade: no release before format {fmt(store)} in the git history (a shallow clone?); not tested")
        problems.append("no release before the current format")
    # And the last release without the save ledger (2.3.1): the one that reads the marker files alone, for whom the failed
    # save's span must be in those files and end where the memory was written.
    ledgerless = next((r for r in past if b"mirrorsFor" not in git("archive", "--format=tar", r[0], CLIENT, text=False)), None)
    if ledgerless and ledgerless not in [p[1] for p in picked]:
        picked.append(("last release without the save ledger", ledgerless))
    with tempfile.TemporaryDirectory() as scratch:
        scratch = pathlib.Path(scratch)
        sp = write(scratch / "sp-written", False, problems)
        mp = write(scratch / "mp-written", True, problems)
        if not sp or not mp:
            return 1
        zomboid = scratch / "zomboid"

        # The commit before the single-player format, over single-player files.
        over(sp, zomboid)
        before = snapshot(zomboid)
        code, lines, err = session(extract(old, scratch), zomboid, "reread")
        judge(f"to {old[:10]} (format {was}) from format {now}", zomboid, before, code, lines, err, problems, KNOWN_OLD)

        # The releases, over single-player and multiplayer files.
        for why, (commit, version) in picked:
            tree = extract(commit, scratch)
            theirs = show(commit, STORE)
            for files, mode in ((sp, False), (mp, True)):
                ours, their = written(store, mode), written(theirs, mode)
                over(files, zomboid)
                before, kept = snapshot(zomboid), rows(zomboid)
                code, lines, err = session(tree, zomboid, "reread", mode)
                name = f"to {version} ({why}, {commit[:10]}, format {their}) from a {'multiplayer' if mode else 'single player'} world of format {ours}"
                if their < ours:
                    judge(name, zomboid, before, code, lines, err, problems, KNOWN_OLD)
                else:
                    source = git("archive", "--format=tar", commit, CLIENT, text=False)
                    judge_same(name, zomboid, before, kept, ours, code, lines, err, problems, KNOWN_SAME, source)
                    # The round trip is of a release from before the road estimate (2.4.0 added it): one that has it keeps
                    # the road pace's key and the trip waiting as this version does, so there is no migration to go through.
                    if b"roadtravel" in source:
                        print(f"    {name.replace('to ', 'round trip through ', 1)}: not run, the release has the road estimate itself")
                    else:
                        round_trip(name, zomboid, mode, problems)

        # A save in which the journal and the sightings files could not be written, so the container memory is on disk
        # newer than them, over a release that reads the marker files (2.3.1 has them): it knows nothing of the ledger,
        # so the span must be in the files it reads, or it would take the journal and sightings as whole.
        for why, (commit, version) in picked:
            theirs = show(commit, STORE)
            source = git("archive", "--format=tar", commit, CLIENT, text=False)
            if b"otherslost" not in source:
                continue
            tree = extract(commit, scratch)
            for mode in (False, True):
                failed = write(scratch / (("mp-failed-" if mode else "sp-failed-") + commit[:12]), mode, problems, "fail")
                if not failed:
                    return 1
                over(failed, zomboid)
                before, kept = snapshot(zomboid), rows(zomboid)
                code, lines, err = session(tree, zomboid, "reread", mode)
                name = f"to {version} ({why}, {commit[:10]}) from a failed save in a {'multiplayer' if mode else 'single player'} world"
                judge_same(name, zomboid, before, kept, written(store, mode), code, lines, err, problems, KNOWN_SAME, source)
                found = []
                if not any(l.startswith("JOURNALGAPS ") and int(l.split()[1]) >= 1 for l in lines):
                    found.append("it shows no gap in the journal for the entries that were not saved")
                if mode and "OTHERSNEAR lost" not in lines:
                    found.append("it does not take another player near a container, in the span the sightings were not saved for, as not known")
                if mode:
                    after = rows(zomboid)
                    if not any(isinstance(r, dict) and r.get("t") == "gaps" for p, rs in after.items() if re.search(r"/others\.txt$", p) for r in rs):
                        found.append("it did not write the span into the sightings it saved")
                for f in found:
                    print("  ", f)
                    problems.append(f"{name}: {f}")
                if not found:
                    print(f"    and it shows the gap in the journal{' and takes a pair in the sightings span as not known' if mode else ''}")
                # And back: this version over what the older one then left (it wrote its own files whole and rewrote
                # world.txt without the field that says there was a ledger). The span it was handed ends where the
                # memory was written (hour 201), not at the load (230): what it did meanwhile is whole.
                code, lines, err = session(ROOT / CLIENT, zomboid, "reread", mode)
                back = f"back to this version from {version}, after the failed save in a {'multiplayer' if mode else 'single player'} world"
                ends = [float(l.split()[1]) for l in lines if l.startswith("JOURNALGAPEND ")]
                again = []
                if code != 0 or "LOADED true" not in lines:
                    again.append(f"the session failed: {err.splitlines()[-1] if err else code}")
                # A release with the save ledger (2.4.0 on) keeps the world's ledger as this version does, so the span is said as
                # this version says it of its own failed save: to the load (checked: this version over its own failed save,
                # then again, ends at hour 230 both times). The end at 201 is asked of a release without the ledger only.
                ledger = b"mirrorsFor" in source
                if not ends:
                    again.append("the span of the failed save is not said at all")
                elif not ledger and max(ends) > 201.0001:
                    again.append(f"the span of the failed save runs on to hour {max(ends)}, over what the older version wrote whole")
                elif ledger and abs(max(ends) - 230) > 0.0001:
                    again.append(f"the span of the failed save ends at hour {max(ends)}, not at the load (230) as this version says it of its own")
                for f in again:
                    print("  ", f)
                    problems.append(f"{back}: {f}")
                if not again:
                    print(f"    {back}: the span ends at hour {max(ends):g}" + (" (a release with the save ledger: as this version says it)" if ledger else ""))

        # This version meeting a later one's files: world.txt (both copies) one format newer than
        # any this version writes (Store.FORMAT + 1; FORMAT_SP may be older than FORMAT).
        newer = fmt(store) + 1
        over(sp, zomboid)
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
