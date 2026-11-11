#!/usr/bin/env python3
"""Check guidance wheel delivery through the pinned native UIElement tree."""

import argparse
import hashlib
import json
from pathlib import Path
import resource
import re
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[2]
PIN = "3c4a7c5f149d784758c6fb5f8fa85f3a21d572e38bc081400e89035f8120d287"


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def function(source, signature):
    start = source.index(signature)
    return source[start:source.index("\nfunction ", start + len(signature))]


def main():
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", type=Path, required=True)
    parser.add_argument("--evidence", type=Path, required=True)
    parser.add_argument("--baseline-modules", type=Path)
    args = parser.parse_args()
    game = args.game.resolve(strict=True)
    jar = game / "projectzomboid.jar"
    if digest(jar) != PIN:
        parser.error("Native wheel dispatch requires the reviewed 42.22.2 JAR")
    evidence = args.evidence.resolve()
    evidence.mkdir(parents=True, exist_ok=False)
    probe = ROOT / "tests/native/KahluaProbe.java"
    check = ROOT / "tests/domain/ui_dataflow.lua"
    ui = ROOT / "Contents/mods/KnoxAtlas/42/media/lua/client/KnoxAtlas/UI.lua"
    map_source = game / "media/lua/client/ISUI/Maps/ISWorldMap.lua"
    joy_source = game / "media/lua/client/ISUI/ISPanelJoypad.lua"
    element_source = game / "media/lua/client/ISUI/ISUIElement.lua"
    paths = [probe, check, ui, Path(__file__), jar, map_source, joy_source, element_source]
    if args.baseline_modules:
        paths.append(args.baseline_modules.resolve(strict=True) / "KnoxAtlas/UI.lua")
    inputs = {str(path): digest(path) for path in paths}
    native_element = element_source.read_text()
    assert "o.wantMouseEvents = true" in native_element
    assert "self.javaObject:setConsumeMouseEvents(self.wantMouseEvents or false)" in native_element
    prefix = "ISWorldMap={}\n" + function(map_source.read_text(), "function ISWorldMap:onMouseWheel(")
    prefix += "\nKnoxAtlasNativeMapWheel=ISWorldMap.onMouseWheel\nISPanelJoypad={}\n"
    prefix += function(joy_source.read_text(), "function ISPanelJoypad:doRightJoystickScrolling(")
    prefix += "\nKnoxAtlasNativeJoystickScroll=ISPanelJoypad.doRightJoystickScrolling\n"
    checks = []

    def run(name, command, expected=0):
        result = subprocess.run(command, cwd=game, capture_output=True, text=True, timeout=240)
        output = result.stdout + result.stderr
        (evidence / (name + ".log")).write_text(output)
        checks.append({"name": name, "exit": result.returncode, "expectedExit": expected, "command": command})
        print(name, result.returncode, flush=True)
        if result.returncode != expected:
            raise RuntimeError(name + " returned " + str(result.returncode))
        return output

    with tempfile.TemporaryDirectory(prefix="wheel-", dir=evidence) as directory:
        scratch = Path(directory)
        snapshot = scratch / "projectzomboid.jar"
        shutil.copyfile(jar, snapshot)
        assert digest(snapshot) == PIN
        run("javac", ["javac", "--release", "25", "-cp", str(snapshot), "-d", str(scratch), str(probe)])
        script = scratch / "ui-native-roots.lua"
        script.write_text(prefix + check.read_text())
        java = [str(game / "jre64/bin/java"), "-Xmx768m", "-Duser.home=" + str(scratch / "home"), "-cp", str(scratch) + ":" + str(snapshot), "KahluaProbe"]
        modules = ROOT / "Contents/mods/KnoxAtlas/42/media/lua/client"
        output = run("native-ui-roots", java + [str(modules), str(script)])
        assert "PASS native wheel trees keep guidance reading separate from map zoom" in output and "RESULT [true]" in output
        cases = int(re.search(r"PASS ([0-9]+) UI dataflow cases\.", output).group(1))
        if args.baseline_modules:
            output = run("baseline-negative", java + [str(args.baseline_modules.resolve()), str(script)], 1)
            assert "HUD input must leave native map target zoom and center unchanged" in output
    assert all(digest(Path(path)) == expected for path, expected in inputs.items())
    report = {"status": "pass", "jarSha256": PIN, "inputs": inputs, "checks": checks, "uiCases": cases, "coreDumpLimitBytes": 0,
              "scope": "UI cases, stock map wheel callback, actual native UIElement root and child wheel dispatch, native target zoom control, fitting and overflow HUDs, fractional and zero deltas, footer actions, geometry offsets, hidden and tool states, repeated install and detach.",
              "limits": "No GPU rendering, real mouse or keyboard input, native UIObject rendering, physical controller, or game-session qualification."}
    (evidence / "report.json").write_text(json.dumps(report, indent=2) + "\n")
    print("PASS native UI wheel tree and outside-map positive control", flush=True)


if __name__ == "__main__":
    main()
