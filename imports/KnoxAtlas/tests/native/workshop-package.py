#!/usr/bin/env python3
"""Validate an archive with the installed Project Zomboid Workshop uploader."""

import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import shutil
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[2]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", type=Path, required=True)
    parser.add_argument("--archive", type=Path, required=True)
    parser.add_argument("--evidence", type=Path, required=True)
    args = parser.parse_args()
    game = args.game.expanduser().resolve(strict=True)
    archive = args.archive.expanduser().resolve(strict=True)
    evidence = args.evidence.expanduser().resolve()
    if evidence.exists() and any(evidence.iterdir()):
        parser.error("--evidence must name a fresh or empty directory")
    compiler = shutil.which("javac")
    if not compiler or not (game / "projectzomboid.jar").is_file() or not (game / "jre64/bin/java").is_file():
        parser.error("--game requires the installed game JAR, its Java runtime, and javac 25 or later")
    evidence.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="uploader-", dir=evidence) as temporary:
        scratch = Path(temporary)
        classes, home = scratch / "classes", scratch / "home"
        classes.mkdir()
        home.mkdir()
        cache = home / "Zomboid"
        cache.mkdir()
        package = cache / "Workshop"
        with zipfile.ZipFile(archive) as content:
            for item in content.infolist():
                parts = PurePosixPath(item.filename).parts
                if not parts or parts[0] != "KnoxAtlas" or ".." in parts or "\\" in item.filename:
                    raise ValueError("Archive member is outside KnoxAtlas: " + item.filename)
            content.extractall(package)
        compile_command = [compiler, "--release", "25", "-cp", str(game / "projectzomboid.jar"),
                           "-d", str(classes), str(ROOT / "tests/native/WorkshopPackage.java")]
        subprocess.run(compile_command, check=True, cwd=ROOT, timeout=60)
        command = [str(game / "jre64/bin/java"), "-Duser.home=" + str(home), "-Dzomboid.steam=0",
                   "-Djava.awt.headless=true", "-cp", str(classes) + ":" + str(game / "projectzomboid.jar"),
                   "WorkshopPackage", str(package / "KnoxAtlas"), str(cache)]
        result = subprocess.run(command, cwd=game, text=True, capture_output=True, timeout=120, check=False)
        (evidence / "output.txt").write_text(result.stdout + result.stderr, encoding="utf-8")
        report = {"status": "pass" if result.returncode == 0 else "fail", "exitCode": result.returncode,
                  "archiveSha256": hashlib.sha256(archive.read_bytes()).hexdigest(),
                  "authenticatedSteam": "not_run", "subscription": "not_run"}
        (evidence / "report.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
        print(result.stdout + result.stderr, end="")
        return result.returncode


if __name__ == "__main__":
    raise SystemExit(main())
