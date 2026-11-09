#!/usr/bin/env python3
"""Portable developer-probe safety checks. These do not test the Atlas product."""

import ast
import hashlib
import json
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]
PROBE = ROOT / "tools/probe.py"
FIXTURE = ROOT / "tests/live/fixtures/KnoxAtlasProbe"


def require(condition, message):
    if not condition:
        raise AssertionError(message)


def cli(command, state, *extra, succeeds=True):
    result = subprocess.run(
        [sys.executable, str(PROBE), command, "--state", str(state), *map(str, extra)],
        text=True, capture_output=True, timeout=25,
    )
    require((result.returncode == 0) == succeeds,
            f"{command} returned {result.returncode}: {result.stderr}")
    return json.loads(result.stdout) if succeeds else result


def snapshot(directory):
    return {str(file.relative_to(directory)): hashlib.sha256(file.read_bytes()).hexdigest()
            for file in directory.rglob("*") if file.is_file()}


def check_probe(work):
    game = work / "fake-game"
    (game / "jre64/bin").mkdir(parents=True)
    (game / "jre64/bin/java").touch()
    (game / "projectzomboid.jar").touch()
    state = work / "probe"
    manifest = cli("stage", state, "--game", game)
    require(manifest["state"] == str(state), "stage must use its disposable state")
    require(manifest["port"] != manifest["udp_port"], "server ports must differ")
    require(all(0 < manifest[key] <= 65535 for key in ("port", "udp_port")),
            "stage must allocate valid ports")
    config = dict(line.split("=", 1) for line in
                  (state / "server/Server/knoxatlas-probe.ini").read_text().splitlines())
    require(config["Mods"] == config["WorkshopItems"] == "",
            "G1 requires a server without any selected mod or Workshop item")
    require(config["DoLuaChecksum"] == "true", "G1 requires integrity checks enabled")
    require(not list((state / "server").rglob("*.lua"))
            and not (state / "server/mods").exists(), "server must not install the probe")
    require((state / "client/mods/KnoxAtlasProbe/42/media/lua/client/KnoxAtlasProbe.lua").is_file(),
            "client must receive the Workshop-layout probe")
    secret_file = state / "server-admin.json"
    password = json.loads(secret_file.read_text())["password"]
    require(bool(password), "isolated server must use a generated test credential")
    require(stat.S_IMODE(secret_file.stat().st_mode) == 0o600,
            "test credentials must be readable only by their owner")
    require(stat.S_IMODE(state.stat().st_mode) == 0o700,
            "disposable private state must be accessible only by its owner")
    before = snapshot(state)
    for role in ("client", "server"):
        result = cli(f"launch-{role}", state, "--dry-run")
        argv = result["argv"]
        require(result["cache"] == str(state / role)
                and f"-cachedir={state / role}" in argv,
                "G7 probe state must stay outside the subscription and personal game cache")
        require(result["cwd"] == str(game), "dry-run must use only the supplied game")
        require(not any(token in " ".join(argv).lower()
                        for token in ("javaagent", "luabuddy", "zombiebuddy")),
                "probe must use the stock runtime without a loader")
        require(password not in json.dumps(result), "public launch output must redact credentials")
        if role == "server":
            require(argv[argv.index("-ip") + 1] == "127.0.0.1",
                    "test server must bind loopback")
    require(cli("status", state) == {}, "dry-run must not launch or record a process")
    require(snapshot(state) == before, "dry-run must not modify staged private state")
    cli("stage", state, "--game", game, succeeds=False)
    require(snapshot(state) == before, "repeated stage must refuse without overwriting state")
    other = work / "other-probe"
    other.mkdir()
    shutil.copy2(state / "probe.json", other / "probe.json")
    cli("stop", other, succeeds=False)
    require(snapshot(state) == before, "a foreign state manifest must not affect its source")
    if sys.platform == "linux" and Path("/proc/self/stat").exists():
        check_foreign_process(state, manifest)
    else:
        print("UNAVAILABLE: Linux /proc process-identity refusal check")
    require(cli("stop", state) == {"stopped": True}, "empty owned state must stop cleanly")


def check_foreign_process(state, manifest):
    foreign_cache = f"-cachedir={state.parent / 'foreign-cache'}"
    with subprocess.Popen(
        [sys.executable, "-c", "import time; time.sleep(60)", foreign_cache,
         "zombie.gameStates.MainScreenState"], stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    ) as child:
        try:
            ticks = Path(f"/proc/{child.pid}/stat").read_text().rsplit(")", 1)[1].split()[19]
            forged = dict(manifest, processes={"client": {
                "pid": child.pid, "start_ticks": ticks, "role": "client",
                "cache_argument": foreign_cache,
            }})
            path = state / "probe.json"
            path.write_text(json.dumps(forged))
            before = path.read_bytes()
            cli("stop", state, succeeds=False)
            require(child.poll() is None, "stop must not signal a process using a foreign cache")
            require(path.read_bytes() == before, "refused stop must preserve ownership evidence")
        finally:
            child.terminate()
            child.wait(timeout=5)
            (state / "probe.json").write_text(json.dumps(manifest))


def main():
    ast.parse(PROBE.read_text(), filename=str(PROBE))
    parent = Path.home() / ".local/state/app-verification/KnoxAtlas"
    parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="check-", dir=parent) as directory:
        check_probe(Path(directory))
    compiler = shutil.which("luac5.1")
    if compiler:
        for file in FIXTURE.rglob("*.lua"):
            subprocess.run([compiler, "-p", str(file)], check=True, timeout=10)
        print("PASS: developer-probe Lua 5.1 syntax")
    else:
        print("UNAVAILABLE: luac5.1; developer-probe Lua syntax was not checked")
    print("PASS: portable developer-probe safety checks; no game launched; product untested")


if __name__ == "__main__":
    main()
