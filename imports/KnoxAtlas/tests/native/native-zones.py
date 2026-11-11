"""Exercise native registered geometry and map replacement without starting the game."""
from __future__ import annotations

import argparse
import hashlib
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def digest(path: Path) -> str:
    value = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1048576), b""):
            value.update(block)
    return value.hexdigest()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", type=Path, required=True)
    parser.add_argument("--evidence", type=Path, required=True)
    parser.add_argument("--expected-jar-sha256", required=True)
    parser.add_argument("--check", type=Path, default=ROOT / "tests/native/native-zone-consumer.lua")
    args = parser.parse_args()
    game = args.game.resolve(strict=True)
    evidence = args.evidence.resolve()
    evidence.mkdir(parents=True, exist_ok=True)
    jar = game / "projectzomboid.jar"
    identity = digest(jar)
    if identity != args.expected_jar_sha256:
        parser.error("Installed engine identity does not match --expected-jar-sha256")
    with tempfile.TemporaryDirectory(prefix="native-zones-", dir=evidence) as temporary:
        scratch = Path(temporary)
        classes = scratch / "classes"
        classes.mkdir()
        snapshot = scratch / "projectzomboid.jar"
        shutil.copyfile(jar, snapshot)
        if digest(snapshot) != identity:
            raise RuntimeError("Native engine changed while copying")
        subprocess.run(["javac", "--release", "25", "-classpath", str(snapshot), "-d", str(classes),
                        str(ROOT / "tests/native/NativeZoneProbe.java")], check=True, timeout=30)
        home = scratch / "home"
        home.mkdir()
        command = [str(game / "jre64/bin/java"), "--enable-native-access=ALL-UNNAMED", "-XX:-CreateCoredumpOnCrash",
                   f"-XX:ErrorFile={scratch}/hs_err_%p.log", f"-Duser.home={home}", "-cp", f"{classes}:{snapshot}",
                   "NativeZoneProbe", str(ROOT / "Contents/mods/KnoxAtlas/42/media/lua/client"),
                   str(args.check.resolve(strict=True)), str(game / "natives/libPZClipper64.so")]
        result = subprocess.run(command, cwd=game, capture_output=True, text=True, timeout=120)
        output = "ENGINE_JAR_SHA256=" + identity + "\n" + result.stdout + result.stderr
        if digest(jar) != identity:
            output += "\nFAIL installed engine changed during native check\n"
            result = subprocess.CompletedProcess(command, 1)
        (evidence / (args.check.stem + ".txt")).write_text(output)
        print(output, end="")
        return int(result.returncode != 0)


if __name__ == "__main__":
    raise SystemExit(main())
