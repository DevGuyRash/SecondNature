#!/usr/bin/env python3
"""Stage and own a disposable, stock Project Zomboid activation probe."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import secrets
import shutil
import signal
import socket
import stat
import subprocess
import time

FIXTURE = Path(__file__).resolve().parents[1] / "tests/live/fixtures/KnoxAtlasProbe"
ATLAS = Path(__file__).resolve().parents[1] / "Contents/mods/KnoxAtlas"
DEFAULT_GAME = Path.home() / ".local/share/Steam/steamapps/common/ProjectZomboid/projectzomboid"
MAIN = {"client": "zombie.gameStates.MainScreenState", "server": "zombie.network.GameServer"}


def write_json(path, value):
    temporary = path.with_suffix(".tmp")
    temporary.write_text(json.dumps(value, indent=2) + "\n", encoding="utf-8")
    temporary.chmod(0o600)
    temporary.replace(path)


def state_path(raw):
    path = Path(raw).expanduser().resolve()
    parents = (path, *path.parents)
    if not path.is_relative_to(Path.home().resolve()) or not any(
        item.name == "KnoxAtlas" and item.parent.name == "app-verification" for item in parents
    ) or path.name == "KnoxAtlas":
        raise ValueError("--state must name a disposable child of ~/.../app-verification/KnoxAtlas/")
    return path


def free_port(requested=0):
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.bind(("127.0.0.1", requested))
        return sock.getsockname()[1]


def stage(args, state):
    if state.exists() and any(state.iterdir()):
        raise ValueError("stage requires a fresh empty --state directory")
    game = args.game.expanduser().resolve()
    if not (game / "jre64/bin/java").is_file() or not (game / "projectzomboid.jar").is_file():
        raise ValueError("--game must contain stock jre64/bin/java and projectzomboid.jar")
    port, udp_port = free_port(args.port), free_port(args.udp_port)
    while udp_port == port:
        if args.udp_port:
            raise ValueError("--port and --udp-port must differ")
        udp_port = free_port()
    state.mkdir(parents=True, exist_ok=True)
    state.chmod(0o700)
    subject = ATLAS if args.subject == "atlas" else FIXTURE
    mod_id = "KnoxAtlas" if args.subject == "atlas" else "KnoxAtlasProbe"
    client, server = state / "client", state / "server"
    (client / "mods").mkdir(parents=True)
    (server / "Server").mkdir(parents=True)
    shutil.copytree(subject, client / "mods" / mod_id)
    (client / "mods/default.txt").write_text(
        f"VERSION = 1,\nmods\n{{\n    mod = {mod_id},\n}}\nmaps\n{{\n}}\n", encoding="utf-8"
    )
    (client / "options.ini").write_text(
        "version=7\nwidth=1280\nheight=720\nfullScreen=false\nborderless=false\n"
        "tutorialDone=true\nshowFirstTimeSneakTutorial=false\nshowFirstTimeSearchTutorial=false\n"
        "doneNewSaveFolder=true\n", encoding="utf-8"
    )
    (server / "Server/knoxatlas-probe.ini").write_text(
        f"DefaultPort={port}\nUDPPort={udp_port}\nMods={mod_id if args.server_opt_in else ''}\nWorkshopItems=\n"
        "DoLuaChecksum=true\nPublic=false\nUPnP=false\nOpen=true\nAutoCreateUserInWhiteList=true\n"
        "MaxPlayers=4\nPVP=false\nPauseEmpty=true\nMap=Muldraugh, KY\nRCONPassword=\n", encoding="utf-8"
    )
    if args.server_opt_in:
        (server / "mods").mkdir()
        shutil.copytree(subject, server / "mods" / mod_id)
    if args.observer:
        if args.subject != "atlas" or not args.server_opt_in:
            raise ValueError("--observer requires the Atlas subject and normal server opt-in")
        observer = FIXTURE.parent / "AtlasVerify"
        for cache in (client, server):
            shutil.copytree(observer, cache / "mods/AtlasVerify")
        config_path = server / "Server/knoxatlas-probe.ini"
        config_path.write_text(config_path.read_text().replace("Mods=KnoxAtlas\n", "Mods=KnoxAtlas;AtlasVerify\n"))
    digest = hashlib.sha256()
    for file in sorted(subject.rglob("*")):
        if file.is_file():
            digest.update(str(file.relative_to(subject)).encode())
            digest.update(file.read_bytes())
    manifest = {"schema_version": 1, "game": str(game), "state": str(state),
                "port": port, "udp_port": udp_port, "fixture_sha256": digest.hexdigest(),
                "created_at": time.time(), "processes": {}, "subject": args.subject,
                "mod_id": mod_id, "server_opt_in": args.server_opt_in}
    write_json(state / "probe.json", manifest)
    write_json(state / "server-admin.json", {"username": "probe_admin_" + secrets.token_hex(4),
                                              "password": secrets.token_urlsafe(24)})
    return manifest


def process_identity(pid):
    try:
        stat = Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()
        argv = Path(f"/proc/{pid}/cmdline").read_bytes().split(b"\0")
        return stat[19], [part.decode() for part in argv if part], stat[0]
    except FileNotFoundError:
        return None


def owned_process(record, state):
    role = record["role"]
    if role not in MAIN or record["cache_argument"] != f"-cachedir={state / role}":
        raise ValueError("process record does not belong to this state's role cache")
    identity = process_identity(record["pid"])
    if identity is None or identity[2] == "Z":
        return False
    if identity[0] != record["start_ticks"] or record["cache_argument"] not in identity[1] or MAIN[record["role"]] not in identity[1]:
        raise ValueError("process identity changed; refusing to signal or replace its ownership record")
    return True


def java_command(manifest, role, state):
    game = Path(manifest["game"])
    command = [str(game / "jre64/bin/java"), "-Xms512m", "-Xmx3072m", "-XX:+UseZGC",
               "--enable-native-access=ALL-UNNAMED", "--add-exports=java.base/jdk.internal.misc=ALL-UNNAMED",
               "-Dzomboid.steam=0", "-Dzomboid.znetlog=1", "-Djava.library.path=.:natives",
               "-XX:-OmitStackTraceInFastThrow", "-Djava.security.egd=file:/dev/urandom"]
    if role == "server":
        command.append("-Djava.awt.headless=true")
    command += ["-cp", ".:projectzomboid.jar", MAIN[role], f"-cachedir={state / role}", "-nosteam"]
    if role == "client":
        command += ["-modfolders", "mods", "-nosound", "-novoip"]
    else:
        admin = json.loads((state / "server-admin.json").read_text())
        command += ["-servername", "knoxatlas-probe", "-ip", "127.0.0.1",
                    "-port", str(manifest["port"]), "-udpport", str(manifest["udp_port"]),
                    "-adminusername", admin["username"], "-adminpassword", admin["password"]]
    return command


def launch(args, state, manifest):
    role = args.command.removeprefix("launch-")
    record = manifest["processes"].get(role)
    if record and owned_process(record, state):
        raise ValueError(f"an owned {role} is already running")
    command = java_command(manifest, role, state)
    public_command = list(command)
    if "-adminpassword" in public_command:
        public_command[public_command.index("-adminpassword") + 1] = "<ephemeral-test-password>"
    if args.dry_run:
        return {"argv": public_command, "cwd": manifest["game"], "cache": str(state / role)}
    if role == "client" and not os.environ.get("DISPLAY"):
        raise ValueError("launch-client requires an owned display in DISPLAY")
    if role == "server":
        free_port(manifest["port"])
        free_port(manifest["udp_port"])
    env = {key: value for key, value in os.environ.items() if key not in {
        "JAVA_TOOL_OPTIONS", "JDK_JAVA_OPTIONS", "_JAVA_OPTIONS", "JAVA_OPTS", "CLASSPATH", "LD_PRELOAD"
    }}
    game = Path(manifest["game"])
    env["LD_LIBRARY_PATH"] = f"{game}:{game / 'natives'}:{game / 'jre64/lib'}"
    log = state / f"{role}-stdout.txt"
    console_fd = None
    if role == "server":
        console = state / "server-console.in"
        if console.is_symlink() or (console.exists() and not stat.S_ISFIFO(console.stat().st_mode)):
            raise ValueError("owned server console path is not a FIFO")
        if not console.exists():
            os.mkfifo(console, 0o600)
        console_fd = os.open(console, os.O_RDWR)
    try:
        with log.open("ab") as output:
            process = subprocess.Popen(command, cwd=game, env=env,
                                       stdin=console_fd if console_fd is not None else subprocess.DEVNULL,
                                       stdout=output, stderr=subprocess.STDOUT, start_new_session=True)
    finally:
        if console_fd is not None:
            os.close(console_fd)
    identity = process_identity(process.pid)
    if identity is None:
        raise ValueError(f"{role} exited before ownership was recorded; inspect {log}")
    record = {"pid": process.pid, "start_ticks": identity[0], "role": role,
              "cache_argument": f"-cachedir={state / role}", "argv": public_command,
              "stdout": str(log), "launched_at": time.time()}
    manifest["processes"][role] = record
    try:
        write_json(state / "probe.json", manifest)
    except OSError:
        process.terminate()
        process.wait(timeout=10)
        raise
    if args.foreground:
        print(json.dumps(record, indent=2), flush=True)
        try:
            record["exit_code"] = process.wait()
        except KeyboardInterrupt:
            process.terminate()
            record["exit_code"] = process.wait(timeout=15)
    return record


def stop(state, manifest):
    for record in manifest["processes"].values():
        if owned_process(record, state):
            os.kill(record["pid"], signal.SIGTERM)
    deadline = time.monotonic() + 15
    while any(owned_process(item, state) for item in manifest["processes"].values()):
        if time.monotonic() >= deadline:
            raise ValueError("owned process has not exited after SIGTERM; ownership manifest retained")
        time.sleep(0.1)
    manifest["processes"] = {}
    write_json(state / "probe.json", manifest)
    return {"stopped": True}


def console_command(state, manifest, command):
    record = manifest["processes"].get("server")
    if not record or not owned_process(record, state):
        raise ValueError("the owned server is not running")
    if not command or len(command) > 512 or any(char in command for char in "\r\n\0"):
        raise ValueError("supply one bounded native server command")
    console = state / "server-console.in"
    if console.is_symlink() or not stat.S_ISFIFO(console.stat().st_mode):
        raise ValueError("owned console FIFO is unavailable")
    descriptor = os.open(console, os.O_WRONLY | os.O_NONBLOCK)
    try:
        os.write(descriptor, (command + "\n").encode())
    finally:
        os.close(descriptor)
    return {"sent": True, "serverPid": record["pid"]}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["stage", "launch-client", "launch-server", "status", "stop", "command"])
    parser.add_argument("--state", required=True, help="fresh child of ~/.../app-verification/KnoxAtlas/")
    parser.add_argument("--game", type=Path, default=DEFAULT_GAME)
    parser.add_argument("--port", type=int, default=0, help="loopback server port; 0 selects an unused port")
    parser.add_argument("--udp-port", type=int, default=0)
    parser.add_argument("--dry-run", action="store_true", help="print a launch command without starting it")
    parser.add_argument("--foreground", action="store_true", help="wait for Java, retaining an xvfb-run display")
    parser.add_argument("--subject", choices=["probe", "atlas"], default="probe")
    parser.add_argument("--server-opt-in", action="store_true", help="enable the staged subject on the isolated server")
    parser.add_argument("--observer", action="store_true", help="stage the read-only development observer outside the release")
    parser.add_argument("--console", help="one native command for the owned disposable server")
    args = parser.parse_args()
    if not 0 <= args.port <= 65535 or not 0 <= args.udp_port <= 65535:
        parser.error("ports must be between 0 and 65535")
    try:
        state = state_path(args.state)
        if args.command == "stage":
            if args.dry_run:
                raise ValueError("stage itself does not launch anything; --dry-run applies to launch commands")
            result = stage(args, state)
        else:
            manifest = json.loads((state / "probe.json").read_text())
            if manifest["state"] != str(state) or manifest["schema_version"] != 1:
                raise ValueError("state manifest does not match this directory or supported schema")
            if any(role not in MAIN or record.get("role") != role
                   for role, record in manifest["processes"].items()):
                raise ValueError("process role does not match its ownership slot")
            if args.command.startswith("launch-"):
                result = launch(args, state, manifest)
            elif args.command == "stop":
                result = stop(state, manifest)
            elif args.command == "command":
                result = console_command(state, manifest, args.console)
            else:
                result = {role: {**record, "running": owned_process(record, state)}
                          for role, record in manifest["processes"].items()}
        print(json.dumps(result, indent=2))
    except (OSError, ValueError, KeyError) as failure:
        parser.exit(1, f"probe: {failure}\n")


if __name__ == "__main__":
    main()
