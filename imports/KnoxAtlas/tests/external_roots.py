#!/usr/bin/env python3
"""Exercise registered disposable roots through the public verification CLIs."""

import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time


ROOT = Path(__file__).resolve().parents[1]
PROBE = ROOT / "tools/probe.py"
DRIVER = ROOT / "tests/live/driver.py"
READBACK = ROOT / "tests/live/readback.py"
SCENARIOS = ROOT / "tests/live/scenarios.py"
MARKER = ".knoxatlas-root.json"


def require(value, message):
    if not value:
        raise AssertionError(message)


def command(script, *arguments, succeeds=True):
    result = subprocess.run([sys.executable, str(script), *map(str, arguments)],
                            stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=25)
    require((result.returncode == 0) == succeeds, f"unexpected exit {result.returncode}: {result.stderr}")
    return json.loads(result.stdout) if succeeds else result


def snapshot(path):
    return {str(item.relative_to(path)): (item.lstat().st_mode, item.lstat().st_ino,
            item.readlink().as_posix() if item.is_symlink() else hashlib.sha256(item.read_bytes()).hexdigest())
            for item in path.rglob("*") if item.is_file() or item.is_symlink()}


def initialize(root, *, succeeds=True):
    return command(PROBE, "init-root", "--root", root, succeeds=succeeds)


def fake_game(path):
    (path / "jre64/bin").mkdir(parents=True)
    (path / "jre64/bin/java").write_bytes(b"unexecuted fixture")
    (path / "projectzomboid.jar").write_bytes(b"independent fake runtime")
    return path


def check_boundaries(work):
    root = work / "app-verification/KnoxAtlas"
    root.parent.mkdir()
    game = fake_game(work / "game")
    state = root / "probe"
    command(PROBE, "stage", "--state", state, "--game", game, succeeds=False)
    require(not root.exists(), "unregistered external state must not create its root")
    binding = initialize(root)
    require(root.stat().st_mode & 0o777 == 0o700 and (root / MARKER).stat().st_mode & 0o777 == 0o600,
            "initialization must produce private root and marker modes")
    before = snapshot(root)
    require(initialize(root) == binding and snapshot(root) == before, "valid root initialization must be idempotent")
    command(PROBE, "stage", "--state", root, "--game", game, succeeds=False)
    command(PROBE, "stage", "--state", root.parent / "escaped", "--game", game, succeeds=False)
    command(PROBE, "stage", "--state", state, "--game", game, "--cache", work / "foreign", succeeds=False)
    require(snapshot(root) == before and not (work / "foreign").exists(), "refused staging must preserve all destinations")
    manifest = command(PROBE, "stage", "--state", state, "--game", game)
    require(manifest["verification_root"] == binding, "stage must pin the initialized root identity")
    for role in ("client", "server"):
        dry = command(PROBE, "launch-" + role, "--state", state, "--dry-run")
        require(f"-Duser.home={state / (role + '-home')}" in dry["argv"] and
                f"-Djava.io.tmpdir={state / (role + '-tmp')}" in dry["argv"] and
                f"-XX:ErrorFile={state / (role + '-hs_err_pid%p.log')}" in dry["argv"] and dry["cache"] == str(state / role),
                "the real launch arguments must keep JVM and game writes beneath the registered root")
    command(READBACK, "capture", "--state", state, "--label", "before")
    command(PROBE, "stop", "--state", state)
    marker = root / MARKER
    original = marker.read_bytes()
    marker_value = json.loads(original)

    def refuse():
        saved = snapshot(root)
        for script, arguments in ((PROBE, ("status",)), (PROBE, ("stop",)),
                                  (PROBE, ("launch-client", "--dry-run")),
                                  (DRIVER, ("finish",)), (DRIVER, ("key", "--value", "Escape")),
                                  (READBACK, ("capture", "--label", "refused"))):
            command(script, *arguments, "--state", state, succeeds=False)
        command(SCENARIOS, "--scenario", "T01", "--context", "sp", "--subject-state", state,
                "--inputs", work / "absent-inputs", "--expected", work / "absent-expected",
                "--evidence", root / "scenario-refused", "--seconds", "1", "--cleanup-seconds", "1", succeeds=False)
        require(snapshot(root) == saved, "invalid ownership must fail before lock, signal, input, or evidence writes")

    for key, value in (("path", str(work)), ("device", marker_value["device"] + 1),
                       ("inode", marker_value["inode"] + 1), ("uid", os.getuid() + 1),
                       ("schema_version", True), ("purpose", "foreign"), ("nonce", None), ("nonce", "0" * 64)):
        marker.write_text(json.dumps({**marker_value, key: value}))
        refuse()
    for data in (b"null", b"[]", b"{", b"\xff", b"x" * 8193):
        marker.write_bytes(data)
        refuse()
    marker.write_bytes(original)
    for path, mode, restore in ((marker, 0o644, 0o600), (root, 0o755, 0o700)):
        path.chmod(mode)
        refuse()
        path.chmod(restore)
    link = work / "marker-link"
    os.link(marker, link)
    refuse()
    link.unlink()
    marker.rename(link)
    marker.symlink_to(link)
    refuse()
    marker.unlink()
    link.rename(marker)
    alias = work / "alias"
    alias.symlink_to(root, target_is_directory=True)
    command(PROBE, "status", "--state", alias / "probe", succeeds=False)
    command(PROBE, "init-root", "--root", alias, succeeds=False)
    alias.unlink()
    copy = work / "copied/app-verification/KnoxAtlas"
    copy.mkdir(parents=True, mode=0o700)
    shutil.copy2(marker, copy / MARKER)
    saved = snapshot(copy)
    initialize(copy, succeeds=False)
    require(snapshot(copy) == saved, "a copied marker must not acquire ownership or be overwritten")
    replacement = work / "replacement-marker"
    replacement.write_bytes(original)
    replacement.chmod(0o600)
    replacement.replace(marker)
    refuse()
    require(command(PROBE, "status", "--state", state, succeeds=False).returncode != 0,
            "a recreated marker must not transfer an existing state's pinned identity")
    foreign = work / "foreign/app-verification/KnoxAtlas"
    foreign.mkdir(parents=True, mode=0o700)
    (foreign / "keep").write_text("foreign contents")
    saved = snapshot(foreign)
    initialize(foreign, succeeds=False)
    require(snapshot(foreign) == saved, "initialization must never mutate a nonempty foreign directory")
    (foreign / "keep").unlink()
    foreign.chmod(0o755)
    initialize(foreign, succeeds=False)
    require(foreign.stat().st_mode & 0o777 == 0o755, "initialization must not repair an existing foreign root's mode")
    print("PASS external root initialization, strict children, dry-run writes, readback, pinned identities, and non-destructive refusals")


def metadata(path):
    return {str(item.relative_to(path)): (item.lstat().st_mode, item.lstat().st_ino,
            item.lstat().st_mtime_ns, item.lstat().st_ctime_ns,
            hashlib.sha256(item.read_bytes()).hexdigest() if item.is_file() else None)
            for item in (path, *path.rglob("*"))}


def check_clones(work):
    root = work / "clones/app-verification/KnoxAtlas"
    root.parent.mkdir(parents=True)
    binding = initialize(root)
    other = work / "other-clones/app-verification/KnoxAtlas"
    other.parent.mkdir(parents=True)
    other_binding = initialize(other)
    game = fake_game(work / "clone-game")
    legacy = Path.home() / ".local/state/app-verification/KnoxAtlas"
    legacy.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="external-root-clone-", dir=legacy) as directory:
        home = Path(directory)
        sources = ((home / "source", (home / "clone", root / "home-clone")),
                   (root / "source", (root / "clone", other / "clone")))
        for source, targets in sources:
            source_manifest = command(PROBE, "stage", "--state", source, "--game", game)
            saved = source / "client/native-save"
            saved.write_bytes(b"independent disposable native save")
            (source / "client/.knoxatlas-launch.lock").touch()
            before = metadata(source)
            for target in targets:
                manifest = command(PROBE, "stage", "--state", target, "--game", game,
                                   "--clone-cache", source / "client")
                expected_root = (source_manifest.get("verification_root") if target.is_relative_to(home)
                                 else other_binding if target.is_relative_to(other) else binding)
                require(manifest.get("verification_root") == expected_root,
                        "clone staging must retain the destination root instead of the source cache owner")
                require(command(PROBE, "status", "--state", target) == {}, "a public clone must reload through status")
                for role in ("client", "server"):
                    dry = command(PROBE, "launch-" + role, "--state", target, "--dry-run")
                    require(dry["cache"] == str(target / role), "clone launch must use its destination cache")
                refusal = command(DRIVER, "finish", "--state", target, succeeds=False)
                require("result.json" in refusal.stderr and "verification root" not in refusal.stderr,
                        "the driver must admit the clone manifest before refusing its absent closure result: " + refusal.stderr)
                readback = command(READBACK, "capture", "--state", target, "--label", "cloned")
                require(readback["phase"] == "before_launch" and (target / "client/native-save").read_bytes() == saved.read_bytes(),
                        "closed readback must load the clone while preserving independent native save bytes")
                require(metadata(source) == before, "clone staging and consumption must preserve the entire source")
    print("PASS public home-to-home, home-to-external, and external clone round trips with unchanged sources")


def check_scenario_roots(work):
    roots = []
    for name in ("subject", "other"):
        root = work / name / "app-verification/KnoxAtlas"
        root.parent.mkdir(parents=True)
        initialize(root)
        roots.append(root)
    root, other = roots
    state = root / "state"
    game = fake_game(work / "scenario-game")
    command(PROBE, "stage", "--state", state, "--game", game)

    def scenario(evidence, context):
        return command(SCENARIOS, "--scenario", "T01", "--context", context, "--subject-state", state,
                       "--inputs", work / "absent-inputs", "--expected", work / "absent-expected",
                       "--evidence", evidence, "--seconds", "1", "--cleanup-seconds", "1", succeeds=False)

    marker = root / MARKER
    original = marker.read_bytes()
    for changed in (False, True):
        if changed:
            value = json.loads(original)
            value["nonce"] = "0" * 64 if value["nonce"] != "0" * 64 else "1" * 64
            marker.write_text(json.dumps(value))
        for context in ("sp", "mp"):
            destination_root = root if changed else other
            for existing in (False, True):
                evidence = destination_root / f"refused-{changed}-{context}-{existing}"
                if existing:
                    evidence.mkdir(mode=0o755)
                before = metadata(work)
                result = scenario(evidence, context)
                require(result.returncode == 1 and "receipt" not in result.stdout,
                        "invalid staged or mixed evidence roots must fail before a receipt")
                require(metadata(work) == before, "scenario root refusal must not create, chmod, write, or lock any destination")
        marker.write_bytes(original)
    for context in ("mp", "sp"):
        if context == "sp":
            (state / "client/mods/KnoxAtlasProbe/42/mod.info").write_bytes(b"independent changed installed fixture")
        evidence = root / ("admitted-" + context)
        result = scenario(evidence, context)
        receipt = json.loads((evidence / "receipt.json").read_text())
        expected_status = "blocked" if context == "mp" else "failed"
        require(result.returncode == (2 if context == "mp" else 1) and receipt["status"] == expected_status
                and receipt["qualification"]["complete"] is False and receipt["requirements"] == {},
                "admitted same-root workflows must retain truthful blocked or failed receipts")
        require(evidence.stat().st_mode & 0o777 == 0o700 and (evidence / "receipt.json").stat().st_mode & 0o777 == 0o600,
                "admitted same-root receipts must remain private")
    print("PASS scenario root admission precedes all evidence mutation in SP and MP, with admitted failure receipts")


def check_lifecycle(work):
    spec = importlib.util.spec_from_file_location("atlas_fake_harness", ROOT / "tests/live/check_harness.py")
    harness = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(harness)
    root = work / "lifecycle/app-verification/KnoxAtlas"
    root.parent.mkdir(parents=True)
    initialize(root)
    cases = root / "cases"
    cases.mkdir()
    game = harness.fake_tools(cases)
    harness.check_controls(cases, game)
    Path(os.environ["FAKE_QUIT"]).unlink(missing_ok=True)
    pid_file = Path(os.environ["FAKE_PID"])
    pid_file.unlink(missing_ok=True)
    state = harness.staged(cases, game, "foreign-error-file")
    dry = command(PROBE, "launch-client", "--state", state, "--dry-run")
    argv = [f"-XX:ErrorFile={work / 'foreign-error.log'}" if value.startswith("-XX:ErrorFile=") else value for value in dry["argv"]]
    with subprocess.Popen(argv, cwd=game, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) as child:
        try:
            deadline = time.monotonic() + 5
            while not pid_file.exists() and child.poll() is None and time.monotonic() < deadline:
                time.sleep(0.02)
            require(pid_file.exists() and child.poll() is None, "the isolated fake executable must start before its identity refusal")
            ticks = Path(f"/proc/{child.pid}/stat").read_text().rsplit(")", 1)[1].split()[19]
            manifest_path = state / "probe.json"
            manifest = json.loads(manifest_path.read_text())
            manifest["processes"] = {"client": {"pid": child.pid, "start_ticks": ticks, "role": "client",
                                              "cache_argument": "-cachedir=" + dry["cache"],
                                              "exe": str(game / "jre64/bin/java"), "cwd": str(game)}}
            manifest_path.write_text(json.dumps(manifest))
            before = manifest_path.read_bytes()
            command(PROBE, "stop", "--state", state, succeeds=False)
            require(child.poll() is None and manifest_path.read_bytes() == before,
                    "a matching cache with a foreign fatal-error destination must not authorize a signal or overwrite")
        finally:
            Path(os.environ["FAKE_QUIT"]).touch()
            child.wait(timeout=5)
    print("PASS external public CLI stage, fake-native launch, normal input, Quit, finish, archive history, and closed readback")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--isolated-fake-process-window", action="store_true")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="knoxatlas-external-root-") as directory:
        work = Path(directory).resolve()
        require(not work.is_relative_to(Path.home().resolve()), "external-root checks require a real scratch location outside HOME")
        check_boundaries(work)
        check_clones(work)
        check_scenario_roots(work)
        if args.isolated_fake_process_window:
            check_lifecycle(work)


if __name__ == "__main__":
    main()
