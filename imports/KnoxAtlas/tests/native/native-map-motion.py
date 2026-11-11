#!/usr/bin/env python3
"""Exercise the production cluster zoom with the reviewed native map renderer."""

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
        parser.error("The native motion contract is reviewed only for the pinned 42.22.2 JAR")
    evidence = args.evidence.resolve()
    evidence.mkdir(parents=True, exist_ok=False)
    source = ROOT / "tests/native/NativeMapMotionContract.java"
    check = ROOT / "tests/native/native-map-motion-consumer.lua"
    files = [source, check, ROOT / "Contents/mods/KnoxAtlas/42/media/lua/client/KnoxAtlas/MapMotion.lua"]
    inputs = {str(path.relative_to(ROOT)): digest(path) for path in files}
    for name in ("zombie.worldMap.UIWorldMapV1", "zombie.worldMap.WorldMapRenderer"):
        result = subprocess.run(["javap", "-classpath", str(jar), "-p", "-c", name], capture_output=True, text=True, check=True, timeout=30)
        (evidence / (name.rsplit(".", 1)[-1] + ".javap")).write_text(result.stdout)
    with tempfile.TemporaryDirectory(prefix="map-motion-", dir=evidence) as temporary:
        scratch = Path(temporary)
        subprocess.run(["javac", "--release", "25", "-cp", str(jar), "-d", str(scratch), str(source)], check=True, timeout=30)
        result = subprocess.run([str(game / "jre64/bin/java"), "-Xmx256m", f"-Duser.home={scratch / 'home'}", "-cp", str(scratch) + ":" + str(jar), "NativeMapMotionContract", str(ROOT / "Contents/mods/KnoxAtlas/42/media/lua/client"), str(check)], cwd=game, capture_output=True, text=True, timeout=60)
        (evidence / "native.log").write_text(result.stdout + result.stderr)
        result.check_returncode()
    assert digest(jar) == PIN and all(digest(ROOT / name) == expected for name, expected in inputs.items())
    report = {"status": "pass", "jarSha256": PIN, "inputs": inputs, "coreDumpLimitBytes": 0,
              "scope": "Production MapMotion under native Kahlua against actual native WorldMapRenderer projection, display/target zoom, and clamping. Test-only adapter follows the public UIWorldMapV1 methods. No rendered client or input-route claim."}
    (evidence / "report.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
