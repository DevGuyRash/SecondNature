#!/usr/bin/env python3
"""Portable CLI controls for the developer driver. No game or X server runs."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import zipfile
import zlib

ROOT = Path(__file__).resolve().parents[2]
DRIVER = ROOT / "tests/live/driver.py"
READBACK = ROOT / "tests/live/readback.py"


def require(value, message):
    if not value:
        raise AssertionError(message)


def run(argv, *, succeeds=True, timeout=20):
    result = subprocess.run(list(map(str, argv)), text=True, capture_output=True, stdin=subprocess.DEVNULL, timeout=timeout)
    require((result.returncode == 0) == succeeds, f"unexpected CLI exit {result.returncode}: {result.stderr}")
    return json.loads(result.stdout) if succeeds else result


def cli(script, command, state, *args, succeeds=True):
    return run([sys.executable, script, command, "--state", state, *args], succeeds=succeeds)


def write_store(cache, payload, *, kind="settings", generation=1, slot="a", scope='{"id":"independent-fixture"}'):
    encoded = json.dumps(payload, separators=(",", ":")).encode()
    directory = cache / "Lua/KnoxAtlas/private" / f"{zlib.adler32(scope.encode()):08x}-{len(scope.encode())}"
    directory.mkdir(parents=True, exist_ok=True)
    segment = directory / f"{kind}.{slot}.001.part.txt"
    segment.write_bytes(encoded)
    envelope = {"format": "knoxatlas-store", "formatVersion": 1, "kind": kind, "scope": scope, "generation": generation,
                "bytes": len(encoded), "checksum": f"{zlib.adler32(encoded):08x}", "segments": [{"path": str(segment.relative_to(cache / "Lua")), "bytes": len(encoded), "checksum": f"{zlib.adler32(encoded):08x}"}]}
    manifest = directory / f"{kind}.{slot}.json"
    manifest.write_text(json.dumps(envelope))
    return manifest, segment


def fake_tools(work):
    compiler = shutil.which("cc")
    if not compiler:
        raise RuntimeError("portable fake launch controls require a C compiler; no game is used")
    source = work / "fake.c"
    source.write_text(r'''
#include <sys/socket.h>
#include <sys/un.h>
#include <signal.h>
#include <unistd.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static volatile sig_atomic_t stopped;
static void stop(int value) { (void)value; stopped = 1; }
int main(int argc, char **argv) {
    signal(SIGTERM, stop); signal(SIGINT, stop);
    char *mode = strrchr(argv[0], '/'); mode = mode ? mode + 1 : argv[0];
    if (strcmp(mode, "Xvfb") == 0) {
        struct sockaddr_un address = {0}; address.sun_family = AF_UNIX;
        snprintf(address.sun_path, sizeof(address.sun_path), "/tmp/.X11-unix/X%s", argv[1] + 1);
        int fd = socket(AF_UNIX, SOCK_STREAM, 0);
        if (bind(fd, (struct sockaddr *)&address, sizeof(address)) != 0) return 3;
        char lock[80]; snprintf(lock, sizeof(lock), "/tmp/.X%s-lock", argv[1] + 1);
        FILE *owner = fopen(lock, "w"); if (!owner) return 5;
        fprintf(owner, "%d", getpid()); fclose(owner);
        if (getenv("FAKE_IGNORE_X_TERM")) signal(SIGTERM, SIG_IGN);
        while (!stopped) usleep(20000);
        close(fd); unlink(address.sun_path); unlink(lock); return 0;
    }
    FILE *out = fopen(getenv("FAKE_PID"), "w"); if (!out) return 4;
    fprintf(out, "%d", getpid()); fclose(out);
    if (getenv("FAKE_IGNORE_GAME_TERM")) signal(SIGTERM, SIG_IGN);
    while (!stopped && access(getenv("FAKE_QUIT"), F_OK)) usleep(20000);
    return 0;
}
''')
    executable = work / "fake-native"
    subprocess.run([compiler, "-O0", "-o", executable, source], check=True, stdin=subprocess.DEVNULL, timeout=20)
    tools = work / "bin"
    tools.mkdir()
    shutil.copy2(executable, tools / "Xvfb")
    script = tools / "fake-cli"
    script.write_text('''#!/usr/bin/env python3
import json, os, pathlib, sys
name=pathlib.Path(sys.argv[0]).name
args=sys.argv[1:]
with open(os.environ["FAKE_EVENTS"],"a") as out: out.write(json.dumps([name,*args])+"\\n")
if name=="xauth": pathlib.Path(args[1]).write_text("fake owned authority")
elif name=="import": pathlib.Path(args[-1]).write_bytes(b"fake frame for external-command contract")
elif name=="identify": print("1280 720",end="")
elif name=="xdotool":
    op=args[0]
    if op=="search":
        if "--all" not in args or args[args.index("--name")+1]!="^Project Zomboid$": sys.exit(8)
        print("71\\n72" if pathlib.Path(os.environ["FAKE_FOREIGN"]).exists() else "72")
    elif op=="getwindowpid": print(pathlib.Path(os.environ["FAKE_PID"]).read_text())
    elif op=="getwindowfocus": print("72")
    elif op=="getwindowgeometry": print("X=0\\nY=0\\nWIDTH=1280\\nHEIGHT=720")
    elif op=="keydown" and pathlib.Path(os.environ["FAKE_FAIL"]).exists():
        pathlib.Path(os.environ["FAKE_FAIL"]).unlink(); sys.exit(9)
    elif op=="keyup" and args[1]=="Escape": pathlib.Path(os.environ["FAKE_QUIT"]).touch()
''')
    script.chmod(0o700)
    for name in ("xauth", "xdotool", "import", "identify"):
        (tools / name).symlink_to(script)
    game = work / "game"
    (game / "jre64/bin").mkdir(parents=True)
    shutil.copy2(executable, game / "jre64/bin/java")
    (game / "projectzomboid.jar").write_bytes(b"independently declared fake game")
    for key, name in (("FAKE_PID", "pid"), ("FAKE_QUIT", "quit"), ("FAKE_EVENTS", "events"), ("FAKE_FAIL", "fail"), ("FAKE_FOREIGN", "foreign")):
        os.environ[key] = str(work / name)
    os.environ["PATH"] = str(tools) + os.pathsep + os.environ["PATH"]
    return game


def staged(work, game, name, *extra):
    state = work / name
    archive = work / (name + ".zip")
    with zipfile.ZipFile(archive, "w") as package:
        package.writestr("KnoxAtlas/Contents/mods/KnoxAtlas/42/mod.info", "id=KnoxAtlas\n")
        package.writestr("KnoxAtlas/Contents/mods/KnoxAtlas/42/media/lua/client/contract.lua", "return true\n")
    result = cli(DRIVER, "stage", state, "--game", game, "--cache", state / "explicit-client", "--evidence", state / "proof",
                 "--archive", archive, "--archive-sha256", hashlib.sha256(archive.read_bytes()).hexdigest(),
                 "--expected-jar-sha256", hashlib.sha256((game / "projectzomboid.jar").read_bytes()).hexdigest(), *extra)
    require(result["observer"] is False, "ordinary driver stage must not install the observer")
    require(sorted(path.name for path in (state / "explicit-client/mods").iterdir()) == ["KnoxAtlas", "default.txt"], "ordinary selection must contain only Atlas")
    dry = cli(ROOT / "tools/probe.py", "launch-client", state, "--dry-run")
    require(dry["cache"] == str(state / "explicit-client"), "probe and driver must use the same explicit cache")
    return state


def start(state, *, optional=8, normal=20, cleanup=None):
    output = state / "owner-output"
    stream = output.open("w")
    child = subprocess.Popen([sys.executable, str(DRIVER), "launch", "--state", str(state), "--optional-seconds", str(optional), "--quit-seconds", str(normal), "--cleanup-seconds", str(normal + 5 if cleanup is None else cleanup)], stdin=subprocess.DEVNULL, stdout=stream, stderr=subprocess.STDOUT)
    stream.close()
    deadline = time.monotonic() + 10
    while True:
        manifest = json.loads((state / "probe.json").read_text())
        record = manifest["processes"].get("client")
        if record and record.get("launch_sha256"):
            return child
        if child.poll() is not None or time.monotonic() >= deadline:
            raise AssertionError("fake owner failed to launch: " + output.read_text())
        time.sleep(0.05)


def check_storage_contract(work, game):
    state = staged(work, game, "storage-contract")
    cache = state / "explicit-client"
    payload_a = {"schema": 1, "values": {"expected": "a"}}
    payload_b = {"schema": 1, "values": {"expected": "b"}}
    write_store(cache, payload_a, generation=8)
    write_store(cache, payload_b, generation=9, slot="b")
    other_scope = '{"id":"independent-other-scope"}'
    write_store(cache, {"schema": 1, "values": {"expected": "other"}}, generation=90, scope=other_scope)
    baseline = cli(READBACK, "capture", state, "--label", "generations")
    rows = json.loads(Path(baseline["artifact"]).read_text())["privateStore"]["latest"]
    require(sorted(row["payload"]["values"]["expected"] for row in rows.values()) == ["b", "other"], "highest valid generations must be selected independently by scope and kind")
    manifest, _ = write_store(cache, payload_a, generation=10)
    tombstone = json.loads(manifest.read_text())
    tombstone = {key: tombstone[key] for key in ("format", "formatVersion", "kind", "scope", "generation")}
    tombstone["deleted"] = True
    manifest.write_text(json.dumps(tombstone))
    deleted = cli(READBACK, "capture", state, "--label", "deleted")
    rows = json.loads(Path(deleted["artifact"]).read_text())["privateStore"]["latest"]
    require(sum(row["manifest"]["deleted"] for row in rows.values()) == 1, "latest tombstone must suppress the older retained payload")
    rogue = work / "unsafe.zip"
    with zipfile.ZipFile(rogue, "w") as package:
        package.writestr("KnoxAtlas/Contents/mods/KnoxAtlas/../../escape", "unsafe")
    fresh = work / "unsafe-stage"
    cli(DRIVER, "stage", fresh, "--game", game, "--cache", fresh / "client", "--evidence", fresh / "evidence", "--archive", rogue,
        "--archive-sha256", hashlib.sha256(rogue.read_bytes()).hexdigest(), "--expected-jar-sha256", hashlib.sha256((game / "projectzomboid.jar").read_bytes()).hexdigest(), succeeds=False)
    require(not fresh.exists(), "unsafe archive must be refused before private state mutation")


def check_controls(work, game):
    state = staged(work, game, "controls", "--server-opt-in")
    cache = state / "explicit-client"
    write_store(cache, {"schema": 1, "values": {"enabled": False}})
    baseline = cli(READBACK, "capture", state, "--label", "baseline")
    require(baseline["phase"] == "before_launch", "baseline must be captured before launch")
    child = start(state, optional=20, normal=40)
    try:
        doctor = cli(DRIVER, "doctor", state)
        require(doctor["geometry"] == {"X": 0, "Y": 0, "WIDTH": 1280, "HEIGHT": 720}, "whole owned geometry is bound")
        Path(os.environ["FAKE_FOREIGN"]).touch()
        cli(DRIVER, "click", state, "--xy", 20, 20, succeeds=False)
        Path(os.environ["FAKE_FOREIGN"]).unlink()
        installed = cache / "mods/KnoxAtlas/42/mod.info"
        original = installed.read_bytes()
        installed.write_bytes(original + b"changed")
        cli(DRIVER, "doctor", state, succeeds=False)
        installed.write_bytes(original)
        Path(os.environ["FAKE_FAIL"]).touch()
        cli(DRIVER, "key", state, "--value", "F7", succeeds=False)
        require(not (state / "held-input.json").exists(), "partial keydown failure must release its held stamp")
        events = [json.loads(line) for line in Path(os.environ["FAKE_EVENTS"]).read_text().splitlines()]
        downs = [index for index, row in enumerate(events) if row[:2] == ["xdotool", "keydown"]]
        require(downs, "fake failure must reach ordinary input")
        tail = events[downs[-1] + 1:]
        release = next(index for index, row in enumerate(tail) if row[:3] == ["xdotool", "keyup", "F7"])
        require(not any(row[0] in {"import", "identify"} for row in tail[:release]), "no capture may occur before the matching release")
        cli(DRIVER, "click", state, "--xy", 30, 40)
        live = cli(READBACK, "capture", state, "--label", "live")
        require(live["phase"] == "live_nonatomic", "live cache reads must be labelled non-atomic")
        write_store(cache, {"schema": 1, "values": {"enabled": True}}, generation=2, slot="b")
        cli(DRIVER, "quitkey", state, "--value", "Escape")
        require(child.wait(timeout=10) == 0, "normal fake Quit must settle the owner")
        report = cli(DRIVER, "finish", state)
        require(report["closed"] is True, "finish must verify actual absent owned resources")
        closed = cli(READBACK, "capture", state, "--label", "closed")
        observed = json.loads(Path(closed["artifact"]).read_text())
        key = next(iter(observed["privateStore"]["latest"]))
        expected = work / "expected.json"
        expected.write_text(json.dumps([{"key": key, "path": ["values", "enabled"], "source": "fixture action independently sets enabled=true", "value": True}]))
        run([sys.executable, READBACK, "compare", "--baseline", baseline["artifact"], "--observed", closed["artifact"], "--expected", expected, "--output", state / "proof/comparison.json"])
        run([sys.executable, READBACK, "compare", "--baseline", baseline["artifact"], "--observed", live["artifact"], "--expected", expected, "--output", state / "proof/rejected.json"], succeeds=False)
        require(not (state / "proof/rejected.json").exists(), "live comparison rejection must not write a result")
        expected.write_text(json.dumps([{"key": key, "path": ["values", "enabled"], "source": "original fixture baseline retains false", "retain": True}]))
        run([sys.executable, READBACK, "compare", "--baseline", baseline["artifact"], "--observed", closed["artifact"], "--expected", expected, "--output", state / "proof/different.json"], succeeds=False)
        require(json.loads((state / "proof/different.json").read_text())["findings"][0]["result"] == "different", "retention mismatch must compare the actual original baseline")
        original_manifest = json.loads((state / "probe.json").read_text())
        original_archive, original_sha = Path(original_manifest["archive"]), original_manifest["archive_sha256"]
        replacement = work / "replacement.zip"
        with zipfile.ZipFile(replacement, "w") as package:
            package.writestr("KnoxAtlas/Contents/mods/KnoxAtlas/42/mod.info", "id=KnoxAtlas\nname=second frozen archive\n")
        replacement_sha = hashlib.sha256(replacement.read_bytes()).hexdigest()
        histories = []
        for index, (archive, sha) in enumerate(((replacement, replacement_sha), (original_archive, original_sha), (replacement, replacement_sha), (original_archive, original_sha))):
            if index:
                Path(os.environ["FAKE_QUIT"]).unlink(missing_ok=True)
                child = start(state)
                cli(DRIVER, "quitkey", state, "--value", "Escape")
                require(child.wait(timeout=10) == 0, "each repeated archive history must finish its fake native Quit")
                cli(DRIVER, "finish", state)
            installed_result = cli(DRIVER, "install", state, "--archive", archive, "--archive-sha256", sha)
            histories.append(installed_result["previous_evidence"])
        require(len(set(histories)) == 4 and all(Path(path).joinpath("finish.json").exists() for path in histories), "A to B to A to B preserves every immutable completed history")
        installed_manifest = json.loads((state / "probe.json").read_text())
        require(installed_manifest["installed_files"]["client"] == installed_manifest["installed_files"]["server"], "archive replacement must update every staged role")
        _, segment = write_store(cache, {"schema": 1, "values": {"enabled": True}}, generation=3)
        segment.write_bytes(b"corruption")
        cli(READBACK, "capture", state, "--label", "corrupt", succeeds=False)
        require(not (state / "proof/corrupt.readback.json").exists(), "corrupt closed capture must fail without an artifact")
    finally:
        if child.poll() is None:
            Path(os.environ["FAKE_QUIT"]).touch()
            child.wait(timeout=25)


def check_optional_release(work, game):
    Path(os.environ["FAKE_QUIT"]).unlink(missing_ok=True)
    state = staged(work, game, "held-cutoff")
    child = start(state, optional=1.8, normal=12)
    try:
        cli(DRIVER, "key", state, "--value", "F8", "--duration", 2)
        require(not (state / "held-input.json").exists(), "matching held release must survive the optional cutoff")
        cli(DRIVER, "shot", state, "--value", "late.png", succeeds=False)
        require(not (state / "proof/late.png").exists(), "optional capture must stop at the original cutoff")
        cli(DRIVER, "quitkey", state, "--value", "Escape")
        require(child.wait(timeout=10) == 0, "normal Quit remains available after the optional cutoff")
        cli(DRIVER, "finish", state)
    finally:
        if child.poll() is None:
            Path(os.environ["FAKE_QUIT"]).touch()
            child.wait(timeout=15)


def check_deadline(work, game):
    Path(os.environ["FAKE_QUIT"]).unlink(missing_ok=True)
    state = staged(work, game, "deadline")
    child = start(state, optional=0.3, normal=2)
    time.sleep(0.4)
    cli(DRIVER, "click", state, "--xy", 20, 20, succeeds=False)
    require(child.wait(timeout=10) != 0, "normal-Quit timeout must fail the owner")
    result = json.loads((state / "result.json").read_text())
    require(result["timed_out"] and result["signal_fallback"] and result["game_reaped"] and result["display_reaped"] and result["socket_absent"] and result["authority_absent"], "fixed timeout must reap owned fake resources and remain a failure")
    cli(DRIVER, "finish", state, succeeds=False)



def cleanup_fake_residue(state, child):
    if child.poll() is None:
        Path(os.environ["FAKE_QUIT"]).touch()
        child.send_signal(signal.SIGTERM)
        child.wait(timeout=10)
    manifest = json.loads((state / "probe.json").read_text())
    display_path = state / "display.json"
    display = json.loads(display_path.read_text()) if display_path.exists() else {}
    records = list(manifest["processes"].values()) + ([display["xvfb"]] if display else [])
    for record in records:
        try:
            identity = Path(f"/proc/{record['pid']}/stat").read_text().rsplit(")", 1)[1].split()
            if identity[19] == record["start_ticks"] and identity[0] != "Z":
                os.kill(record["pid"], signal.SIGKILL)
        except (FileNotFoundError, ProcessLookupError):
            pass
    deadline = time.monotonic() + 5
    while any(Path(f"/proc/{record['pid']}").exists() for record in records):
        if time.monotonic() >= deadline:
            raise AssertionError("fake child remains after fixture cleanup")
        time.sleep(0.02)
    for name in ("socket", "lock"):
        if name in display:
            path = Path(display[name])
            if path.exists():
                item = path.stat()
                require([item.st_dev, item.st_ino] == display[name + "_identity"], "fixture cleanup must retain an unrelated display resource")
                path.unlink()


def check_cancellation(work, game):
    for signum in (signal.SIGTERM, signal.SIGHUP, signal.SIGINT):
        Path(os.environ["FAKE_QUIT"]).unlink(missing_ok=True)
        state = staged(work, game, "cancel-" + signal.Signals(signum).name.lower())
        child = start(state)
        try:
            child.send_signal(signum)
            require(child.wait(timeout=10) != 0, "owner cancellation must fail")
            result = json.loads((state / "result.json").read_text())
            require(result.get("cancelled_signal") == signum and not result["normal_exit"], "result must name the supported cancellation signal")
            require(all(result[key] for key in ("game_reaped", "display_reaped", "authority_absent", "socket_absent", "lock_absent")), "cancellation must reap each separately sessioned child and private display resource")
            cli(DRIVER, "finish", state, succeeds=False)
        finally:
            cleanup_fake_residue(state, child)


def check_competing_owner(work, game):
    Path(os.environ["FAKE_QUIT"]).unlink(missing_ok=True)
    state = staged(work, game, "competing-owner")
    child = start(state)
    try:
        names = ("probe.json", "launch.json", "display.json")
        before = {name: (state / name).read_bytes() for name in names}
        displays = sorted(path.name for path in state.glob("display-*"))
        cli(DRIVER, "launch", state, succeeds=False)
        require(before == {name: (state / name).read_bytes() for name in names} and displays == sorted(path.name for path in state.glob("display-*")), "second owner must refuse before changing launch records or creating another display")
        cli(ROOT / "tools/probe.py", "launch-client", state, succeeds=False)
        require(before == {name: (state / name).read_bytes() for name in names}, "ordinary probe cannot bypass a live driver cache lease")
        cli(DRIVER, "quitkey", state, "--value", "Escape")
        require(child.wait(timeout=10) == 0, "the admitted owner remains usable after competing refusals")
        cli(DRIVER, "finish", state)
    finally:
        cleanup_fake_residue(state, child)


def check_cleanup_budget(work, game):
    Path(os.environ["FAKE_QUIT"]).unlink(missing_ok=True)
    state = staged(work, game, "cleanup-budget")
    os.environ.update({"FAKE_IGNORE_GAME_TERM": "1", "FAKE_IGNORE_X_TERM": "1"})
    child = start(state, optional=0.3, normal=2, cleanup=2.01)
    try:
        require(child.wait(timeout=10) != 0, "uncooperative cleanup must retain a failed owner outcome")
        launch = json.loads((state / "launch.json").read_text())
        result = json.loads((state / "result.json").read_text())
        require(result["timed_out"] and not result["normal_exit"] and result["authority_absent"], "a display wait error cannot skip result publication or authority cleanup")
        require(result["finished_at"] <= launch["cleanup_epoch"] + 0.75, "cleanup must not obtain fresh game or display wait budgets after the original deadline")
        cli(DRIVER, "finish", state, succeeds=False)
    finally:
        os.environ.pop("FAKE_IGNORE_GAME_TERM", None)
        os.environ.pop("FAKE_IGNORE_X_TERM", None)
        cleanup_fake_residue(state, child)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--isolated-fake-process-window", action="store_true", help="confirm no game, benchmark, or process census shares this test window")
    args = parser.parse_args()
    if not args.isolated_fake_process_window:
        parser.error("fake Java and Xvfb process names require an explicitly isolated test window")
    parent = Path.home() / ".local/state/app-verification/KnoxAtlas"
    parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="portable-harness-", dir=parent) as directory:
        work = Path(directory)
        game = fake_tools(work)
        check_storage_contract(work, game)
        check_controls(work, game)
        check_optional_release(work, game)
        check_deadline(work, game)
        check_cancellation(work, game)
        check_competing_owner(work, game)
        check_cleanup_budget(work, game)
    print("PASS: portable driver CLI staging, exact window refusal, partial-input release, normal closure, fixed timeout, signal cancellation, competing owner refusal, original cleanup budget, repeated immutable archive histories, and independent semantic readback controls; no game, X server, GPU, controller, or product test executed")


if __name__ == "__main__":
    main()
