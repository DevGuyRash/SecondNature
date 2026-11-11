"""Check native mobile container membership through the production observation adapter without starting gameplay."""
from __future__ import annotations

import argparse
import hashlib
import json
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
    args = parser.parse_args()
    game = args.game.resolve(strict=True)
    evidence = args.evidence.resolve()
    evidence.mkdir(parents=True, exist_ok=True)
    jar = game / "projectzomboid.jar"
    identity = digest(jar)
    module_root = args.module_root.resolve(strict=True)
    sources = {
        "Bridge.lua": module_root / "KnoxAtlas/Bridge.lua",
        "NativeMobileProbe.java": ROOT / "tests/native/NativeMobileProbe.java",
        "native-mobile-consumer.lua": ROOT / "tests/native/native-mobile-consumer.lua",
        "ISInventoryPage.lua": game / "media/lua/client/ISUI/ISInventoryPage.lua",
    }
    source_hashes = {name: digest(path) for name, path in sources.items()}
    if identity != args.expected_jar_sha256:
        parser.error("Installed engine identity does not match --expected-jar-sha256")
    with tempfile.TemporaryDirectory(prefix="native-mobile-", dir=evidence) as temporary:
        scratch = Path(temporary)
        classes = scratch / "classes"
        classes.mkdir()
        snapshot = scratch / "projectzomboid.jar"
        shutil.copyfile(jar, snapshot)
        if digest(snapshot) != identity:
            raise RuntimeError("Native engine changed while copying")
        subprocess.run(["javac", "--release", "25", "-classpath", str(snapshot), "-d", str(classes),
                        str(ROOT / "tests/native/NativeMobileProbe.java")], check=True, timeout=30)
        home = scratch / "home"
        home.mkdir()
        command = [str(game / "jre64/bin/java"), "--enable-native-access=ALL-UNNAMED", "-XX:-CreateCoredumpOnCrash",
                   f"-XX:ErrorFile={scratch}/hs_err_%p.log", f"-Duser.home={home}", "-cp", f"{classes}:{snapshot}",
                   "NativeMobileProbe", str(module_root), str(sources["native-mobile-consumer.lua"])]
        result = subprocess.run(command, cwd=game, capture_output=True, text=True, timeout=120)
        output = "ENGINE_JAR_SHA256=" + identity + "\nSOURCE_SHA256=" + json.dumps(source_hashes, sort_keys=True) + "\n"
        output += result.stdout + result.stderr
        stable = digest(jar) == identity and all(digest(path) == source_hashes[name] for name, path in sources.items())
        if not stable:
            output += "\nFAIL engine or probe source changed during native check\n"
        (evidence / "native-mobile-consumer.txt").write_text(output)
        print(output, end="")
        return int(result.returncode != 0 or not stable)


if __name__ == "__main__":
    raise SystemExit(main())
