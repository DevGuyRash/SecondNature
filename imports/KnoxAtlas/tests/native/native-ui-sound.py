#!/usr/bin/env python3
"""Check native UI cue provenance and zero-handle behavior without host audio."""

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
        parser.error("The native sound return contract is reviewed only for the pinned 42.22.2 JAR")
    evidence = args.evidence.resolve()
    evidence.mkdir(parents=True, exist_ok=False)
    paths = [game / "media/lua/client/ISUI/ISScrollingListBox.lua", game / "media/scripts/generated/sounds/sounds_ui.txt"]
    widget, sounds = [path.read_text() for path in paths]
    assert 'getSoundManager():playUISound("UISelectListItem")' in widget
    cue = sounds[sounds.index("sound UISelectListItem"):sounds.index("sound UIToggleComboBox")]
    assert "event = UI/Click," in cue
    inputs = {str(path.relative_to(game)): digest(path) for path in paths}
    source = ROOT / "tests/native/NativeUISoundContract.java"
    with tempfile.TemporaryDirectory(prefix="ui-sound-", dir=evidence) as temporary:
        scratch = Path(temporary)
        subprocess.run(["javac", "--release", "25", "-cp", str(jar), "-d", str(scratch), str(source)], check=True, timeout=30)
        result = subprocess.run([str(game / "jre64/bin/java"), "-Xmx256m", f"-Duser.home={scratch / 'home'}", "-cp", str(scratch) + ":" + str(jar), "NativeUISoundContract"], cwd=game, capture_output=True, text=True, timeout=60)
        (evidence / "native.log").write_text(result.stdout + result.stderr)
        result.check_returncode()
    assert digest(jar) == PIN and all(digest(game / name) == expected for name, expected in inputs.items())
    report = {"status": "pass", "jarSha256": PIN, "nativeSources": inputs, "testSha256": digest(source), "coreDumpLimitBytes": 0,
              "scope": "Native cue declaration, stock UI use, and zero return for muted/clipless conditions. No audio device, host sound capture, or audible-output claim."}
    (evidence / "report.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
