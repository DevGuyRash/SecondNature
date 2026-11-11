"""Check actual native vehicle telemetry in a disposable home."""
import argparse
import hashlib
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def digest(path):
    value = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1048576), b""):
            value.update(block)
    return value.hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", type=Path, required=True)
    parser.add_argument("--evidence", type=Path, required=True)
    parser.add_argument("--expected-jar-sha256", required=True)
    args = parser.parse_args()
    game = args.game.resolve(strict=True)
    evidence = args.evidence.resolve()
    evidence.mkdir(parents=True, exist_ok=True)
    jar = game / "projectzomboid.jar"
    identity = digest(jar)
    sources = {name: digest(game / name) for name in ("media/lua/server/Vehicles/Vehicles.lua", "media/lua/shared/env.lua", "media/lua/shared/ISBaseObject.lua", "media/lua/shared/TimedActions/ISBaseTimedAction.lua", "media/lua/shared/Vehicles/TimedActions/ISRefuelFromGasPump.lua")}
    if identity != args.expected_jar_sha256:
        parser.error("Installed engine does not match the expected SHA-256")
    with tempfile.TemporaryDirectory(prefix="native-vehicle-", dir=evidence) as temporary:
        scratch = Path(temporary)
        classes = scratch / "classes"
        classes.mkdir()
        snapshot = scratch / "projectzomboid.jar"
        shutil.copyfile(jar, snapshot)
        if digest(snapshot) != identity:
            raise RuntimeError("Engine changed while copying")
        subprocess.run(["javac", "--release", "25", "-cp", str(snapshot), "-d", str(classes),
                        str(ROOT / "tests/native/NativeVehicleProbe.java")], check=True, timeout=30)
        home = scratch / "home"
        home.mkdir()
        command = [str(game / "jre64/bin/java"), "--enable-native-access=ALL-UNNAMED", f"-Duser.home={home}", "-cp", f"{classes}:{snapshot}",
                   "NativeVehicleProbe", str(ROOT / "Contents/mods/KnoxAtlas/42/media/lua/client"),
                   str(ROOT / "tests/native/native-vehicle-consumer.lua")]
        result = subprocess.run(command, cwd=game, capture_output=True, text=True, timeout=120)
        output = "ENGINE_JAR_SHA256=" + identity + "\n" + result.stdout + result.stderr
        output += "SOURCE_SHA256=" + repr(sources) + "\n"
        success = result.returncode == 0 and digest(jar) == identity and all(digest(game / name) == value for name, value in sources.items())
        if not success:
            output += "\nFAIL native vehicle or engine identity check\n"
        (evidence / "native-vehicle.txt").write_text(output)
        print(output, end="")
        return int(not success)


if __name__ == "__main__":
    raise SystemExit(main())
