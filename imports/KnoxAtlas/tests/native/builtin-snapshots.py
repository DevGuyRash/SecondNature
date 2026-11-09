#!/usr/bin/env python3
"""Verify generated bundled literals and exact installed-engine normalization."""

import argparse
import importlib.util
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", type=Path, required=True)
    parser.add_argument("--evidence", type=Path, required=True)
    parser.add_argument("--bounds-only", action="store_true", help="skip equivalence already run by the native contract suite")
    args = parser.parse_args()
    game = args.game.resolve(strict=True)
    evidence = args.evidence.resolve()
    evidence.mkdir(parents=True, exist_ok=True)
    generated = subprocess.run([sys.executable, str(ROOT / "tools/build_builtin_snapshots.py"), "--check"],
                               capture_output=True, text=True, timeout=120)
    (evidence / "generated.txt").write_text(generated.stdout + generated.stderr)
    if generated.returncode:
        print(generated.stdout + generated.stderr, end="")
        return generated.returncode
    sys.dont_write_bytecode = True
    spec = importlib.util.spec_from_file_location("builtin_generator", ROOT / "tools/build_builtin_snapshots.py")
    generator = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(generator)
    blocked = ["return function() end", "return require \"external\"", "return {data=os.execute(\"bad\")}",
               "return {data=setmetatable({}, {})}", "return {data={}}; os.execute(\"bad\")"]
    for source in blocked:
        try:
            generator.validate_literal(source)
        except ValueError:
            continue
        raise AssertionError("Generated literal validator accepted executable input")
    print("PASS generated literal allowlist rejected five executable forms", flush=True)
    jar = game / "projectzomboid.jar"
    modules = ROOT / "Contents/mods/KnoxAtlas/42/media/lua/client"
    with tempfile.TemporaryDirectory(prefix="builtin-snapshots-", dir=evidence) as directory:
        scratch = Path(directory)
        classes = scratch / "classes"
        classes.mkdir()
        home = scratch / "home"
        home.mkdir()
        subprocess.run(["javac", "--release", "25", "-classpath", str(jar), "-d", str(classes),
                        str(ROOT / "tests/native/BuiltinLiteralBounds.java"), str(ROOT / "tests/native/KahluaProbe.java")],
                       check=True, timeout=30)
        base = [str(game / "jre64/bin/java"), "-Xmx768m", f"-Duser.home={home}", "-cp", f"{classes}:{jar}"]
        checks = [("bounds", ["BuiltinLiteralBounds", str(modules / "KnoxAtlas/BuiltinSnapshotsData")])]
        if not args.bounds_only:
            checks.append(("equivalence", ["KahluaProbe", str(modules), str(ROOT / "tests/native/builtin-snapshots-contract.lua")]))
        for name, command in checks:
            result = subprocess.run(base + command, cwd=game, capture_output=True, text=True, timeout=300)
            output = result.stdout + result.stderr
            (evidence / (name + ".txt")).write_text(output)
            print(output, end="")
            if result.returncode:
                return result.returncode
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
