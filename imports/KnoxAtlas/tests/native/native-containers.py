"""Exercise native fixture identity and real event-bus invalidation without starting gameplay."""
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
    parser.add_argument("--module-root", type=Path, default=ROOT / "Contents/mods/KnoxAtlas/42/media/lua/client")
    parser.add_argument("--consumer", type=Path, action="append",
                        help="run this consumer instead of the default continuity and empirical consumers")
    args = parser.parse_args()
    game = args.game.resolve(strict=True)
    evidence = args.evidence.resolve()
    evidence.mkdir(parents=True, exist_ok=True)
    jar = game / "projectzomboid.jar"
    identity = digest(jar)
    if identity != args.expected_jar_sha256:
        parser.error("Installed engine identity does not match --expected-jar-sha256")
    with tempfile.TemporaryDirectory(prefix="native-containers-", dir=evidence) as temporary:
        scratch = Path(temporary)
        classes = scratch / "classes"
        classes.mkdir()
        snapshot = scratch / "projectzomboid.jar"
        shutil.copyfile(jar, snapshot)
        if digest(snapshot) != identity:
            raise RuntimeError("Native engine changed while copying")
        subprocess.run(["javac", "--release", "25", "-classpath", str(snapshot), "-d", str(classes),
                        str(ROOT / "tests/native/NativeContainerProbe.java")], check=True, timeout=30)
        consumers = args.consumer or [ROOT / "tests/native/native-container-consumer.lua",
                                      ROOT / "tests/native/native-revisit-consumer.lua",
                                      ROOT / "tests/native/forecast-coherence-transfer.lua"]
        failed = False
        for index, consumer in enumerate(consumers):
            home = scratch / f"home-{index}"
            home.mkdir()
            command = [str(game / "jre64/bin/java"), "--enable-native-access=ALL-UNNAMED", "-XX:-CreateCoredumpOnCrash",
                       f"-XX:ErrorFile={scratch}/hs_err_%p.log", f"-Duser.home={home}", "-cp", f"{classes}:{snapshot}",
                       "NativeContainerProbe", str(args.module_root.resolve(strict=True)),
                       str(consumer.resolve(strict=True))]
            result = subprocess.run(command, cwd=game, capture_output=True, text=True, timeout=120)
            output = "ENGINE_JAR_SHA256=" + identity + "\n" + result.stdout + result.stderr
            if digest(jar) != identity:
                output += "\nFAIL installed engine changed during native check\n"
                result = subprocess.CompletedProcess(command, 1)
            (evidence / (consumer.stem + ".txt")).write_text(output)
            print(output, end="")
            failed = failed or result.returncode != 0
            if digest(jar) != identity:
                break
        return int(failed)


if __name__ == "__main__":
    raise SystemExit(main())
