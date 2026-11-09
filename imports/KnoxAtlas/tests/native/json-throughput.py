#!/usr/bin/env python3
"""Compare JSON/Text with saved originals on the shipped native source corpus."""

import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[2]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", type=Path, required=True)
    parser.add_argument("--evidence", type=Path, required=True)
    parser.add_argument("--baseline", type=Path, required=True, help="directory containing Json.baseline.lua and Text.baseline.lua")
    parser.add_argument("--profile", action="store_true", help="one pair with separate Java Flight Recorder evidence")
    parser.add_argument("--verify-only", action="store_true", help="compare exact ASCII and strict fallback behavior without timing")
    args = parser.parse_args()
    game = args.game.resolve(strict=True)
    evidence = args.evidence.resolve()
    evidence.mkdir(parents=True, exist_ok=True)
    with (evidence / "host.txt").open("w") as host:
        for command in (["uptime"], ["nproc"], ["ps", "-eo", "pid,pcpu,comm", "--sort=-pcpu"]):
            subprocess.run(command, stdout=host, check=True, timeout=10)
    modules = ROOT / "Contents/mods/KnoxAtlas/42/media/lua/client"
    jar = game / "projectzomboid.jar"
    java = game / "jre64/bin/java"
    with tempfile.TemporaryDirectory(prefix="json-throughput-", dir=evidence) as directory:
        scratch = Path(directory)
        copied = scratch / "media/lua/client"
        shutil.copytree(modules, copied)
        (scratch / "media/knoxatlas").symlink_to(modules.parent.parent / "knoxatlas", target_is_directory=True)
        before = copied / "Before"
        before.mkdir()
        for name in ("Json", "Text"):
            text = (args.baseline / f"{name}.baseline.lua").read_text()
            (before / f"{name}.lua").write_text(text.replace('require "KnoxAtlas/Text"', 'require "Before/Text"'))
        packs = (modules / "KnoxAtlas/Packs.lua").read_text()
        for name in ("Json", "Text"):
            packs = packs.replace(f'require "KnoxAtlas/{name}"', f'require "Before/{name}"')
        (before / "Packs.lua").write_text(packs)
        check = scratch / "performance.lua"
        filename = "json-ascii-equivalence.lua" if args.verify_only else "json-throughput-performance.lua"
        source = (ROOT / "tests/native" / filename).read_text()
        check.write_text(source.replace("local pairCount = 5", "local pairCount = 1") if args.profile else source)
        classes = scratch / "classes"
        classes.mkdir()
        subprocess.run(["javac", "--release", "25", "-classpath", str(jar), "-d", str(classes),
                        str(ROOT / "tests/native/KahluaProbe.java")], check=True, timeout=30)
        home = scratch / "home"
        home.mkdir()
        profile = [f"-XX:StartFlightRecording=filename={evidence / 'profile.jfr'},settings=profile,dumponexit=true"] if args.profile else []
        command = [str(java), "-Xmx1g", *profile, f"-Duser.home={home}", "-cp", f"{classes}:{jar}",
                   "KahluaProbe", str(copied), str(check)]
        log = evidence / ("equivalence.txt" if args.verify_only else "profile.txt" if args.profile else "comparison.txt")
        with log.open("w") as output:
            result = subprocess.run(command, cwd=game, text=True, stdout=output, stderr=subprocess.STDOUT, timeout=1800)
    status = {"nativeExitCode": result.returncode, "temporaryModulesRemoved": not scratch.exists()}
    (evidence / "status.json").write_text(json.dumps(status, indent=2) + "\n")
    print(log.read_text(), end="")
    print("NATIVE_EXIT_CODE=" + str(result.returncode))
    print("TEMPORARY_MODULE_TREE_REMOVED=" + str(status["temporaryModulesRemoved"]))
    return 0 if result.returncode == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
