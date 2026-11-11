#!/usr/bin/env python3
"""Verify the reviewed game's horizontal distance display independently of Atlas."""

import argparse
import hashlib
import json
from pathlib import Path
import re
import resource
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[2]
PIN = "3c4a7c5f149d784758c6fb5f8fa85f3a21d572e38bc081400e89035f8120d287"


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def section(text, method):
    start = text.index(method)
    next_method = re.search(r"\n  (?:public|private|protected) ", text[start + len(method):])
    return text[start:] if next_method is None else text[start:start + len(method) + next_method.start()]


def main():
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", type=Path, required=True)
    parser.add_argument("--evidence", type=Path, required=True)
    args = parser.parse_args()
    game = args.game.resolve(strict=True)
    jar = game / "projectzomboid.jar"
    if digest(jar) != PIN:
        parser.error("The horizontal-unit contract is reviewed only for the pinned 42.22.2 JAR")
    evidence = args.evidence.resolve()
    evidence.mkdir(parents=True, exist_ok=False)
    paths = [game / "media/lua/client/RadioCom/RadioWindowModules/RWMSignal.lua",
             game / "media/lua/shared/Translate/EN/IG_UI.json"]
    signal, translation = [path.read_text() for path in paths]
    assert 'tostring(self.deviceData:getLastRecordedDistance()).." "..getText("IGUI_RadioMeter")' in signal
    assert json.loads(translation)["IGUI_RadioMeter"] == "meters"
    for name in ("zombie.radio.ZomboidRadio", "zombie.inventory.types.Radio", "zombie.radio.devices.DeviceData"):
        result = subprocess.run(["javap", "-classpath", str(jar), "-p", "-c", name], capture_output=True, text=True, check=True, timeout=30)
        (evidence / (name.rsplit(".", 1)[-1] + ".javap")).write_text(result.stdout)
    radio = (evidence / "ZomboidRadio.javap").read_text()
    distribution = section(radio, "  private void DistributeToPlayerInternal(")
    assert "IsoPlayer.getX:()F" in distribution and "IsoPlayer.getY:()F" in distribution
    assert "Method GetDistance:(IIII)I" in distribution
    assert "100: iload         13" in distribution and "102: invokeinterface" in distribution
    item = section((evidence / "Radio.javap").read_text(), "  public void AddDeviceText(java.lang.String,")
    assert "iload         7" in item and "Method doReceiveSignal:(I)V" in item
    receiver = section((evidence / "DeviceData.javap").read_text(), "  public void doReceiveSignal(int);")
    assert "8: iload_1" in receiver and "9: putfield" in receiver and "Field lastRecordedDistance:I" in receiver
    source = ROOT / "tests/native/NativeDistanceContract.java"
    inputs = {str(path.relative_to(game)): digest(path) for path in paths}
    with tempfile.TemporaryDirectory(prefix="distance-", dir=evidence) as temporary:
        scratch = Path(temporary)
        subprocess.run(["javac", "--release", "25", "-cp", str(jar), "-d", str(scratch), str(source)], check=True, timeout=30)
        result = subprocess.run([str(game / "jre64/bin/java"), "-Xmx256m", f"-Duser.home={scratch / 'home'}", "-cp", str(scratch) + ":" + str(jar), "NativeDistanceContract"], cwd=game, capture_output=True, text=True, timeout=60)
        (evidence / "native.log").write_text(result.stdout + result.stderr)
        result.check_returncode()
    assert digest(jar) == PIN
    assert all(digest(game / name) == expected for name, expected in inputs.items())
    report = {"status": "pass", "jarSha256": PIN, "nativeSources": inputs, "testSha256": digest(source), "coreDumpLimitBytes": 0,
              "contract": "The reviewed native radio computes horizontal distance from IsoPlayer world X/Y, forwards it unchanged, and stock UI labels it meters. Native map scale independently uses meter projection.",
              "scope": "Horizontal pz-world-tiles presentation only. No vehicle physics, fuel, vertical-floor, external-coordinate, or gameplay-rendering qualification."}
    (evidence / "report.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
