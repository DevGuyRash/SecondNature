#!/usr/bin/env python3
"""Runs lab/explore.lua for several seeds in the running lab game and turns each failure into a regression (REL-04).
Developer-only.

  lab/explore_run.py --root DIR [--seeds 1-6] [--steps 300] [--timeout 300]

A seed that fails is shortened by the explorer (it drops actions while the failure remains) and written to
lab/regressions/explore_seed<N>.lua: the action list with the explorer, ready to run on its own,

  tools/lab.py --root DIR lua - < lab/regressions/explore_seed<N>.lua

which this driver runs once more to say whether the failure came back. Exit status is 1 when any seed failed or
a regression did not reproduce. A seed that has to be given up for time is said, not counted as passed.
"""
import argparse, pathlib, re, subprocess, sys, time

REPO = pathlib.Path(__file__).resolve().parents[1]
LAB = REPO / "tools/lab.py"
REGRESSIONS = REPO / "lab/regressions"


# Defects planted in the running game to show that the explorer finds one, shortens it and writes a regression that
# runs again (`--plant NAME`, a self-test of the explorer: the mod is not touched, only its module table in the game,
# and the run puts it back at its end).
PLANTS = {
    "watch-count": ("PLANT_WATCH_REMOVE = PLANT_WATCH_REMOVE or require('KnoxAtlas/Watched').remove; local W = require('KnoxAtlas/Watched'); "
                    "W.remove = function(id) local r = PLANT_WATCH_REMOVE(id) if r then W.count = W.count + 1 end return r end return 1",
                    "local W = require('KnoxAtlas/Watched'); if PLANT_WATCH_REMOVE then W.remove = PLANT_WATCH_REMOVE end return 1"),
}


def lab_lua(root, script, timeout):
    result = subprocess.run([sys.executable, str(LAB), "--root", str(root), "lua", "-", "--timeout", str(timeout)], input=script, capture_output=True, text=True, timeout=timeout + 30)
    return (result.stdout + result.stderr).strip()


def seeds(text):
    out = []
    for part in text.split(","):
        if "-" in part:
            a, b = part.split("-")
            out.extend(range(int(a), int(b) + 1))
        else:
            out.append(int(part))
    return out


def selftest():
    """The driver with a stand-in game: a failure is written as a regression that holds the action list and the explorer,
    a pass writes nothing, and the run fails when anything failed."""
    import tempfile
    global REGRESSIONS, lab_lua
    answers = []
    saved = (REGRESSIONS, lab_lua)
    with tempfile.TemporaryDirectory() as tmp:
        REGRESSIONS = pathlib.Path(tmp) / "regressions"
        lab_lua = lambda root, script, timeout: answers.pop(0)
        fail = 'FAIL seed=5 step=9: a problem\nactions: 1 of 9 (shortened in 3 tries)\nREPLAY:\nEXPLORE_REPLAY = {\n    {"watch remove", 11},\n}'
        try:
            answers[:] = ["ok seed=4 steps=3", fail, "FAIL replay step=1: a problem", "ok seed=6 steps=3"]
            sys.argv = ["explore_run.py", "--root", "x", "--seeds", "4-6"]
            code = None
            try:
                main()
            except SystemExit as e:
                code = e.code
            written = sorted(p.name for p in REGRESSIONS.glob("*.lua"))
            text = (REGRESSIONS / "explore_seed5.lua").read_text()
            assert written == ["explore_seed5.lua"], written
            assert text.startswith("-- A regression found by lab/explore.lua (seed 5, step 9): a problem"), text[:80]
            assert 'EXPLORE_REPLAY = {\n    {"watch remove", 11},\n}' in text and "local seed = EXPLORE_SEED" in text
            assert code == 1, code
        finally:
            REGRESSIONS, lab_lua = saved
    print("explore_run self-test: a failure becomes a regression file with its actions and the explorer, a pass writes none, the run fails")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", required=True)
    parser.add_argument("--seeds", default="1-6")
    parser.add_argument("--steps", type=int, default=300)
    parser.add_argument("--timeout", type=int, default=300)
    parser.add_argument("--plant", choices=sorted(PLANTS), help="plant a defect first (a self-test of the explorer); put back at the end")
    args = parser.parse_args()
    if args.plant:
        lab_lua(args.root, PLANTS[args.plant][0], 60)
    explorer = (REPO / "lab/explore.lua").read_text()
    failed = 0
    for seed in seeds(args.seeds):
        began = time.time()
        try:
            out = lab_lua(args.root, f"EXPLORE_SEED={seed}\nEXPLORE_STEPS={args.steps}\nEXPLORE_REPLAY=nil\n" + explorer, args.timeout)
        except subprocess.TimeoutExpired:
            print(f"seed {seed}: given up after {args.timeout} s (not counted as passed)")
            failed += 1
            continue
        first = out.splitlines()[0] if out else "(no answer)"
        print(f"seed {seed} ({time.time() - began:.0f} s): {first}")
        if not first.startswith("ok"):
            failed += 1
        if "REPLAY:" in out:
            replay = out.split("REPLAY:\n", 1)[1]
            problem = re.match(r"FAIL seed=\d+ step=(\d+): (.*)", first)
            REGRESSIONS.mkdir(exist_ok=True)
            path = REGRESSIONS / f"explore_seed{seed}.lua"
            header = (f"-- A regression found by lab/explore.lua (seed {seed}, step {problem.group(1) if problem else '?'}): {problem.group(2) if problem else first}\n"
                      f"-- The actions that reproduce it, shortened. Run: tools/lab.py --root <lab> lua - < lab/regressions/{path.name}\n")
            path.write_text(header + replay.strip() + "\n\n" + explorer)
            again = lab_lua(args.root, path.read_text(), args.timeout)
            print(f"  written to {path}; run again: {again.splitlines()[0] if again else '(no answer)'}")
            if not again.startswith("FAIL replay"):
                failed += 1
    if args.plant:
        lab_lua(args.root, PLANTS[args.plant][1], 60)
    print("PASS" if not failed else f"{failed} seed(s) failed or not reproduced")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    if sys.argv[1:] == ["--selftest"]:
        selftest()
    else:
        main()
