#!/usr/bin/env python3
"""Check production exploration coverage against exact rational segment intervals."""

import argparse
from fractions import Fraction
import json
import math
from pathlib import Path
import random
import resource
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[2]


def cells(points):
    a, b = (tuple(Fraction(value) for value in point) for point in points)
    times = {Fraction(0), Fraction(1)}
    for first, last in zip(a, b):
        if first != last:
            for boundary in range(math.floor(min(first, last) / 32) + 1, math.floor(max(first, last) / 32) + 1):
                time = (boundary * 32 - first) / (last - first)
                if 0 < time < 1:
                    times.add(time)
    ordered = sorted(times)
    samples = [Fraction(0), Fraction(1)]
    samples.extend((low + high) / 2 for low, high in zip(ordered, ordered[1:]))
    return sorted({tuple(math.floor((first + (last - first) * time) / 32) for first, last in zip(a, b)) for time in samples})


def cases():
    rng = random.Random(1192042)
    result = []
    for _ in range(300):
        origin = tuple(rng.randrange(-280000, 280001) * 32 for _ in range(2))
        result.append(tuple(tuple(float(base + Fraction(rng.randrange(-2048, 2049), 2 ** rng.randrange(7)))
                                 for base in origin) for _ in range(2)))
    for _ in range(200):
        x, y = (rng.randrange(-280000, 280001) * 32 for _ in range(2))
        span = rng.randrange(1, 21) * 32
        for sign in (-1, 1):
            for direction in (-math.inf, math.inf):
                result.append(((float(x + span), math.nextafter(float(y + sign * span), direction)),
                               (float(x - span), float(y - sign * span))))
    result.append(((1280.0, 1279 + 2 ** -42), (0.0, 1.0)))
    tiny = 2 ** -1074
    result.extend([((-tiny, 16.0), (32.0, 16.0)), ((16.0, -tiny), (16.0, 32.0)),
                   ((-tiny, -tiny), (32.0, 32.0)), ((tiny, tiny), (-32.0, -32.0))])
    for first in range(1, 17):
        for last in range(1, 17):
            for height in (1.0, 3.125, 15.5, 31.0):
                for direction in (-math.inf, math.inf):
                    a = (-first * tiny, height)
                    b = (last * tiny, math.nextafter(-height * last / first, direction))
                    result.extend([(a, b), ((a[1], a[0]), (b[1], b[0]))])
    return result


def lua_checks(samples):
    lines = ['local E=require "KnoxAtlas/Exploration"', 'local checked=0', 'local function check(points,expected)',
             ' for _,segment in ipairs({points,{points[2],points[1]}}) do',
             '  local visited={}', '  local reads,pulses=0,0', '  local budget={remaining=512}',
             '  local bridge={isExplored=function(_,p)', '   reads=reads+1',
             '   visited[math.floor(p.x/32)..","..math.floor(p.y/32)]=true;return true', '  end}',
             '  assert(E.known(segment,32,bridge,function() pulses=pulses+1 end,budget),"A short known segment was omitted")',
             '  assert(reads==pulses and reads==512-budget.remaining and not budget.exhausted,"The shared query budget or pulse was bypassed")',
             '  for _,key in ipairs(expected) do assert(visited[key],"Exact interval cell missed in case "..checked.." cell "..key) end',
             '  checked=checked+1', ' end', 'end']
    for points in samples:
        geometry = "{" + ",".join("{x=" + format(point[0], ".17g") + ",y=" + format(point[1], ".17g") + "}" for point in points) + "}"
        expected = "{" + ",".join(json.dumps(f"{x},{y}") for x, y in cells(points)) + "}"
        lines.append(f"check({geometry},{expected})")
    lines.append('print("PASS exact rational interval coverage, both directions, pulses, and 512-query budgets for "..checked.." segments")')
    return "\n".join(lines) + "\n"


def main():
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", type=Path)
    parser.add_argument("--evidence", type=Path)
    args = parser.parse_args()
    if args.game and not args.evidence:
        parser.error("--game requires a fresh --evidence path")
    source = lua_checks(cases())
    portable = 'package.path="Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path\n' + source
    subprocess.run(["lua5.1", "-"], input=portable, text=True, cwd=ROOT, check=True, timeout=60)
    if args.game:
        args.evidence.resolve().parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix="exploration-oracle-", dir=args.evidence.resolve().parent) as scratch:
            check = Path(scratch) / "exploration-exact-oracle.lua"
            check.write_text(source)
            subprocess.run(["python3", str(ROOT / "tests/native/run.py"), "--game", str(args.game.resolve()),
                            "--evidence", str(args.evidence.resolve()), "--timeout", "120", "--heap", "256m",
                            "--expected-jar-sha256", "3c4a7c5f149d784758c6fb5f8fa85f3a21d572e38bc081400e89035f8120d287",
                            str(check)], cwd=ROOT, check=True, timeout=180)


if __name__ == "__main__":
    main()
