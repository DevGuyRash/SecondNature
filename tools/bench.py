#!/usr/bin/env python3
"""Paired benchmarks of the Map module's main jobs on two commits.

  python3 tools/bench.py BEFORE AFTER [--scale 0.5] [--only JOB] [--runs 3] [--keep]
  python3 tools/bench.py --selftest

BEFORE and AFTER are git refs (a branch, a tag, a commit) or "." for the working tree as it is. Each ref is
checked out into a temporary worktree (removed at the end; --keep leaves them), tools/bench.lua of the
*working tree* is copied into it, so the same measurement runs on both, and it runs there with plain
lua5.1. The report is one row a job and metric with the two figures and the change:

  instructions  Lua VM instructions (deterministic: the same on every machine and run)
  alloc_bytes   bytes allocated, with the collector stopped (deterministic for a seeded job)
  disk_bytes    bytes handed to the file writer; disk_files the files opened for writing
  busiest_step  the most instructions in one call of the job's step (the frame-tail guard)
  ms            wall clock, the smallest of --runs runs: a guide only, it moves with the machine

A job a commit cannot run (a module or call it does not have) is "n/a" there and is not compared. Instructions,
allocation, disk and the busiest step are paired as they are; only `ms` is noisy. This measures plain Lua 5.1 on
stand-in data. A commit without the Map module (or the core suites' tests/core/support.lua the bench stands on) has every job "n/a".
"""
import argparse, pathlib, shutil, subprocess, sys, tempfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
METRICS = ["instructions", "alloc_bytes", "disk_bytes", "disk_files", "busiest_step", "ms"]


def parse(text):
    """{job: {metric: number} or None for n/a} from the output of tools/bench.lua."""
    out = {}
    for line in text.splitlines():
        cells = line.split("\t")
        if len(cells) < 2 or cells[0] == "job":
            continue
        if cells[1] == "n/a":
            out[cells[0]] = None
            continue
        if len(cells) != 1 + len(METRICS):
            raise ValueError("a line of the bench that is not a job: " + line)
        out[cells[0]] = dict(zip(METRICS, (float(c) for c in cells[1:])))
    return out


def change(before, after):
    if before == after:
        return "0%"
    if before == 0:
        return "new"
    return f"{(after - before) / before * 100:+.1f}%"


def compare(a, b, quiet_ms=False):
    """Rows of (job, metric, before, after, change) for every job both ran."""
    rows = []
    for job in a:
        if a.get(job) is None or b.get(job) is None:
            rows.append((job, "n/a", "n/a" if a.get(job) is None else "ran", "n/a" if b.get(job) is None else "ran", ""))
            continue
        for metric in METRICS:
            rows.append((job, metric, a[job][metric], b[job][metric], change(a[job][metric], b[job][metric])))
    return rows


def show(rows, names):
    width = max(len(r[0]) for r in rows) if rows else 10
    print(f"{'job':<{width}}  {'metric':<13}  {names[0]:>14}  {names[1]:>14}  change")
    last = None
    for job, metric, x, y, delta in rows:
        fmt = (lambda v: f"{v:,.1f}" if metric == "ms" else f"{v:,.0f}") if not isinstance(x, str) else str
        print(f"{job if job != last else '':<{width}}  {metric:<13}  {fmt(x):>14}  {fmt(y):>14}  {delta}")
        last = job


def git(*args, cwd=ROOT):
    return subprocess.run(["git", *args], cwd=cwd, capture_output=True, text=True, check=True).stdout.strip()


def run_bench(tree, scale, only, runs):
    """The bench in `tree`, `runs` times: the figures of the first run (they do not vary) with the smallest ms of each job."""
    best = None
    for _ in range(runs):
        command = ["lua5.1", "tools/bench.lua", "--scale", str(scale)] + (["--only", only] if only else [])
        result = subprocess.run(command, cwd=tree, capture_output=True, text=True)
        if result.returncode:
            raise SystemExit(f"the bench failed in {tree}:\n{result.stdout}{result.stderr}")
        one = parse(result.stdout)
        if best is None:
            best = one
        else:
            for job, figures in one.items():
                if figures and best.get(job):
                    best[job]["ms"] = min(best[job]["ms"], figures["ms"])
    return best


def measure(ref, scratch, name, scale, only, runs, keep):
    if ref == ".":
        return run_bench(ROOT, scale, only, runs)
    tree = scratch / name
    git("worktree", "add", "--detach", str(tree), ref)
    try:
        (tree / "tools").mkdir(exist_ok=True)
        shutil.copy(ROOT / "tools/bench.lua", tree / "tools/bench.lua")
        return run_bench(tree, scale, only, runs)
    finally:
        if not keep:
            git("worktree", "remove", "--force", str(tree))


def selftest():
    sample_a = "job\tinstructions\talloc_bytes\tdisk_bytes\tdisk_files\tbusiest_step\tms\nx\t1000\t2000\t0\t0\t50\t1.0\ny\tn/a\tno such call\n"
    sample_b = "x\t1500\t1000\t300\t2\t50\t2.0\ny\t10\t10\t10\t1\t10\t1.0\n"
    a, b = parse(sample_a), parse(sample_b)
    assert a["y"] is None and a["x"]["instructions"] == 1000.0
    rows = {(r[0], r[1]): r for r in compare(a, b)}
    # By hand: 1000 -> 1500 is +50.0%, 2000 -> 1000 is -50.0%, 0 -> 300 is new, equal is 0%, y is not compared.
    assert rows[("x", "instructions")][4] == "+50.0%", rows[("x", "instructions")]
    assert rows[("x", "alloc_bytes")][4] == "-50.0%"
    assert rows[("x", "disk_bytes")][4] == "new"
    assert rows[("x", "busiest_step")][4] == "0%"
    assert rows[("y", "n/a")][2:4] == ("n/a", "ran")
    try:
        parse("x\t1\t2\n")
    except ValueError:
        pass
    else:
        raise AssertionError("a short line must be refused")
    # The bench itself, at a small scale, in this tree: every job has a line of figures, and two runs agree on all but ms.
    runs = [subprocess.run(["lua5.1", "tools/bench.lua", "--scale", "0.02"], cwd=ROOT, capture_output=True, text=True) for _ in range(2)]
    for r in runs:
        assert r.returncode == 0, r.stdout + r.stderr
    one, two = parse(runs[0].stdout), parse(runs[1].stdout)
    assert len(one) >= 10 and all(v is not None for v in one.values()), "a job of the bench cannot run here: " + str([k for k, v in one.items() if v is None])
    for job in one:
        for metric in METRICS[:-1]:
            assert one[job][metric] == two[job][metric], f"{job} {metric} differs between two runs: {one[job][metric]} and {two[job][metric]}"
    assert one["memory.save"]["disk_bytes"] > 0 and one["store.write"]["disk_bytes"] > 0 and one["store.read"]["disk_bytes"] == 0
    # A comparison of the tree with itself changes nothing.
    assert all(r[4] in ("0%", "") for r in compare(one, two) if r[1] != "ms")
    print(f"bench: {len(one)} jobs run, two runs agree on every figure but the clock; a comparison, a new figure and an n/a worked out by hand")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("before", nargs="?")
    parser.add_argument("after", nargs="?")
    parser.add_argument("--scale", type=float, default=1.0)
    parser.add_argument("--only")
    parser.add_argument("--runs", type=int, default=3)
    parser.add_argument("--keep", action="store_true", help="leave the temporary worktrees where they are")
    parser.add_argument("--selftest", action="store_true")
    args = parser.parse_args()
    if args.selftest:
        selftest()
        return
    if not args.before or not args.after:
        parser.error("two refs are needed (or . for the working tree)")
    scratch = pathlib.Path(tempfile.mkdtemp(prefix="secondnature-bench-"))
    try:
        a = measure(args.before, scratch, "before", args.scale, args.only, args.runs, args.keep)
        b = measure(args.after, scratch, "after", args.scale, args.only, args.runs, args.keep)
    finally:
        if not args.keep:
            shutil.rmtree(scratch, ignore_errors=True)
    for job in b:
        a.setdefault(job, None)
    show(compare(a, b), (args.before[:14], args.after[:14]))


if __name__ == "__main__":
    main()
