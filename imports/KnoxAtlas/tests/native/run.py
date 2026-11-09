#!/usr/bin/env python3
"""Run pure Lua checks in an installed, unmodified Project Zomboid engine."""

import argparse
import hashlib
import re
from pathlib import Path
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[2]


def digest(path):
    value = hashlib.sha256()
    with path.open("rb") as source:
        for block in iter(lambda: source.read(1048576), b""):
            value.update(block)
    return value.hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", type=Path, required=True)
    parser.add_argument("--evidence", type=Path, required=True)
    parser.add_argument("--timeout", type=int, default=120, help="per-check seconds, from 1 through 1800")
    parser.add_argument("--heap", help="explicit Java heap cap, for example 768m or 2g")
    parser.add_argument("--expected-jar-sha256", help="require one reviewed engine identity")
    parser.add_argument("checks", type=Path, nargs="+")
    args = parser.parse_args()
    if not 1 <= args.timeout <= 1800:
        parser.error("--timeout must be between 1 and 1800 seconds")
    if args.heap and not re.fullmatch(r"[1-9][0-9]*[mMgG]", args.heap):
        parser.error("--heap must be a positive MiB or GiB value such as 768m or 2g")
    if args.expected_jar_sha256 and not re.fullmatch(r"[0-9a-f]{64}", args.expected_jar_sha256):
        parser.error("--expected-jar-sha256 must be a lowercase SHA-256 digest")
    game = args.game.resolve(strict=True)
    evidence = args.evidence.resolve()
    evidence.mkdir(parents=True, exist_ok=True)
    jar = game / "projectzomboid.jar"
    identity = digest(jar)
    if args.expected_jar_sha256 and identity != args.expected_jar_sha256:
        parser.error("Installed engine identity does not match --expected-jar-sha256")
    java = game / "jre64/bin/java"
    modules = ROOT / "Contents/mods/KnoxAtlas/42/media/lua/client"
    passed = True
    with tempfile.TemporaryDirectory(prefix="kahlua-", dir=evidence) as scratch:
        scratch = Path(scratch)
        classes = scratch / "classes"
        classes.mkdir()
        snapshot = scratch / "projectzomboid.jar"
        shutil.copyfile(jar, snapshot)
        if digest(snapshot) != identity:
            raise RuntimeError("Installed engine changed while copying the native probe classpath")
        subprocess.run(["javac", "--release", "25", "-classpath", str(snapshot),
                        "-d", str(classes), str(ROOT / "tests/native/KahluaProbe.java")],
                       check=True, timeout=30)
        if digest(jar) != identity:
            raise RuntimeError("Installed engine changed while compiling the native probe")
        for index, check in enumerate(args.checks):
            if digest(jar) != identity:
                raise RuntimeError("Installed engine changed before the next native check")
            check = check.resolve(strict=True)
            home = scratch / f"home-{index}"
            home.mkdir()
            command = [str(java), *(["-Xmx" + args.heap] if args.heap else []),
                       f"-Duser.home={home}", "-cp", f"{classes}:{snapshot}",
                       "KahluaProbe", str(modules), str(check)]
            try:
                result = subprocess.run(command, cwd=game, text=True, capture_output=True, timeout=args.timeout)
                output = result.stdout + result.stderr
                success = result.returncode == 0
            except subprocess.TimeoutExpired as failure:
                def decoded(value):
                    return value.decode(errors="replace") if isinstance(value, bytes) else value or ""
                output = decoded(failure.stdout) + decoded(failure.stderr) + f"\nTIMEOUT after {args.timeout} seconds\n"
                success = False
            current = digest(jar)
            output = "ENGINE_JAR_SHA256=" + identity + "\n" + output
            if current != identity:
                output += "\nFAIL installed engine changed during this check: " + current + "\n"
                success = False
            (evidence / f"{index:02d}-{check.stem}.txt").write_text(output)
            print(output, end="")
            passed = passed and success
            if current != identity:
                break
    return 0 if passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
