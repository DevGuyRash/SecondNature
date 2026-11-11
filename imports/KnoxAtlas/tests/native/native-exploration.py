#!/usr/bin/env python3
"""Exercise production road visibility against isolated native exploration flags."""

import argparse
import hashlib
import json
from pathlib import Path
import resource
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[2]
PIN = "3c4a7c5f149d784758c6fb5f8fa85f3a21d572e38bc081400e89035f8120d287"


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", type=Path, required=True)
    parser.add_argument("--evidence", type=Path, required=True)
    args = parser.parse_args()
    game = args.game.resolve(strict=True)
    jar = game / "projectzomboid.jar"
    if digest(jar) != PIN:
        parser.error("This native exploration adapter is reviewed only for the pinned 42.22.2 JAR")
    evidence = args.evidence.resolve()
    evidence.mkdir(parents=True, exist_ok=False)
    java_source = ROOT / "tests/native/NativeExplorationVisibility.java"
    check = ROOT / "tests/domain/exploration.lua"
    inputs = {str(path.relative_to(ROOT)): digest(path) for path in (java_source, check,
        ROOT / "Contents/mods/KnoxAtlas/42/media/lua/client/KnoxAtlas/Exploration.lua",
        ROOT / "Contents/mods/KnoxAtlas/42/media/lua/client/KnoxAtlas/Bridge.lua",
        ROOT / "Contents/mods/KnoxAtlas/42/media/lua/client/KnoxAtlas/App.lua")}
    with tempfile.TemporaryDirectory(prefix="native-exploration-", dir=evidence) as scratch:
        scratch = Path(scratch)
        home = scratch / "home"
        home.mkdir()
        compiled = subprocess.run(["javac", "--release", "25", "-cp", str(jar), "-d", str(scratch), str(java_source)],
                                  capture_output=True, text=True, timeout=30)
        (evidence / "compile.log").write_text(compiled.stdout + compiled.stderr)
        compiled.check_returncode()
        process = subprocess.run([str(game / "jre64/bin/java"), "-Xmx256m", f"-Duser.home={home}",
                                  "-cp", str(scratch) + ":" + str(jar), "NativeExplorationVisibility",
                                  str(ROOT / "Contents/mods/KnoxAtlas/42/media/lua/client"), str(check)],
                                 cwd=game, capture_output=True, text=True, timeout=60)
        (evidence / "native.log").write_text(process.stdout + process.stderr)
        process.check_returncode()
        assert "NATIVE_RECTANGLE_ANY=true" in process.stdout
        assert "with isolated native WorldMapVisited" in process.stdout
    assert digest(jar) == PIN
    assert all(digest(ROOT / path) == value for path, value in inputs.items())
    report = {"status": "pass", "jarSha256": PIN, "inputs": inputs,
              "coreDumpLimitBytes": 0, "temporaryClassesAndHomeRemoved": True,
              "fixture": "Native known setters on an isolated WorldMapVisited byte buffer; no texture allocation",
              "scope": "Production App graph and overlay consumers with actual native known flags; no game client or rendered-client claim"}
    (evidence / "report.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
