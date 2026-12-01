#!/usr/bin/env python3
"""Run a disposable Project Zomboid in a private X display and talk Lua to it.

The game never touches the player's own Zomboid folder or desktop. Everything
lives under --root, which can be deleted afterwards.

It is kept light on a shared machine: drawn by the CPU (Mesa's llvmpipe in Xvfb, never the
GPU), at the game's lowest graphics settings, the game and its server pinned to two cores
(--cores), and one lab at a time on this machine: a client, with at most its own server.

  lab.py --root DIR start [--at X Y Z] [--zombies 1-6] [--size 1600x900] [--no-atlas] [--keep] [--server [--no-pause-empty]] [--join PORT --user NAME]
  lab.py --root DIR lua 'return getPlayer():getX()'     (or '-' for stdin; --server runs it in the dedicated server's Lua)
  lab.py --root DIR shot out.png
  lab.py --root DIR x click 100 200 [button] | move X Y | key Escape | keydown w | keyup w | type text | wheel X Y up|down
  lab.py --root DIR log [pattern] | stop

lab/drive.py drives a car in the lab on real key presses (keydown and keyup above); lab/steptime.lua times a job's steps.
"""
import argparse, json, os, pathlib, re, shutil, signal, subprocess, sys, time

REPO = pathlib.Path(__file__).resolve().parents[1]
# The one lab allowed on this machine at a time, whichever --root or checkout started it.
RUNNING = pathlib.Path(os.environ.get("XDG_RUNTIME_DIR", "/tmp")) / "knoxatlas-lab.json"


def default_cores():
    """The last two cores this process may use: away from core 0, where the desktop tends to be."""
    cores = sorted(os.sched_getaffinity(0))
    return ",".join(map(str, cores[-2:]))


def cpu_only(env, cores):
    """Mesa's software renderer with as many threads as cores, and no vendor GL library."""
    env.update(LIBGL_ALWAYS_SOFTWARE="1", GALLIUM_DRIVER="llvmpipe", __GLX_VENDOR_LIBRARY_NAME="mesa",
               LP_NUM_THREADS=str(len(cores.split(","))), MESA_LOADER_DRIVER_OVERRIDE="llvmpipe")
    for gpu in ("DRI_PRIME", "__NV_PRIME_RENDER_OFFLOAD", "__VK_LAYER_NV_optimus", "VK_ICD_FILENAMES"):
        env.pop(gpu, None)
    return env
GAME = pathlib.Path(os.environ.get("PZ_GAME", pathlib.Path.home() /
    ".local/share/Steam/steamapps/common/ProjectZomboid/projectzomboid"))

OPTIONS = """version=8
width={w}
height={h}
fullScreen=false
borderless=false
frameRate=30
fontSize={font}
termsOfServiceVersion=1
tutorialDone=true
musicVolume=0
soundVolume=0
vsync=false
lightFPS=5
perfSkybox=2
water=2
perfPuddles=3
puddles=2
bPerfReflections=false
fogQuality=2
bloodDecals=0
corpseShadows=false
doVideoEffects=false
doWindSpriteEffects=false
doDoorSpriteEffects=false
renderPrecipitation=3
3DGroundItem=false
textureCompression=true
simpleClothingTextures=3
simpleWeaponTextures=true
tieredZombieUpdates=true
seenNews=
showFirstAnimalZoneInfo=false
showFirstTimeSneakTutorial=false
showFirstTimeSearchTutorial=false
showFirstTimeVehicleTutorial=false
showFirstTimeWeatherTutorial=false
showSurvivalGuide=false
"""


class Lab:
    def __init__(self, root):
        self.root = pathlib.Path(root).resolve()
        self.cache = self.root / "cache"
        self.lua = self.cache / "Lua" / "atlaslab"
        self.state_file = self.root / "lab.json"

    @property
    def state(self):
        return json.loads(self.state_file.read_text())

    def start(self, args):
        if self.state_file.exists() and alive(self.state["java"]):
            sys.exit("already running; stop it first")
        other = running()
        if other:
            sys.exit(f"another lab is running ({other['root']}, game {other['java']}); stop it first: one lab at a time")
        cores = args.cores or default_cores()
        self.cores = cores
        # Continuing a save needs the cache folder the save is in: without --keep it was deleted, and the
        # game stayed at the main menu with nothing to continue.
        args.keep = args.keep or args.continue_save
        if self.cache.exists() and not args.keep:
            shutil.rmtree(self.cache)
        mods = self.cache / "mods"
        mods.mkdir(parents=True, exist_ok=True)
        self.lua.mkdir(parents=True, exist_ok=True)
        enabled = ["AtlasLab"]
        link(mods / "AtlasLab", REPO / "lab/AtlasLab")
        if not args.no_atlas:
            link(mods / "KnoxAtlas", REPO / "Contents/mods/KnoxAtlas")
            enabled.append("KnoxAtlas")
        for extra in args.mod or []:
            extra = pathlib.Path(extra).resolve()
            link(mods / extra.name, extra)
            enabled.append(extra.name)
        # A mod linked by an earlier start and not asked for now is unlinked: a continued save names the mods it was
        # made with, and the game loads any of them still in the folder (lab batch 9b: --no-atlas with --continue-save
        # ran with KnoxAtlas, whose link the first start had left).
        unlink_others(mods, enabled)
        (mods / "default.txt").write_text("VERSION = 1,\n\nmods\n{\n" + "".join(f"    mod = {m},\n" for m in enabled) + "}\n\nmaps\n{\n}\n")
        (mods / "reset-mods-42_00.txt").write_text("If this file does not exist, default.txt will be reset to empty (no mods active).")
        w, h = args.size.split("x")
        if not (self.cache / "options.ini").exists() or not args.keep:
            (self.cache / "options.ini").write_text(OPTIONS.format(w=w, h=h, font=args.font))
        for stale in self.lua.glob("*.txt"):
            stale.unlink()
        server = self.serve(enabled, args.keep, not args.no_pause_empty) if args.server else None
        if server:
            (self.lua / "connect.txt").write_text(f"{args.user}\nlab-only-password\n{server['port']}\n")
        elif args.join:
            # A second player: only a client, joining a server another lab root runs (same mods).
            (self.lua / "connect.txt").write_text(f"{args.user}\nlab-only-password\n{args.join}\n")
        elif args.continue_save:
            (self.lua / "continue.txt").write_text("1\n")
        else:
            # Position, then the zombie population (sandbox Zombies: 6 is none, the default).
            (self.lua / "start.txt").write_text("\n".join(map(str, list(args.at) + [args.zombies])) + "\n")
        read, write = os.pipe()
        xlog = open(self.root / "xvfb.log", "wb")
        xvfb = subprocess.Popen(["Xvfb", "-displayfd", str(write), "-screen", "0", f"{w}x{h}x24", "-nolisten", "tcp", "-noreset"],
                                pass_fds=[write], stdout=xlog, stderr=xlog, start_new_session=True)
        os.close(write)
        display = ":" + os.read(read, 16).decode().strip()
        env = {k: v for k, v in os.environ.items() if not k.startswith("WAYLAND") and k != "LD_PRELOAD"}
        env.update(DISPLAY=display, XDG_SESSION_TYPE="x11", HOME=str(self.root / "home"))
        cpu_only(env, cores)
        (self.root / "home").mkdir(exist_ok=True)
        env["LD_LIBRARY_PATH"] = f"{GAME}/natives:{GAME}:{GAME}/jre64/lib"
        count = len(cores.split(","))
        cmd = ["taskset", "-c", cores, "nice", "-n", "5", str(GAME / "jre64/bin/java"), "-Xms512m", "-Xmx3072m", "-XX:+UseZGC",
               f"-XX:ActiveProcessorCount={count}", f"-XX:ParallelGCThreads={count}", f"-XX:ConcGCThreads=1",
               "--enable-native-access=ALL-UNNAMED", "--add-exports=java.base/jdk.internal.misc=ALL-UNNAMED",
               f"-Duser.home={self.root / 'home'}", "-Dzomboid.steam=0", "-Djava.library.path=.:natives",
               "-cp", ".:projectzomboid.jar", "zombie.gameStates.MainScreenState",
               f"-cachedir={self.cache}", "-nosteam", "-nosound", "-novoip", "-modfolders", "mods"]
        if args.debug:
            cmd.append("-debug")
        log = open(self.root / "client.log", "wb")
        java = subprocess.Popen(cmd, cwd=GAME, env=env, stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
        self.state_file.write_text(json.dumps({"xvfb": xvfb.pid, "java": java.pid, "display": display, "size": args.size, "cores": cores, **({"server": server["pid"]} if server else {})}))
        RUNNING.write_text(json.dumps({"root": str(self.root), "java": java.pid, **({"server": server["pid"]} if server else {})}))
        print(json.dumps(self.state))

    def serve(self, enabled, keep, pause_empty=True):
        """A private dedicated server on loopback, with checksums on as in real play."""
        cache = self.root / "server"
        if cache.exists() and not keep:
            shutil.rmtree(cache)
        (cache / "Server").mkdir(parents=True, exist_ok=True)
        (cache / "mods").mkdir(exist_ok=True)
        unlink_others(cache / "mods", enabled)
        for name in enabled:
            link(cache / "mods" / name, (self.cache / "mods" / name).resolve())
        port = 42760
        ini = cache / "Server/lab.ini"
        # A restart with --keep is the same world: keep the ResetID the server chose (a new one is
        # what an admin's reset gives, and KnoxAtlas rightly takes that for another world).
        reset = ""
        if keep and ini.exists():
            for line in ini.read_text().splitlines():
                if line.startswith(("ResetID=", "ServerPlayerID=")):
                    reset += line + "\n"
        ini.write_text(f"DefaultPort={port}\nUDPPort={port + 1}\nMods={';'.join(enabled)}\nWorkshopItems=\nDoLuaChecksum=true\nPublic=false\nUPnP=false\n"
            f"Open=true\nAutoCreateUserInWhiteList=true\nMaxPlayers=4\nPauseEmpty={'true' if pause_empty else 'false'}\nMap=Muldraugh, KY\n" + reset)
        log_path = self.root / "server.log"
        log = open(log_path, "wb")
        env = dict(os.environ, LD_LIBRARY_PATH=f"{GAME}/natives:{GAME}:{GAME}/jre64/lib")
        env.pop("LD_PRELOAD", None)
        count = len(self.cores.split(","))
        process = subprocess.Popen(["taskset", "-c", self.cores, "nice", "-n", "5", str(GAME / "jre64/bin/java"), "-Xms512m", "-Xmx3072m", "-XX:+UseZGC",
            f"-XX:ActiveProcessorCount={count}", f"-XX:ParallelGCThreads={count}", "-XX:ConcGCThreads=1", "-Djava.awt.headless=true", "--enable-native-access=ALL-UNNAMED",
            "--add-exports=java.base/jdk.internal.misc=ALL-UNNAMED", f"-Duser.home={self.root / 'home'}", "-Dzomboid.steam=0", "-Djava.library.path=.:natives", "-cp", ".:projectzomboid.jar",
            "zombie.network.GameServer", f"-cachedir={cache}", "-nosteam", "-servername", "lab", "-ip", "127.0.0.1", "-port", str(port), "-udpport", str(port + 1),
            "-adminusername", "labadmin", "-adminpassword", "lab-only-password"], cwd=GAME, env=env, stdin=subprocess.DEVNULL, stdout=log, stderr=log, start_new_session=True)
        for _ in range(240):
            time.sleep(.5)
            if "SERVER STARTED" in log_path.read_text(errors="replace") or not alive(process.pid):
                break
        return {"pid": process.pid, "port": port}

    def run_lua(self, code, timeout, server=False):
        if code == "-":
            code = sys.stdin.read()
        ident = str(time.time_ns())
        # The server's REPL (lab/AtlasLab/42/media/lua/server/AtlasLabServer.lua) reads its own cache folder.
        folder = self.root / "server" / "Lua" / "atlaslab" if server else self.lua
        folder.mkdir(parents=True, exist_ok=True)
        tmp = folder / "cmd.tmp"
        tmp.write_text(f"{ident}\n{code}\n--end--\n")
        tmp.replace(folder / "cmd.txt")
        out = folder / f"out-{ident}.txt"
        deadline = time.time() + timeout
        while time.time() < deadline:
            if out.exists():
                text = out.read_text(errors="replace")
                if text.rstrip().endswith("--end--"):
                    out.unlink()
                    return text.rstrip()[:-7].rstrip()
            if not alive(self.state["server" if server else "java"]):
                sys.exit("server is not running; see server.log" if server else "game is not running; see client.log")
            time.sleep(0.05)
        sys.exit("timed out waiting for the game")

    def x(self, *argv):
        env = dict(os.environ, DISPLAY=self.state["display"])
        subprocess.run(["xdotool", *map(str, argv)], env=env, check=True)

    def pointer(self, argv):
        op, rest = argv[0], argv[1:]
        if op == "move":
            self.x("mousemove", *rest[:2])
        elif op == "click":
            self.x("mousemove", *rest[:2]); time.sleep(.35)
            button = rest[2] if len(rest) > 2 else "1"
            self.x("mousedown", button); time.sleep(.15); self.x("mouseup", button); time.sleep(.3)
        elif op == "drag":
            self.x("mousemove", *rest[:2]); time.sleep(.3); self.x("mousedown", "1"); time.sleep(.2)
            x1, y1, x2, y2 = map(int, rest[:4])
            for i in range(1, 9):
                self.x("mousemove", x1 + (x2 - x1) * i // 8, y1 + (y2 - y1) * i // 8); time.sleep(.08)
            time.sleep(.2); self.x("mouseup", "1"); time.sleep(.3)
        elif op == "wheel":
            self.x("mousemove", *rest[:2]); time.sleep(.2); self.x("click", "4" if rest[2] == "up" else "5")
        elif op == "key":
            for key in rest:
                self.x("keydown", key); time.sleep(.15); self.x("keyup", key); time.sleep(.15)
        elif op == "keydown":
            self.x("keydown", *rest)
        elif op == "keyup":
            self.x("keyup", *rest)
        elif op == "type":
            self.x("type", "--delay", "90", " ".join(rest))

    def stop(self):
        state = self.state
        names = [n for n in ("java", "server", "xvfb") if n in state]
        for name in names:
            if alive(state[name]):
                os.killpg(os.getpgid(state[name]), signal.SIGTERM)
        for _ in range(40):
            if not any(alive(state[n]) for n in names):
                break
            time.sleep(.25)
        for name in names:
            if alive(state[name]):
                os.killpg(os.getpgid(state[name]), signal.SIGKILL)
        self.state_file.unlink()
        other = running()
        if not other or other["root"] == str(self.root):
            RUNNING.unlink(missing_ok=True)


def running():
    """The lab recorded as running on this machine, if its game or server still is."""
    try:
        other = json.loads(RUNNING.read_text())
    except (OSError, ValueError):
        return None
    return other if any(alive(other[n]) for n in ("java", "server") if n in other) else None


def alive(pid):
    try:
        os.waitpid(pid, os.WNOHANG)
    except ChildProcessError:
        pass
    try:
        return pathlib.Path(f"/proc/{pid}/stat").read_text().split(")")[1].split()[0] != "Z"
    except OSError:
        return False


def unlink_others(folder, enabled):
    """Removes the links in a mods folder that name no mod of `enabled` (only links: nothing else is touched)."""
    for entry in folder.iterdir():
        if entry.is_symlink() and entry.name not in enabled:
            entry.unlink()


def link(path, target):
    if path.is_symlink() or path.exists():
        path.unlink()
    path.symlink_to(target)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--root", required=True)
    sub = parser.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("start")
    p.add_argument("--at", nargs=3, type=int, default=[10835, 10144, 0])
    p.add_argument("--zombies", type=int, default=6, choices=range(1, 7), help="sandbox Zombies (1 most, 6 none)")
    p.add_argument("--size", default="1600x900")
    p.add_argument("--font", type=int, default=2)
    p.add_argument("--no-atlas", action="store_true")
    p.add_argument("--keep", action="store_true", help="keep the existing cache")
    p.add_argument("--continue-save", action="store_true", help="load the latest save of the cache (implies --keep)")
    p.add_argument("--debug", action="store_true")
    p.add_argument("--server", action="store_true", help="also run a private dedicated server and join it")
    p.add_argument("--no-pause-empty", action="store_true", help="the server's world goes on with no player on it (PauseEmpty=false)")
    p.add_argument("--join", type=int, metavar="PORT", help="join a server already running on this port (another lab root's --server) as a second player")
    p.add_argument("--user", default="lab", help="the account name to join with (a second player needs another)")
    p.add_argument("--mod", action="append")
    p.add_argument("--cores", help="the cores the game and its server may use, as taskset -c takes them (default: the last two)")
    p = sub.add_parser("lua"); p.add_argument("code"); p.add_argument("--timeout", type=float, default=60)
    p.add_argument("--server", action="store_true", help="run it in the dedicated server's Lua (the lab's server REPL)")
    p = sub.add_parser("shot"); p.add_argument("path")
    p = sub.add_parser("x"); p.add_argument("argv", nargs="+")
    p = sub.add_parser("log"); p.add_argument("pattern", nargs="?")
    sub.add_parser("stop")
    args = parser.parse_args()
    lab = Lab(args.root)
    lab.root.mkdir(parents=True, exist_ok=True)
    if args.cmd == "start":
        lab.start(args)
    elif args.cmd == "lua":
        print(lab.run_lua(args.code, args.timeout, args.server))
    elif args.cmd == "shot":
        subprocess.run(["import", "-display", lab.state["display"], "-window", "root", args.path], check=True)
    elif args.cmd == "x":
        lab.pointer(args.argv)
    elif args.cmd == "log":
        for line in (lab.root / "client.log").read_text(errors="replace").splitlines():
            if not args.pattern or re.search(args.pattern, line):
                print(line)
    elif args.cmd == "stop":
        lab.stop()


if __name__ == "__main__":
    main()
