#!/usr/bin/env python3
"""Runs lab/oracle.lua in the running lab game and checks the files too (REL-03). Developer-only.

  lab/oracle_run.py --root DIR [--radius 30]

The truth is read inside the game (lab/oracle.lua); this driver only hands it the names of the mod's
modules, hashes the mod's saved files before and after (the oracle writes nothing, so they must be the same),
and prints what the oracle says. Exit status is 1 on any failure.
"""
import argparse, hashlib, pathlib, subprocess, sys

REPO = pathlib.Path(__file__).resolve().parents[1]
CLIENT = REPO / "Contents/mods/KnoxAtlas/42/media/lua/client"


def modules():
    return sorted("KnoxAtlas/" + str(p.relative_to(CLIENT / "KnoxAtlas"))[:-4] for p in (CLIENT / "KnoxAtlas").rglob("*.lua"))


def hashes(folder):
    out = {}
    if folder.exists():
        for p in sorted(folder.rglob("*")):
            if p.is_file():
                out[str(p.relative_to(folder))] = hashlib.sha256(p.read_bytes()).hexdigest()
    return out


def rounds(folder):
    """The ledger's text (rounds.txt in the world's folder), which changes whenever the mod runs a save round."""
    found = sorted(folder.glob("*/rounds.txt")) if folder.exists() else []
    return found[0].read_text() if found else None


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", required=True)
    parser.add_argument("--radius", type=int, default=30)
    args = parser.parse_args()
    root = pathlib.Path(args.root).resolve()
    saved = root / "cache/Lua/KnoxAtlas"
    names = "{" + ",".join('"%s"' % n for n in modules()) + "}"
    script = f"ORACLE_RADIUS={args.radius}\nORACLE_MODULES={names}\n" + (REPO / "lab/oracle.lua").read_text()
    # The mod writes its own files in save rounds (rounds.txt says which), now and then and not because of the oracle: a
    # comparison is made only over a call in which no round ran, and tried again (up to 4 times) when one did.
    for attempt in range(1, 5):
        before, round_before = hashes(saved), rounds(saved)
        result = subprocess.run([sys.executable, str(REPO / "tools/lab.py"), "--root", str(root), "lua", "-", "--timeout", "600"], input=script, capture_output=True, text=True)
        after, round_after = hashes(saved), rounds(saved)
        if round_before == round_after:
            break
    print(result.stdout.strip() or result.stderr.strip())
    changed = sorted(k for k in set(before) | set(after) if before.get(k) != after.get(k))
    valid = round_before == round_after
    print(f"files: the mod's saved files ({len(before)}) hashed before and after (attempt {attempt}, " +
          ("no save round ran during the call): " + ("the same" if not changed else "CHANGED " + ", ".join(changed[:8])) if valid else "a save round ran every time: not compared)"))
    ok = result.returncode == 0 and "ORACLE PASS" in result.stdout and valid and not changed
    print("PASS" if ok else "FAIL")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
