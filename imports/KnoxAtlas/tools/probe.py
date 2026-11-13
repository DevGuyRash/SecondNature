#!/usr/bin/env python3
"""Stage and own a disposable, stock Project Zomboid activation probe."""

import argparse
from contextlib import contextmanager, ExitStack
import fcntl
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
import zipfile

FIXTURE = Path(__file__).resolve().parents[1] / "tests/live/fixtures/KnoxAtlasProbe"
ATLAS = Path(__file__).resolve().parents[1] / "Contents/mods/KnoxAtlas"
DEFAULT_GAME = Path.home() / ".local/share/Steam/steamapps/common/ProjectZomboid/projectzomboid"
ARCHIVE_LIMITS = {"compressed_bytes": 67108864, "members": 16384, "member_bytes": 16777216, "expanded_bytes": 134217728}
MAIN = {"client": "zombie.gameStates.MainScreenState", "server": "zombie.network.GameServer"}
ROOT_MARKER = ".knoxatlas-root.json"
ROOT_PURPOSE = "KnoxAtlas disposable verification"


def write_json(path, value):
    temporary = path.with_suffix(".tmp")
    temporary.write_text(json.dumps(value, indent=2) + "\n", encoding="utf-8")
    temporary.chmod(0o600)
    temporary.replace(path)


def canonical_private_path(raw):
    path = Path(raw).expanduser().absolute()
    if any(item.is_symlink() for item in (path, *path.parents)):
        raise ValueError("disposable paths must not traverse symbolic links")
    return path.resolve()


def root_binding(root):
    root = canonical_private_path(root)
    info = root.stat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) != 0o700:
        raise ValueError("verification root must be an owned private directory with mode 0700")
    descriptor = os.open(root / ROOT_MARKER, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(descriptor, "rb") as stream:
        marker = os.fstat(stream.fileno())
        if not stat.S_ISREG(marker.st_mode) or marker.st_uid != os.getuid() or marker.st_nlink != 1 or stat.S_IMODE(marker.st_mode) != 0o600:
            raise ValueError("verification root marker must be an owned regular file with mode 0600 and one link")
        data = stream.read(8193)
    if len(data) > 8192:
        raise ValueError("verification root marker exceeds its byte limit")
    value = json.loads(data)
    expected = {"schema_version": 1, "purpose": ROOT_PURPOSE, "path": str(root),
                "device": info.st_dev, "inode": info.st_ino, "uid": info.st_uid}
    if not isinstance(value, dict) or any(type(value.get(key)) is not type(item) or value[key] != item for key, item in expected.items()):
        raise ValueError("verification root marker does not match this directory")
    nonce = value.get("nonce")
    if not isinstance(nonce, str) or len(nonce) != 64 or any(char not in "0123456789abcdef" for char in nonce):
        raise ValueError("verification root marker requires its initialization nonce")
    return {**expected, "nonce": nonce, "marker_device": marker.st_dev, "marker_inode": marker.st_ino,
            "marker_sha256": hashlib.sha256(data).hexdigest()}


def initialize_root(raw):
    root = canonical_private_path(raw)
    if root.name != "KnoxAtlas" or root.parent.name != "app-verification":
        raise ValueError("--root must end in app-verification/KnoxAtlas")
    if root.exists():
        if (root / ROOT_MARKER).exists() or (root / ROOT_MARKER).is_symlink():
            return root_binding(root)
        info = root.stat()
        if not root.is_dir() or info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) != 0o700 or any(root.iterdir()):
            raise ValueError("root initialization requires a fresh owned empty directory with mode 0700")
    else:
        root.mkdir(mode=0o700)
        root.chmod(0o700)
    info = root.stat()
    value = {"schema_version": 1, "purpose": ROOT_PURPOSE, "path": str(root),
             "device": info.st_dev, "inode": info.st_ino, "uid": info.st_uid, "nonce": secrets.token_hex(32)}
    descriptor = os.open(root / ROOT_MARKER, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    with os.fdopen(descriptor, "w", encoding="utf-8") as stream:
        os.fchmod(stream.fileno(), 0o600)
        stream.write(json.dumps(value, indent=2) + "\n")
    return root_binding(root)


def verification_root(path):
    root = next((item for item in path.parents if item.name == "KnoxAtlas" and item.parent.name == "app-verification"), None)
    if root is None or path.name == "KnoxAtlas":
        raise ValueError("disposable paths must name a strict child of app-verification/KnoxAtlas")
    if (root / ROOT_MARKER).exists() or (root / ROOT_MARKER).is_symlink() or not path.is_relative_to(Path.home().resolve()):
        return root_binding(root)
    return None


def state_path(raw):
    path = canonical_private_path(raw)
    verification_root(path)
    return path


def validate_manifest(manifest, state):
    state = private_path(state)
    if manifest["state"] != str(state) or manifest["schema_version"] != 1:
        raise ValueError("state manifest does not match this directory or supported schema")
    binding = verification_root(state)
    if manifest.get("verification_root") != binding:
        raise ValueError("state verification root identity changed")
    for raw in (*manifest.get("caches", {}).values(), manifest.get("evidence", str(state / "evidence"))):
        if verification_root(private_path(raw)) != binding:
            raise ValueError("state, caches, and evidence must share one verification root")
    if any(role not in MAIN or record.get("role") != role for role, record in manifest["processes"].items()):
        raise ValueError("process role does not match its ownership slot")
    return manifest


def load_manifest(state):
    state = private_path(state)
    return validate_manifest(json.loads((state / "probe.json").read_text()), state)


def digest(path):
    checksum = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1048576), b""):
            checksum.update(chunk)
    return checksum.hexdigest()


def tree_files(path):
    return {str(file.relative_to(path)): digest(file) for file in sorted(path.rglob("*")) if file.is_file()}


def private_path(raw):
    return state_path(raw)


def cache_path(manifest, role, state):
    return private_path(manifest.get("caches", {}).get(role, str(state / role)))


def jvm_paths(state, role):
    return tuple(private_path(state / f"{role}-{name}") for name in ("home", "tmp"))


def active_cache(cache):
    argument = f"-cachedir={cache}".encode()
    for entry in Path("/proc").iterdir():
        if not entry.name.isdigit():
            continue
        try:
            if argument in entry.joinpath("cmdline").read_bytes().split(b"\0"):
                return True
        except (FileNotFoundError, PermissionError, ProcessLookupError):
            continue
    return False


def archive_files(archive, expected):
    if not isinstance(expected, str) or len(expected) != 64 or any(char not in "0123456789abcdef" for char in expected):
        raise ValueError("archive requires its explicit frozen SHA-256")
    files, selected, names = {}, [], {}
    prefix = "KnoxAtlas/Contents/mods/KnoxAtlas/"
    with archive.open("rb") as stream:
        if os.fstat(stream.fileno()).st_size > ARCHIVE_LIMITS["compressed_bytes"]:
            raise ValueError("archive exceeds its compressed byte limit")
        checksum, compressed = hashlib.sha256(), 0
        for chunk in iter(lambda: stream.read(1048576), b""):
            compressed += len(chunk)
            if compressed > ARCHIVE_LIMITS["compressed_bytes"]:
                raise ValueError("archive exceeds its compressed byte limit")
            checksum.update(chunk)
        if checksum.hexdigest() != expected:
            raise ValueError("archive does not match its explicit frozen SHA-256")
        stream.seek(0)
        with zipfile.ZipFile(stream) as package:
            entries = package.infolist()
            if len(entries) > ARCHIVE_LIMITS["members"]:
                raise ValueError("archive exceeds its member count limit")
            declared = 0
            for info in entries:
                declared += info.file_size
                if info.file_size > ARCHIVE_LIMITS["member_bytes"] or declared > ARCHIVE_LIMITS["expanded_bytes"]:
                    raise ValueError("archive exceeds its declared expanded byte limits")
                if not info.filename.startswith(prefix):
                    continue
                raw = info.filename[len(prefix):]
                if not raw and info.is_dir():
                    continue
                relative = Path(raw)
                name = str(relative)
                mode = stat.S_IFMT(info.external_attr >> 16)
                directory = info.is_dir()
                if not raw or relative.is_absolute() or ".." in relative.parts or name == "." or "\\" in raw or info.orig_filename != info.filename or name in names:
                    raise ValueError("archive contains an unsafe or duplicate runtime path")
                if mode not in (0, stat.S_IFDIR if directory else stat.S_IFREG) or info.flag_bits & 1 or (directory and info.file_size):
                    raise ValueError("archive contains an unsupported runtime member type")
                if any(str(parent) in names and not names[str(parent)] for parent in relative.parents if str(parent) != ".") or (not directory and any(previous.startswith(name + "/") for previous in names)):
                    raise ValueError("archive runtime paths contain a file and ancestor conflict")
                names[name] = directory
                if not directory:
                    selected.append((name, info))
            if "42/mod.info" not in names or names["42/mod.info"]:
                raise ValueError("archive does not contain an Atlas mod")
            expanded = 0
            for name, info in selected:
                data = bytearray()
                with package.open(info) as member:
                    while True:
                        chunk = member.read(min(1048576, ARCHIVE_LIMITS["member_bytes"] - len(data) + 1, ARCHIVE_LIMITS["expanded_bytes"] - expanded + 1))
                        if not chunk:
                            break
                        data.extend(chunk)
                        expanded += len(chunk)
                        if len(data) > ARCHIVE_LIMITS["member_bytes"] or expanded > ARCHIVE_LIMITS["expanded_bytes"]:
                            raise ValueError("archive exceeds its actual expanded byte limits")
                if len(data) != info.file_size:
                    raise ValueError("archive member differs from its declared expanded size")
                files[name] = bytes(data)
    return files


@contextmanager
def launch_lease(state, role):
    initial = load_manifest(state)
    cache = cache_path(initial, role, state)
    path = cache / ".knoxatlas-launch.lock"
    if path.is_symlink():
        raise ValueError("cache launch lease must not be a symbolic link")
    with path.open("a") as lease:
        fcntl.flock(lease, fcntl.LOCK_EX | fcntl.LOCK_NB)
        manifest = load_manifest(state)
        if cache_path(manifest, role, state) != cache:
            raise ValueError("cache changed while acquiring its launch lease")
        record = manifest["processes"].get(role)
        if (record and owned_process(record, state)) or active_cache(cache):
            raise ValueError(f"an owned {role} cache is already running")
        yield manifest


def install_files(files, target):
    target.mkdir(parents=True)
    for name, data in files.items():
        path = target / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)


def validate_artifacts(manifest):
    for name, expected in manifest.get("runtime_files", {}).items():
        if digest(Path(manifest["game"]) / name) != expected:
            raise ValueError(f"staged runtime changed: {name}")
    if manifest.get("archive") and digest(Path(manifest["archive"])) != manifest["archive_sha256"]:
        raise ValueError("frozen archive changed")
    for role, expected in manifest.get("installed_files", {}).items():
        if tree_files(Path(manifest["caches"][role]) / "mods" / manifest["mod_id"]) != expected:
            raise ValueError(f"installed {role} mod files changed")
    graphics = manifest.get("graphics", {})
    for name, expected in graphics.get("files", {}).items():
        if digest(Path(graphics["support"]) / name) != expected:
            raise ValueError("optional VirtualGL support changed")
    for name, expected in manifest.get("source_files", {}).items():
        if digest(Path(name)) != expected:
            raise ValueError("live harness source changed after staging")


def free_port(requested=0):
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.bind(("127.0.0.1", requested))
        return sock.getsockname()[1]


def stage(args, state):
    state = private_path(state)
    destination_root_binding = verification_root(state)
    if state.exists() and any(state.iterdir()):
        raise ValueError("stage requires a fresh empty --state directory")
    game = args.game.expanduser().resolve()
    if not (game / "jre64/bin/java").is_file() or not (game / "projectzomboid.jar").is_file():
        raise ValueError("--game must contain stock jre64/bin/java and projectzomboid.jar")
    archive = getattr(args, "archive", None)
    files = archive_files(archive.expanduser().resolve(), args.archive_sha256) if archive else None
    if archive and args.subject != "atlas":
        raise ValueError("--archive requires --subject atlas")
    if args.observer and args.subject != "atlas":
        raise ValueError("--observer requires the Atlas subject")
    client = private_path(getattr(args, "cache", None) or state / "client")
    server = private_path(getattr(args, "server_cache", None) or state / "server")
    evidence = private_path(getattr(args, "evidence", None) or state / "evidence")
    paths = (client, server, evidence, *(path for role in MAIN for path in jvm_paths(state, role)))
    if any(verification_root(path) != destination_root_binding for path in paths):
        raise ValueError("state, caches, and evidence must share one verification root")
    if any(left == right or left.is_relative_to(right) or right.is_relative_to(left) for index, left in enumerate(paths) for right in paths[index + 1:]):
        raise ValueError("cache, evidence, and JVM destinations must be separate")
    for path in paths:
        if path.exists() and any(path.iterdir()):
            raise ValueError("cache and evidence destinations must be fresh and empty")
    clone = getattr(args, "clone_cache", None)
    with ExitStack() as leases:
        if clone:
            clone = private_path(clone)
            if any(path == clone or path.is_relative_to(clone) or clone.is_relative_to(path) for path in (state, *paths)):
                raise ValueError("clone source and every destination must be separate")
            owner = clone / ".knoxatlas-owner.json"
            source_owner = json.loads(owner.read_text())
            source_state = private_path(source_owner["state"])
            source = leases.enter_context(launch_lease(source_state, "client"))
            source_owner = json.loads(owner.read_text())
            if source_owner.get("state") != str(source_state) or source_owner.get("cache") != str(clone) or source_owner.get("role") != "client":
                raise ValueError("clone source ownership changed")
            if source.get("state") != str(source_state) or source.get("schema_version") != 1 or cache_path(source, "client", source_state) != clone:
                raise ValueError("clone source ownership changed")
            if any(owned_process(record, source_state) for record in source["processes"].values()):
                raise ValueError("clone source has a running owned process")
            if any(path.is_symlink() for path in clone.rglob("*")):
                raise ValueError("clone source contains a symbolic link")
        port, udp_port = free_port(args.port), free_port(args.udp_port)
        while udp_port == port:
            if args.udp_port:
                raise ValueError("--port and --udp-port must differ")
            udp_port = free_port()
        state.mkdir(parents=True, exist_ok=True)
        state.chmod(0o700)
        subject = ATLAS if args.subject == "atlas" else FIXTURE
        mod_id = "KnoxAtlas" if args.subject == "atlas" else "KnoxAtlasProbe"
        if clone:
            if client.exists():
                client.rmdir()
            shutil.copytree(clone, client)
            if (client / "mods").exists():
                shutil.rmtree(client / "mods")
            if (client / "Lua/AtlasVerify").exists():
                shutil.rmtree(client / "Lua/AtlasVerify")
    (client / "mods").mkdir(parents=True)
    (server / "Server").mkdir(parents=True)
    evidence.mkdir(parents=True, exist_ok=True)
    for path in (client, server, evidence):
        path.chmod(0o700)
    for role in MAIN:
        for path in jvm_paths(state, role):
            path.mkdir(mode=0o700, exist_ok=True)
            path.chmod(0o700)
    if files is not None:
        install_files(files, client / "mods" / mod_id)
    else:
        shutil.copytree(subject, client / "mods" / mod_id)
    (client / "mods/default.txt").write_text(
        f"VERSION = 1,\nmods\n{{\n    mod = {mod_id},\n}}\nmaps\n{{\n}}\n", encoding="utf-8"
    )
    if not clone:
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
        if files is not None:
            install_files(files, server / "mods" / mod_id)
        else:
            shutil.copytree(subject, server / "mods" / mod_id)
    if args.observer:
        observer = FIXTURE.parent / "AtlasVerify"
        for cache in (client, server) if args.server_opt_in else (client,):
            shutil.copytree(observer, cache / "mods/AtlasVerify")
        (client / "mods/default.txt").write_text((client / "mods/default.txt").read_text().replace("mod = KnoxAtlas,", "mod = KnoxAtlas,\n    mod = AtlasVerify,"))
        config_path = server / "Server/knoxatlas-probe.ini"
        config_path.write_text(config_path.read_text().replace("Mods=KnoxAtlas\n", "Mods=KnoxAtlas;AtlasVerify\n"))
    fixture_digest = hashlib.sha256()
    for name, value in sorted(tree_files(client / "mods" / mod_id).items()):
        fixture_digest.update(name.encode())
        fixture_digest.update((client / "mods" / mod_id / name).read_bytes())
    manifest = {"schema_version": 1, "game": str(game), "state": str(state),
                "port": port, "udp_port": udp_port, "fixture_sha256": fixture_digest.hexdigest(),
                "created_at": time.time(), "processes": {}, "subject": args.subject,
                "mod_id": mod_id, "server_opt_in": args.server_opt_in}
    if destination_root_binding is not None:
        manifest["verification_root"] = destination_root_binding
    manifest.update({"caches": {"client": str(client), "server": str(server)}, "evidence": str(evidence),
                     "observer": args.observer, "runtime_files": {name: digest(game / name) for name in ("projectzomboid.jar", "jre64/bin/java")},
                     "installed_files": {role: tree_files(cache / "mods" / mod_id) for role, cache in (("client", client), ("server", server)) if (cache / "mods" / mod_id).exists()}})
    if archive:
        manifest.update({"archive": str(archive.expanduser().resolve()), "archive_sha256": args.archive_sha256})
    for role, cache in (("client", client), ("server", server)):
        write_json(cache / ".knoxatlas-owner.json", {"state": str(state), "cache": str(cache), "role": role})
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
    manifest = load_manifest(state)
    if role not in MAIN or record["cache_argument"] != f"-cachedir={cache_path(manifest, role, state)}":
        raise ValueError("process record does not belong to this state's role cache")
    identity = process_identity(record["pid"])
    if identity is None or identity[2] == "Z":
        return False
    if identity[0] != record["start_ticks"] or record["cache_argument"] not in identity[1] or MAIN[record["role"]] not in identity[1]:
        raise ValueError("process identity changed; refusing to signal or replace its ownership record")
    if identity[1] != java_command(manifest, role, state):
        raise ValueError("process command differs from the exact staged launch")
    process = Path("/proc") / str(record["pid"])
    if process.stat().st_uid != os.getuid() or identity[1].count(record["cache_argument"]) != 1 or sum(part.startswith("-cachedir=") for part in identity[1]) != 1:
        raise ValueError("process user or cache identity changed")
    if process.joinpath("exe").resolve() != Path(record["exe"]) or process.joinpath("cwd").resolve() != Path(record["cwd"]):
        raise ValueError("process executable or working directory changed")
    return True


def java_command(manifest, role, state):
    game = Path(manifest["game"])
    home, temporary = jvm_paths(state, role)
    command = [str(game / "jre64/bin/java"), "-Xms512m", "-Xmx3072m", "-XX:+UseZGC",
               f"-XX:ErrorFile={state / (role + '-hs_err_pid%p.log')}",
               "--enable-native-access=ALL-UNNAMED", "--add-exports=java.base/jdk.internal.misc=ALL-UNNAMED",
               f"-Duser.home={home}", f"-Djava.io.tmpdir={temporary}",
               "-Dzomboid.steam=0", "-Dzomboid.znetlog=1", "-Djava.library.path=.:natives",
               "-XX:-OmitStackTraceInFastThrow", "-Djava.security.egd=file:/dev/urandom"]
    if role == "server":
        command.append("-Djava.awt.headless=true")
    command += ["-cp", ".:projectzomboid.jar", MAIN[role], f"-cachedir={cache_path(manifest, role, state)}", "-nosteam"]
    if role == "client":
        command += ["-modfolders", "mods", "-nosound", "-novoip"]
    else:
        admin = json.loads((state / "server-admin.json").read_text())
        command += ["-servername", "knoxatlas-probe", "-ip", "127.0.0.1",
                    "-port", str(manifest["port"]), "-udpport", str(manifest["udp_port"]),
                    "-adminusername", admin["username"], "-adminpassword", admin["password"]]
    return command


def launch(args, state, manifest, *, supervise=None, on_spawn=None, cleanup_budget=None, admitted=False):
    validate_manifest(manifest, state)
    role = args.command.removeprefix("launch-")
    if not args.dry_run and not admitted:
        with launch_lease(state, role) as current:
            return launch(args, state, current, supervise=supervise, on_spawn=on_spawn, cleanup_budget=cleanup_budget, admitted=True)
    record = manifest["processes"].get(role)
    if record and owned_process(record, state):
        raise ValueError(f"an owned {role} is already running")
    validate_artifacts(manifest)
    home, temporary = jvm_paths(state, role)
    for path in (home, temporary):
        if not path.is_dir() or path.stat().st_uid != os.getuid() or stat.S_IMODE(path.stat().st_mode) != 0o700:
            raise ValueError("owned JVM home and temporary directories must be private directories")
    command = java_command(manifest, role, state)
    public_command = list(command)
    if "-adminpassword" in public_command:
        public_command[public_command.index("-adminpassword") + 1] = "<ephemeral-test-password>"
    if args.dry_run:
        return {"argv": public_command, "cwd": manifest["game"], "cache": str(cache_path(manifest, role, state))}
    if role == "client" and not os.environ.get("DISPLAY"):
        raise ValueError("launch-client requires an owned display in DISPLAY")
    if role == "server":
        free_port(manifest["port"])
        free_port(manifest["udp_port"])
    env = {key: value for key, value in os.environ.items() if key not in {
        "JAVA_TOOL_OPTIONS", "JDK_JAVA_OPTIONS", "_JAVA_OPTIONS", "JAVA_OPTS", "CLASSPATH", "LD_PRELOAD"
    }}
    game = Path(manifest["game"])
    env.update({"HOME": str(home), "TMPDIR": str(temporary)})
    env["LD_LIBRARY_PATH"] = f"{game}:{game / 'natives'}:{game / 'jre64/lib'}"
    graphics = manifest.get("graphics", {})
    if graphics.get("backend") == "virtualgl":
        env["LD_PRELOAD"] = ":".join(str(Path(graphics["support"]) / name) for name in ("libdlfaker.so", "libvglfaker.so"))
        env["VGL_DISPLAY"] = graphics["vgl_display"]
        env["VGL_COMPRESS"] = "proxy"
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
    if on_spawn is not None:
        on_spawn(process)
    identity = process_identity(process.pid)
    if identity is None or identity[2] == "Z":
        process.wait(timeout=cleanup_budget() if cleanup_budget is not None else 10)
        raise ValueError(f"{role} exited before ownership was recorded; inspect {log}")
    record = {"pid": process.pid, "start_ticks": identity[0], "role": role,
              "cache_argument": f"-cachedir={cache_path(manifest, role, state)}", "argv": public_command,
              "stdout": str(log), "launched_at": time.time(), "exe": str(game.joinpath("jre64/bin/java").resolve()), "cwd": str(game)}
    if Path(f"/proc/{process.pid}/exe").resolve() != Path(record["exe"]):
        process.terminate()
        process.wait(timeout=cleanup_budget() if cleanup_budget is not None else 10)
        raise ValueError("launched process is not the stock runtime executable")
    manifest["processes"][role] = record
    try:
        write_json(state / "probe.json", manifest)
    except OSError:
        process.terminate()
        process.wait(timeout=cleanup_budget() if cleanup_budget is not None else 10)
        raise
    if supervise is not None:
        return supervise(process, record)
    if args.foreground:
        print(json.dumps(record, indent=2), flush=True)
        try:
            record["exit_code"] = process.wait(timeout=getattr(args, "seconds", 3600))
        except (KeyboardInterrupt, subprocess.TimeoutExpired):
            process.terminate()
            try:
                record["exit_code"] = process.wait(timeout=15)
            except subprocess.TimeoutExpired:
                process.kill()
                record["exit_code"] = process.wait(timeout=5)
            record["signal_fallback"] = True
    return record


def stop(state, manifest):
    validate_manifest(manifest, state)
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
    parser.add_argument("command", choices=["init-root", "stage", "launch-client", "launch-server", "status", "stop", "command"])
    parser.add_argument("--state", help="disposable child of a home or initialized verification root")
    parser.add_argument("--root", help="fresh owned root ending in app-verification/KnoxAtlas")
    parser.add_argument("--game", type=Path, default=DEFAULT_GAME)
    parser.add_argument("--cache", type=Path, help="fresh explicit disposable client cache")
    parser.add_argument("--server-cache", type=Path)
    parser.add_argument("--evidence", type=Path)
    parser.add_argument("--clone-cache", type=Path, help="stopped cache created by this probe")
    parser.add_argument("--archive", type=Path)
    parser.add_argument("--archive-sha256")
    parser.add_argument("--seconds", type=float, default=3600)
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
        if args.command == "init-root":
            if not args.root or args.state:
                raise ValueError("init-root requires --root and does not accept --state")
            print(json.dumps(initialize_root(args.root), indent=2))
            return
        if not args.state or args.root:
            raise ValueError("this command requires --state and does not accept --root")
        state = private_path(args.state)
        if args.command == "stage":
            if args.dry_run:
                raise ValueError("stage itself does not launch anything; --dry-run applies to launch commands")
            result = stage(args, state)
        else:
            manifest = load_manifest(state)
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
    except (OSError, ValueError, KeyError, TypeError, AttributeError, subprocess.SubprocessError, zipfile.BadZipFile) as failure:
        parser.exit(1, f"probe: {failure}\n")


if __name__ == "__main__":
    main()
