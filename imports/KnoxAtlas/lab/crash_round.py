#!/usr/bin/env python3
"""Lab-only. A game killed in the middle of a save round's container-memory write (SYS-07), by its exact PID.

  lab/crash_round.py --root DIR [--cells 30]

Run it in a lab world where lab/fill_cells.lua has been run and a save round has written it whole (the ledger, rounds.txt in the
world's folder under cache/Lua/KnoxAtlas, says memory N and whole N). It fills the 82 cells again with every count changed and begins
a save round in the same call (FILL_SHIFT, FILL_ROUND of fill_cells.lua), watches the modification time of the 82 cell files, and
kills the lab's own game process (the PID in the lab's state file; never a pattern) the moment --cells of them have been rewritten.
Then `tools/lab.py --root DIR stop` and `start --continue-save` show what a load makes of it. Prints the ledger before and after.
"""
import argparse, glob, os, pathlib, signal, sys, time

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / "tools"))
from lab import Lab  # noqa: E402

REPO = pathlib.Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", required=True)
    parser.add_argument("--cells", type=int, default=30)
    args = parser.parse_args()
    lab = Lab(args.root)
    pid = lab.state["java"]
    folders = [f for f in glob.glob(str(lab.root / "cache/Lua/KnoxAtlas/*")) if os.path.exists(f + "/rounds.txt")]
    if len(folders) != 1:
        sys.exit("expected one world folder with a ledger, found %d" % len(folders))
    folder = folders[0]
    cells = sorted(p for p in glob.glob(folder + "/seen-*.txt") if not p.endswith(".new.txt"))
    if not cells:
        sys.exit("no cell files: run lab/fill_cells.lua and let a save round write them first")
    before = {p: os.stat(p).st_mtime_ns for p in cells}
    ledger = lambda: open(folder + "/rounds.txt").read().split("\n")[0]
    print("game pid", pid, "cells on disk", len(cells), "\nledger before:", ledger(), flush=True)
    code = "FILL_SHIFT = 1\nFILL_ROUND = true\n" + (REPO / "lab/fill_cells.lua").read_text()
    print("fill:", lab.run_lua(code, 60), flush=True)
    began = time.time()
    changed = 0
    while time.time() - began < 60:
        changed = sum(1 for p in cells if os.stat(p).st_mtime_ns != before[p])
        if changed >= args.cells:
            os.kill(pid, signal.SIGKILL)
            print("killed pid %d %.3f s after the round began, %d of %d cells rewritten" % (pid, time.time() - began, changed, len(cells)), flush=True)
            break
        time.sleep(0.002)
    else:
        sys.exit("no kill: %d cells rewritten in 60 s" % changed)
    time.sleep(1)
    print("ledger after:", ledger())
    print("cells with a changed file after the kill:", sum(1 for p in cells if os.stat(p).st_mtime_ns != before[p]))


if __name__ == "__main__":
    main()
