#!/usr/bin/env python3
"""Drive a frozen Atlas archive with normal input on a private owned X display."""

import argparse
from contextlib import ExitStack
import fcntl
import importlib.util
import json
import os
from pathlib import Path
import secrets
import shutil
import signal
import stat
import subprocess
import time
import zipfile

import menu_readiness

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("atlas_probe", ROOT / "tools/probe.py")
PROBE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PROBE)
JAR_PIN = "3c4a7c5f149d784758c6fb5f8fa85f3a21d572e38bc081400e89035f8120d287"
INPUTS = {"resize", "click", "right", "move", "double", "control", "key", "type", "type-file", "scroll", "drag", "quitclick", "quitkey"}


class StartupNotReady(ValueError):
    pass


class WindowGeometryError(ValueError):
    def __init__(self, geometry):
        self.geometry = geometry
        super().__init__("the complete game window must fit inside the owned display: " + json.dumps(geometry, sort_keys=True))


def digest(path):
    return PROBE.digest(path)


def load(state):
    manifest = json.loads((state / "probe.json").read_text())
    if manifest["state"] != str(state) or manifest["schema_version"] != 1:
        raise ValueError("state identity does not match this directory")
    return manifest


def stage(args, state):
    if not args.game or not args.archive or not args.cache or not args.evidence:
        raise ValueError("stage requires --game, --cache, --archive, --archive-sha256, and --evidence")
    game = args.game.expanduser().resolve()
    if digest(game / "projectzomboid.jar") != args.expected_jar_sha256:
        raise ValueError("game JAR does not match --expected-jar-sha256")
    support = None
    if args.support:
        support = args.support.expanduser().resolve()
        if not args.vgl_display:
            raise ValueError("--support requires the explicit VirtualGL --vgl-display")
        for name in ("libdlfaker.so", "libvglfaker.so"):
            if not (support / name).is_file():
                raise ValueError("--support must contain the system VirtualGL preload libraries")
    args.subject = "atlas"
    args.port = args.port or 0
    args.udp_port = args.udp_port or 0
    manifest = PROBE.stage(args, state)
    manifest.update({"game_jar_sha256": args.expected_jar_sha256,
                     "source_files": {str(path): digest(path) for path in (ROOT / "tools/probe.py", Path(__file__).resolve(), Path(__file__).with_name("readback.py"), Path(__file__).with_name("menu_readiness.py"))},
                     "graphics": {"backend": "virtualgl" if support else "xvfb"}})
    if args.observer:
        manifest["observer_files"] = PROBE.tree_files(Path(manifest["caches"]["client"]) / "mods/AtlasVerify")
    if support:
        manifest["graphics"].update({"support": str(support), "vgl_display": args.vgl_display,
                                     "files": {name: digest(support / name) for name in ("libdlfaker.so", "libvglfaker.so")}})
    PROBE.write_json(state / "probe.json", manifest)
    return manifest


def install(args, state):
    initial = load(state)
    caches = {role: PROBE.cache_path(initial, role, state) for role in initial["installed_files"]}
    with ExitStack() as leases:
        for role in sorted(caches):
            leases.enter_context(PROBE.launch_lease(state, role))
        manifest = load(state)
        if {role: PROBE.cache_path(manifest, role, state) for role in manifest["installed_files"]} != caches:
            raise ValueError("installed caches changed while acquiring their launch leases")
        return install_owned(args, state, manifest)


def install_owned(args, state, manifest):
    if not (state / "finish.json").exists():
        raise ValueError("finish the previous normal Quit and closed readback before installing")
    if any(PROBE.owned_process(record, state) for record in manifest["processes"].values()):
        raise ValueError("native Quit must finish before archive installation")
    PROBE.validate_artifacts(manifest)
    archive = args.archive.expanduser().resolve()
    files = PROBE.archive_files(archive, args.archive_sha256)
    replacements = []
    token = str(time.time_ns()) + "-" + secrets.token_hex(6)
    snapshot = Path(manifest["evidence"]) / ("completed-" + manifest["archive_sha256"][:12] + "-" + token)
    for role in manifest["installed_files"]:
        cache = PROBE.cache_path(manifest, role, state)
        target, staging, backup = cache / "mods/KnoxAtlas", cache / "mods/KnoxAtlas.staging", cache / ("mods/KnoxAtlas.previous-" + token)
        if not target.is_dir() or target.is_symlink() or any(path.exists() or path.is_symlink() for path in (staging, backup)):
            raise ValueError("archive replacement requires intact targets and unused staging paths")
        replacements.append((role, target, staging, backup))
    names = ("probe.json", "display.json", "launch.json", "result.json", "finish.json")
    previous = {name: (state / name).read_bytes() for name in names if (state / name).exists()}
    snapshot.mkdir(mode=0o700)
    swapped = []
    try:
        for name, data in previous.items():
            (snapshot / name).write_bytes(data)
            (snapshot / name).chmod(0o600)
        for _, _, staging, _ in replacements:
            PROBE.install_files(files, staging)
        for role, target, staging, backup in replacements:
            target.rename(backup)
            swapped.append((target, backup))
            staging.rename(target)
            manifest["installed_files"][role] = PROBE.tree_files(target)
        manifest["process_history"] = manifest.get("process_history", []) + list(manifest["processes"].values())
        manifest.update({"processes": {}, "archive": str(archive), "archive_sha256": args.archive_sha256})
        PROBE.write_json(state / "probe.json", manifest)
        for name in names[1:]:
            (state / name).unlink(missing_ok=True)
    except BaseException as failure:
        errors = []
        for target, backup in reversed(swapped):
            try:
                if target.exists():
                    shutil.rmtree(target)
                backup.rename(target)
            except OSError as error:
                errors.append(str(error))
        for _, _, staging, _ in replacements:
            try:
                if staging.exists():
                    shutil.rmtree(staging)
            except OSError as error:
                errors.append(str(error))
        for name, data in previous.items():
            try:
                (state / name).write_bytes(data)
                (state / name).chmod(0o600)
            except OSError as error:
                errors.append(str(error))
        try:
            shutil.rmtree(snapshot)
            (state / "probe.tmp").unlink(missing_ok=True)
        except OSError as error:
            errors.append(str(error))
        if errors:
            raise ValueError("archive replacement rollback needs inspection: " + "; ".join(errors)) from failure
        raise
    for _, _, _, backup in replacements:
        shutil.rmtree(backup)
    return {"archive_sha256": args.archive_sha256, "preserved_native_cache": True, "previous_evidence": str(snapshot)}


def check_deadlines(launch, *, quit_action=False):
    for clock, now in (("epoch", time.time()), ("monotonic", time.monotonic())):
        started = launch["started_" + clock]
        for phase in ("optional", "quit", "cleanup"):
            if launch[phase + "_" + clock] != started + launch[phase + "_seconds"]:
                raise ValueError("fixed launch deadline changed")
        if now < started - 1 or now >= launch[("quit" if quit_action else "optional") + "_" + clock]:
            raise ValueError("normal Quit deadline reached" if quit_action else "optional-work deadline reached; use normal Quit")
    return min(launch[("quit" if quit_action else "optional") + "_" + clock] - now for clock, now in (("epoch", time.time()), ("monotonic", time.monotonic())))


def cleanup_remaining(launch):
    return max(0, min(launch["cleanup_epoch"] - time.time(), launch["cleanup_monotonic"] - time.monotonic()))


def native(argv, env, *, timeout=10):
    if "__ATLAS_DEADLINE_EPOCH" in env:
        timeout = min(timeout, float(env["__ATLAS_DEADLINE_EPOCH"]) - time.time(), float(env["__ATLAS_DEADLINE_MONOTONIC"]) - time.monotonic())
        if timeout <= 0:
            raise ValueError("fixed action deadline reached")
    return subprocess.run(list(map(str, argv)), env=env, stdin=subprocess.DEVNULL, capture_output=True,
                          text=True, check=True, timeout=max(0.01, timeout))


def file_identity(path):
    item = path.stat()
    if path.is_symlink() or item.st_uid != os.getuid():
        raise ValueError("owned resource user or link identity changed")
    return [item.st_dev, item.st_ino]


def display_server(display):
    record = display["xvfb"]
    identity = PROBE.process_identity(record["pid"])
    proc = Path("/proc") / str(record["pid"])
    if not identity or identity[2] == "Z" or identity[0] != record["start_ticks"] or identity[1] != record["argv"]:
        raise ValueError("owned Xvfb process identity changed")
    if proc.stat().st_uid != os.getuid() or proc.joinpath("exe").resolve() != Path(record["exe"]) or proc.joinpath("cwd").resolve() != Path(record["cwd"]):
        raise ValueError("owned Xvfb executable or directory changed")
    return record


def owned(state, *, quit_action=False, startup_deadline=None):
    manifest = load(state)
    launch = json.loads((state / "launch.json").read_text())
    remaining = check_deadlines(launch, quit_action=quit_action)
    record = manifest["processes"].get("client")
    if not record or not PROBE.owned_process(record, state):
        raise ValueError("the owned client is not running")
    if digest(state / "launch.json") != record["launch_sha256"]:
        raise ValueError("launch or deadlines changed after process admission")
    PROBE.validate_artifacts(manifest)
    cache = PROBE.cache_path(manifest, "client", state)
    mods = sorted(path.name for path in (cache / "mods").iterdir() if path.is_dir())
    if mods != (["AtlasVerify", "KnoxAtlas"] if manifest["observer"] else ["KnoxAtlas"]):
        raise ValueError("selected mod directories changed")
    if manifest["observer"] and PROBE.tree_files(cache / "mods/AtlasVerify") != manifest["observer_files"]:
        raise ValueError("observer files changed")
    display = json.loads((state / "display.json").read_text())
    display_server(display)
    authority = Path(display["XAUTHORITY"])
    if file_identity(authority) != display["authority_identity"] or digest(authority) != display["authority_sha256"] or stat.S_IMODE(authority.stat().st_mode) != 0o600:
        raise ValueError("private display authority changed")
    lock_path = Path(display["lock"])
    if file_identity(lock_path) != display["lock_identity"] or int(lock_path.read_text().strip()) != display["xvfb"]["pid"]:
        raise ValueError("owned display lock changed")
    socket = Path(display["socket"])
    if file_identity(socket) != display["socket_identity"] or not stat.S_ISSOCK(socket.stat().st_mode):
        raise ValueError("private display socket changed")
    process_env = dict(item.split(b"=", 1) for item in Path(f"/proc/{record['pid']}/environ").read_bytes().split(b"\0") if b"=" in item)
    for key in ("DISPLAY", "XAUTHORITY"):
        if process_env.get(key.encode(), b"").decode() != display[key]:
            raise ValueError("client display or authority changed")
    env = dict(os.environ, **{key: display[key] for key in ("DISPLAY", "XAUTHORITY")})
    phase = "quit" if quit_action else "optional"
    env.update({"__ATLAS_DEADLINE_EPOCH": str(launch[phase + "_epoch"]), "__ATLAS_DEADLINE_MONOTONIC": str(launch[phase + "_monotonic"])})
    if startup_deadline is not None:
        env["__ATLAS_DEADLINE_MONOTONIC"] = str(min(float(env["__ATLAS_DEADLINE_MONOTONIC"]), startup_deadline))
        env["__ATLAS_DEADLINE_EPOCH"] = str(min(float(env["__ATLAS_DEADLINE_EPOCH"]), time.time() + max(0, startup_deadline - time.monotonic())))
    try:
        visibility = ["--onlyvisible"] if startup_deadline is not None else []
        matches = native(["xdotool", "search", *visibility, "--all", "--pid", record["pid"], "--name", "^Project Zomboid$"], env, timeout=min(10, remaining)).stdout.splitlines()
    except subprocess.CalledProcessError as failure:
        if display.get("window") or failure.returncode != 1 or failure.stdout != "" or failure.stderr != "":
            raise
        matches = []
    if len(matches) != 1:
        if not matches and not display.get("window"):
            raise StartupNotReady("expected one window matching both exact PID and title")
        raise ValueError("expected one window matching both exact PID and title")
    window = matches[0]
    if native(["xdotool", "getwindowpid", window], env, timeout=min(10, remaining)).stdout.strip() != str(record["pid"]):
        raise ValueError("window PID does not match client ownership")
    if display.get("window") and display["window"] != window:
        raise ValueError("owned game window changed")
    if not display.get("window"):
        display["window"] = window
        PROBE.write_json(state / "display.json", display)
    return manifest, record, env, window


def geometry(env, window, launch):
    text = native(["xdotool", "getwindowgeometry", "--shell", window], env).stdout
    result = {key: int(value) for key, value in (line.split("=", 1) for line in text.splitlines() if "=" in line) if key in {"X", "Y", "WIDTH", "HEIGHT"}}
    return check_geometry(result, launch)


def check_geometry(result, launch):
    if (not isinstance(result, dict) or set(result) != {"X", "Y", "WIDTH", "HEIGHT"}
            or any(type(value) is not int for value in result.values()) or result["X"] < 0 or result["Y"] < 0
            or result["WIDTH"] < 640 or result["HEIGHT"] < 480
            or result["X"] + result["WIDTH"] > launch["width"] or result["Y"] + result["HEIGHT"] > launch["height"]):
        raise WindowGeometryError(result)
    return result


def capture_output(value):
    if value is None:
        return {"type": "NoneType", "value": None}
    if isinstance(value, (str, bytes)):
        data = {"type": type(value).__name__, "length": len(value), "truncated": len(value) > 8192}
        data["text" if isinstance(value, str) else "hex"] = value[:8192] if isinstance(value, str) else value[:8192].hex()
        return data
    raise TypeError("capture output must be text, bytes, or None")


def capture_frame(manifest, record, env, window, launch, frame, *, quit_action=False, expected_geometry=None, before=None):
    evidence = Path(manifest["evidence"])
    if frame.parent.resolve() != evidence or frame.exists() or frame.suffix != ".png":
        raise ValueError("capture must be a fresh PNG directly inside the evidence directory")
    before = geometry(env, window, launch) if before is None else before
    metadata = {"pid": record["pid"], "start_ticks": record["start_ticks"], "window": window,
                "launch_sha256": record["launch_sha256"], "geometry": before}
    if expected_geometry is not None:
        metadata["expected_geometry"] = expected_geometry
    stage = "import"
    try:
        native(["import", "-window", window, frame], env, timeout=min(10, check_deadlines(launch, quit_action=quit_action)))
        stage = "identify"
        dimensions = native(["identify", "-format", "%w %h", frame], env).stdout.split()
        metadata["dimensions"] = dimensions
        stage = "frame_digest"
        metadata["frame_sha256"] = digest(frame)
        stage = "after_geometry"
        try:
            after = geometry(env, window, launch)
        except WindowGeometryError as failure:
            metadata["after_geometry"] = failure.geometry
            metadata["verified"] = False
            metadata["error"] = str(failure)
            PROBE.write_json(frame.with_suffix(".json"), metadata)
            raise
        metadata["after_geometry"] = after
        stable = dimensions == [str(before["WIDTH"]), str(before["HEIGHT"])] and after == before
        metadata["verified"] = stable and (expected_geometry is None or before == expected_geometry)
        PROBE.write_json(frame.with_suffix(".json"), metadata)
        stage = "verify_geometry"
        if not stable:
            raise StartupNotReady("preframe dimensions or geometry changed")
        if not metadata["verified"]:
            raise StartupNotReady("initial preframe differs from the recorded layout")
        return before
    except (OSError, ValueError, subprocess.SubprocessError) as failure:
        diagnostic = {**metadata, "stage": stage, "error_type": type(failure).__name__, "error": str(failure)}
        if isinstance(failure, (subprocess.CalledProcessError, subprocess.TimeoutExpired)):
            diagnostic.update({"argv": failure.cmd, "stdout": capture_output(failure.stdout), "stderr": capture_output(failure.stderr)})
            if isinstance(failure, subprocess.CalledProcessError):
                diagnostic["returncode"] = failure.returncode
        path = frame.with_suffix(".failure.json")
        with os.fdopen(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600), "w", encoding="utf-8") as output:
            output.write(json.dumps(diagnostic, indent=2) + "\n")
        failure.capture_failure = diagnostic
        failure.capture_failure_path = path
        raise


def startup_launch(state, previous_launch_sha256):
    try:
        launch_sha = digest(state / "launch.json")
    except FileNotFoundError as failure:
        if failure.filename != str(state / "launch.json"):
            raise
        raise StartupNotReady("foreground launch is not yet admitted") from failure
    if launch_sha == previous_launch_sha256:
        raise StartupNotReady("foreground launch is not yet admitted")
    with (state / "input.lock").open("a") as lease:
        try:
            fcntl.flock(lease, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as failure:
            raise StartupNotReady("foreground launch still holds its admission lease") from failure
        if digest(state / "launch.json") != launch_sha:
            raise ValueError("launch changed during startup admission")
        return launch_sha


def startup_frame(state, expected_geometry, deadline, launch_sha):
    if digest(state / "launch.json") != launch_sha:
        raise ValueError("admitted startup launch changed")
    with (state / "input.lock").open("a") as lease:
        fcntl.flock(lease, fcntl.LOCK_EX | fcntl.LOCK_NB)
        manifest, record, env, window = owned(state, startup_deadline=deadline)
        if (state / "held-input.json").exists():
            raise ValueError("release matching held input before any new capture or action")
        launch = json.loads((state / "launch.json").read_text())
        frame = Path(manifest["evidence"]) / ("ready-" + str(time.time_ns()) + ".png")
        before = geometry(env, window, launch)
        if before != expected_geometry:
            raise StartupNotReady("initial window differs from the recorded layout")
        capture_frame(manifest, record, env, window, launch, frame, expected_geometry=expected_geometry, before=before)
        current = owned(state, startup_deadline=deadline)
        if current[1] != record or current[3] != window or digest(state / "launch.json") != launch_sha:
            raise ValueError("input ownership changed")
        return frame


def drive(args, state):
    quit_action = args.command in {"quitclick", "quitkey", "release"}
    work_deadline = getattr(args, "work_deadline_monotonic", None) if getattr(args, "menu_readiness", None) is not None else None
    manifest, record, env, window = owned(state, quit_action=quit_action, startup_deadline=work_deadline)
    launch = json.loads((state / "launch.json").read_text())
    launch_sha = digest(state / "launch.json")
    held_path = state / "held-input.json"
    evidence = Path(manifest["evidence"])
    expected_geometry = getattr(args, "expected_geometry", None)
    menu_plan = getattr(args, "menu_readiness", None)
    menu_journal = getattr(args, "menu_journal", None)
    menu_action = getattr(args, "menu_action", None)
    required = None
    menu_receipt = None
    if any(value is not None for value in (menu_plan, menu_journal, menu_action)):
        if menu_plan is None or menu_journal is None or menu_action is None:
            raise ValueError("menu readiness requires its plan, original journal, and action index")
        required = menu_readiness.gate(menu_plan, menu_journal, menu_action, getattr(args, "menu_journal_name", None))
        if required.binding["input"] != {"command": args.command, "value": args.value, "xy": args.xy}:
            raise ValueError("menu readiness action differs from its original journal input")
        planned_geometry = [required.binding["geometry"][key] for key in ("X", "Y", "WIDTH", "HEIGHT")]
        if expected_geometry is not None and expected_geometry != planned_geometry:
            raise ValueError("menu readiness cannot replace the existing recorded geometry requirement")
        expected_geometry = planned_geometry
    if expected_geometry is not None:
        if args.command not in INPUTS or len(expected_geometry) != 4:
            raise ValueError("expected geometry requires one input and four recorded geometry integers")
        expected_geometry = check_geometry(dict(zip(("X", "Y", "WIDTH", "HEIGHT"), expected_geometry)), launch)

    def held():
        value = json.loads(held_path.read_text()) if held_path.exists() else None
        if value and any(value[key] != expected for key, expected in (("pid", record["pid"]), ("start_ticks", record["start_ticks"]), ("window", window), ("launch_sha256", launch_sha))):
            raise ValueError("held input belongs to a different launch or window")
        return value

    def xdo(*parts, timeout=10):
        release = parts[0] in {"keyup", "mouseup"}
        if required is not None and not release:
            menu_remaining()
        current = owned(state, quit_action=quit_action or release,
                        startup_deadline=time.monotonic() + menu_remaining() if required is not None and not release else None)
        if current[1]["pid"] != record["pid"] or current[3] != window:
            raise ValueError("input ownership changed")
        remaining = check_deadlines(launch, quit_action=quit_action or release)
        current_env = current[2]
        if required is not None and not release:
            current_env = bounded_env(current_env)
        pair = ["mouse" if parts[0] in {"mousedown", "mouseup"} else "key", str(parts[1])] if parts[0] in {"mousedown", "mouseup", "keydown", "keyup"} else None
        value = held()
        if release:
            if not value or pair not in value["held"]:
                raise ValueError("release requires a matching held-input stamp")
            time.sleep(max(0, 0.18 - (time.monotonic() - value["down_monotonic"]["/".join(pair)])))
        elif pair:
            value = value or {"pid": record["pid"], "start_ticks": record["start_ticks"], "window": window, "launch_sha256": launch_sha, "held": [], "down_monotonic": {}}
            if pair in value["held"]:
                raise ValueError("input already held")
            value["held"].append(pair)
            value["down_monotonic"]["/".join(pair)] = time.monotonic()
            PROBE.write_json(held_path, value)
        if parts[0] != "windowfocus" and native(["xdotool", "getwindowfocus"], current_env, timeout=min(10, remaining)).stdout.strip() != window:
            raise ValueError("owned window does not have focus")
        if required is not None and not release and parts[0] != "windowfocus" and geometry(current_env, window, launch) != before:
            raise ValueError("menu readiness geometry changed before input")
        result = native(["xdotool", *parts], current_env, timeout=min(timeout, remaining))
        if release:
            value["held"].remove(pair)
            del value["down_monotonic"]["/".join(pair)]
            if value["held"]:
                PROBE.write_json(held_path, value)
            else:
                held_path.unlink()
        return result

    def release_all():
        value = held()
        if value:
            for kind, key in reversed(value["held"][:]):
                xdo("mouseup" if kind == "mouse" else "keyup", key)

    if args.command == "release":
        if not held():
            raise ValueError("no owned input is held")
        release_all()
        return {"completed": "release", "pid": record["pid"], "window": window}
    if held():
        raise ValueError("release matching held input before any new capture or action")
    before = geometry(env, window, launch)
    if args.command == "doctor":
        return {"pid": record["pid"], "start_ticks": record["start_ticks"], "window": window, "geometry": before,
                "archive_sha256": manifest["archive_sha256"], "observer": manifest["observer"], "deadline_seconds": check_deadlines(launch)}
    if args.command not in INPUTS | {"shot"}:
        raise ValueError("unsupported input operation")
    def menu_remaining():
        remaining = check_deadlines(launch)
        for clock, now in (("epoch", time.time()), ("monotonic", time.monotonic())):
            limit = getattr(args, "work_deadline_" + clock, None)
            if limit is not None:
                remaining = min(remaining, limit - now)
        if remaining <= 0:
            raise ValueError("menu readiness reached the existing work deadline")
        return remaining

    def bounded_env(current_env):
        remaining = menu_remaining()
        return {**current_env,
                "__ATLAS_DEADLINE_EPOCH": str(min(float(current_env["__ATLAS_DEADLINE_EPOCH"]), time.time() + remaining)),
                "__ATLAS_DEADLINE_MONOTONIC": str(min(float(current_env["__ATLAS_DEADLINE_MONOTONIC"]), time.monotonic() + remaining))}

    def menu_capture(final):
        current = owned(state, startup_deadline=time.monotonic() + menu_remaining())
        if current[1] != record or current[3] != window or digest(state / "launch.json") != launch_sha:
            raise ValueError("menu readiness input ownership changed")
        if held_path.exists():
            raise ValueError("release matching held input before menu readiness capture")
        frame = evidence / (("pre-" if final else "menu-") + str(time.time_ns()) + "-" + args.command + ".png")
        captured_geometry = capture_frame(manifest, record, bounded_env(current[2]), window, launch, frame,
                                          expected_geometry=expected_geometry)
        current = owned(state, startup_deadline=time.monotonic() + menu_remaining())
        if current[1] != record or current[3] != window or digest(state / "launch.json") != launch_sha:
            raise ValueError("menu readiness input ownership changed")
        return frame, captured_geometry

    if expected_geometry is None or required is not None:
        xdo("windowfocus", "--sync", window)
    if required is not None:
        menu_receipt = evidence / ("menu-readiness-" + str(time.time_ns()) + ".json")
        report = {"schema": 1, "binding": required.binding, "policy": menu_readiness.POLICY,
                  "stability_seconds": menu_readiness.STABILITY_SECONDS, "status": "blocked", "observations": [],
                  "identity": {"pid": record["pid"], "start_ticks": record["start_ticks"], "window": window, "launch_sha256": launch_sha}}
        try:
            frame, before = menu_readiness.admit(required, menu_capture, menu_remaining, report["observations"])
            report["status"] = "admitted"
            report["admitted_frame"] = str(frame)
            report["admitted_frame_sha256"] = digest(frame)
        except BaseException as failure:
            report["error"] = str(failure)
            raise
        finally:
            with menu_receipt.open("x", encoding="utf-8") as output:
                json.dump(report, output, indent=2)
                output.write("\n")
            menu_receipt.chmod(0o600)
    else:
        frame = evidence / (args.value if args.command == "shot" else "pre-" + str(time.time_ns()) + "-" + args.command + ".png")
        capture_frame(manifest, record, env, window, launch, frame, quit_action=quit_action, before=before, expected_geometry=expected_geometry)
    if expected_geometry is not None and required is None:
        xdo("windowfocus", "--sync", window)

    def point(values):
        if len(values or []) != 2:
            raise ValueError("input requires two window-relative coordinates")
        x, y = values
        if not 0 <= x < before["WIDTH"] or not 0 <= y < before["HEIGHT"]:
            raise ValueError("input coordinate lies outside the owned window")
        xdo("mousemove", before["X"] + x, before["Y"] + y)

    try:
        if args.command == "resize":
            if len(args.xy or []) != 2 or not 640 <= args.xy[0] <= launch["width"] or not 480 <= args.xy[1] <= launch["height"]:
                raise ValueError("resize must fit the owned display")
            xdo("windowsize", "--sync", window, *args.xy)
        elif args.command in {"click", "right", "move", "double", "control", "quitclick"}:
            xy = args.xy
            if args.command == "control":
                if not manifest["observer"]:
                    raise ValueError("control lookup requires the explicit observer lane")
                report = json.loads((PROBE.cache_path(manifest, "client", state) / "Lua/AtlasVerify/controls.json").read_text())
                rows = [row for row in report["controls"] if row.get("visible") is not False and args.value in {row.get("title"), row.get("text"), row.get("path")}]
                if len(rows) != 1:
                    raise ValueError("expected one named observer control")
                xy = [int(rows[0]["x"] + rows[0]["width"] / 2), int(rows[0]["y"] + rows[0]["height"] / 2)]
            point(xy)
            if args.command != "move":
                for _ in range(2 if args.command == "double" else 1):
                    xdo("mousedown", "3" if args.command == "right" else "1")
                    time.sleep(args.duration)
                    release_all()
        elif args.command in {"key", "quitkey"}:
            if not args.value or len(args.value) > 128:
                raise ValueError("key requires a bounded key chord")
            for key in args.value.split("+"):
                xdo("keydown", key)
            time.sleep(args.duration)
        elif args.command in {"type", "type-file"}:
            value = args.value
            if args.command == "type-file":
                path = Path(value).resolve()
                if not path.is_relative_to(state) or path.is_symlink() or path.stat().st_mode & 0o077 or path.stat().st_size > 4096:
                    raise ValueError("private text requires a bounded owned mode-600 file")
                xdo("type", "--clearmodifiers", "--delay", "60", "--file", path, timeout=5 + path.stat().st_size * 0.06)
            else:
                if not value or len(value) > 4096:
                    raise ValueError("text input must contain 1 to 4096 characters")
                xdo("type", "--clearmodifiers", "--delay", "60", value, timeout=5 + len(value) * 0.06)
        elif args.command == "scroll":
            if not 1 <= int(args.value) <= 15:
                raise ValueError("scroll repeat must be between 1 and 15")
            for _ in range(int(args.value)):
                xdo("mousedown", "5" if args.down else "4")
                time.sleep(args.duration)
                release_all()
        elif args.command == "drag":
            if len(args.xy or []) != 4:
                raise ValueError("drag requires four coordinates")
            point(args.xy[:2])
            xdo("mousedown", "1")
            time.sleep(args.duration)
            point(args.xy[2:])
            time.sleep(args.duration)
    finally:
        release_all()
    action = {"at": time.time(), "command": args.command, "pid": record["pid"], "start_ticks": record["start_ticks"], "window": window,
              "launch_sha256": launch_sha, "preframe": str(frame), "preframe_sha256": digest(frame), "geometry": before,
              "value": "<owned private file>" if args.command == "type-file" else args.value, "xy": args.xy,
              "normal_quit_seconds_remaining": check_deadlines(launch, quit_action=True)}
    if menu_receipt is not None:
        action["menu_readiness"] = {"path": str(menu_receipt), "sha256": digest(menu_receipt)}
    with (evidence / "actions.jsonl").open("a") as output:
        output.write(json.dumps(action) + "\n")
    return {"completed": args.command, "pid": record["pid"], "window": window, "preframe": str(frame)}


class OwnerCancelled(ValueError):
    def __init__(self, signum):
        self.signum = signum
        super().__init__("foreground owner cancelled by " + signal.Signals(signum).name)


def launch(args, state):
    with PROBE.launch_lease(state, "client") as manifest, (state / "input.lock").open("a") as admission:
        fcntl.flock(admission, fcntl.LOCK_EX | fcntl.LOCK_NB)
        cancellation = {"signal": None}
        def cancel(signum, frame):
            if cancellation["signal"] is None:
                cancellation["signal"] = signum
        previous = {signum: signal.signal(signum, cancel) for signum in (signal.SIGTERM, signal.SIGHUP, signal.SIGINT)}
        try:
            return launch_owned(args, state, manifest, admission, cancellation)
        finally:
            for signum, handler in previous.items():
                signal.signal(signum, handler)


def launch_owned(args, state, manifest, admission, cancellation):
    PROBE.validate_artifacts(manifest)
    if (state / "launch.json").exists():
        if not (state / "finish.json").exists():
            raise ValueError("finish the earlier launch before another run")
        old = Path(manifest["evidence"]) / ("launch-" + str(time.time_ns()) + "-" + secrets.token_hex(6))
        old.mkdir()
        for name in ("launch.json", "display.json", "result.json", "finish.json"):
            shutil.move(state / name, old / name)
    for name in ("Xvfb", "xauth", "xdotool", "import", "identify"):
        if not shutil.which(name):
            raise ValueError(f"missing developer executable: {name}")
    if not 0 < args.optional_seconds < args.quit_seconds < args.cleanup_seconds <= 86400:
        raise ValueError("require 0 < optional < quit < cleanup seconds <= 86400")
    display_number = next((number for number in range(90, 200) if not Path(f"/tmp/.X11-unix/X{number}").exists() and not Path(f"/tmp/.X{number}-lock").exists()), None)
    if display_number is None:
        raise ValueError("no unused private X display number")
    run = state / ("display-" + secrets.token_hex(6))
    authority = run / "authority"
    display_name = f":{display_number}"
    env = {key: value for key, value in os.environ.items() if key not in {"DISPLAY", "XAUTHORITY", "LD_PRELOAD", "JAVA_TOOL_OPTIONS", "JDK_JAVA_OPTIONS", "_JAVA_OPTIONS", "JAVA_OPTS", "CLASSPATH"}}
    env.update({"DISPLAY": display_name, "XAUTHORITY": str(authority)})
    command = [shutil.which("Xvfb"), display_name, "-screen", "0", f"{args.width}x{args.height}x24", "-nolisten", "tcp", "-auth", str(authority)]
    socket = Path(f"/tmp/.X11-unix/X{display_number}")
    lock_path = Path(f"/tmp/.X{display_number}-lock")
    started_epoch, started_mono = time.time(), time.monotonic()
    clock = {"started_epoch": started_epoch, "started_monotonic": started_mono, "width": args.width, "height": args.height}
    for phase in ("optional", "quit", "cleanup"):
        seconds = getattr(args, phase + "_seconds")
        clock.update({phase + "_seconds": seconds, phase + "_epoch": started_epoch + seconds, phase + "_monotonic": started_mono + seconds})
    result = {"normal_exit": False, "timed_out": False}
    process, xvfb, display = None, None, None
    spawned, xvfb_start = None, None

    def check_cancelled():
        if cancellation["signal"] is not None:
            raise OwnerCancelled(cancellation["signal"])

    def remember(child):
        nonlocal process, spawned
        process = child
        identity = PROBE.process_identity(child.pid)
        if identity:
            spawned = {"pid": child.pid, "start_ticks": identity[0], "role": "client", "cache_argument": f"-cachedir={PROBE.cache_path(manifest, 'client', state)}",
                       "exe": str(Path(manifest["game"]).joinpath("jre64/bin/java").resolve()), "cwd": manifest["game"]}

    def remaining(maximum=5):
        return min(maximum, cleanup_remaining(clock))

    def cleanup(child, name, verify):
        try:
            if child is not None and child.poll() is None:
                verify()
                if name == "game":
                    result["signal_fallback"] = True
                    result["normal_exit"] = False
                child.terminate()
                try:
                    child.wait(timeout=remaining(10 if name == "game" else 5))
                except subprocess.TimeoutExpired:
                    child.kill()
                    child.wait(timeout=remaining())
            result[name + "_exit_code"] = child.poll() if child is not None else None
        except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as failure:
            result.setdefault("cleanup_errors", []).append(name + ": " + str(failure))

    def verify_game():
        if not spawned or not PROBE.owned_process(spawned, state):
            raise ValueError("owned game identity unavailable during cleanup")

    def verify_display():
        if display is not None:
            display_server(display)
        else:
            identity = PROBE.process_identity(xvfb.pid)
            proc = Path("/proc") / str(xvfb.pid)
            if not identity or identity[0] != xvfb_start or identity[1] != command or proc.stat().st_uid != os.getuid() or proc.joinpath("exe").resolve() != Path(command[0]).resolve() or proc.joinpath("cwd").resolve() != run:
                raise ValueError("owned Xvfb identity unavailable during cleanup")

    try:
        check_cancelled()
        run.mkdir(mode=0o700)
        authority.touch(mode=0o600)
        PROBE.write_json(state / "launch.json", clock)
        native(["xauth", "-f", authority, "add", display_name, ".", secrets.token_hex(16)], env, timeout=min(10, check_deadlines(clock, quit_action=True)))
        check_cancelled()
        with (run / "xvfb.log").open("wb") as log:
            xvfb = subprocess.Popen(command, cwd=run, env=env, stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
        identity = PROBE.process_identity(xvfb.pid)
        xvfb_start = identity[0] if identity else None
        deadline = min(started_mono + 10, clock["quit_monotonic"])
        while not socket.exists():
            check_cancelled()
            if xvfb.poll() is not None or time.monotonic() >= deadline or time.time() >= clock["quit_epoch"]:
                raise ValueError("private Xvfb did not create its socket")
            time.sleep(0.05)
        check_cancelled()
        if xvfb.poll() is not None or not lock_path.is_file() or int(lock_path.read_text().strip()) != xvfb.pid:
            raise ValueError("private X display lock does not name its owned Xvfb")
        identity = PROBE.process_identity(xvfb.pid)
        if not identity or identity[2] == "Z":
            raise ValueError("private Xvfb exited before ownership was recorded")
        display = {"DISPLAY": display_name, "XAUTHORITY": str(authority), "authority_identity": file_identity(authority),
                   "authority_sha256": digest(authority), "socket": str(socket), "socket_identity": file_identity(socket), "lock": str(lock_path), "lock_identity": file_identity(lock_path),
                   "xvfb": {"pid": xvfb.pid, "start_ticks": identity[0], "argv": command, "exe": str(Path(command[0]).resolve()), "cwd": str(run)}}
        PROBE.write_json(state / "display.json", display)
        result.update({"xvfb_pid": xvfb.pid, "xvfb_start_ticks": identity[0]})
        args.command, args.dry_run, args.foreground = "launch-client", False, False
        previous = {key: os.environ.get(key) for key in ("DISPLAY", "XAUTHORITY")}
        os.environ.update({key: env[key] for key in previous})

        def supervise(child, record):
            record["launch_sha256"] = digest(state / "launch.json")
            manifest["processes"]["client"] = record
            PROBE.write_json(state / "probe.json", manifest)
            result.update({"pid": child.pid, "start_ticks": record["start_ticks"], "launch_sha256": record["launch_sha256"]})
            fcntl.flock(admission, fcntl.LOCK_UN)
            print(json.dumps(record), flush=True)
            while child.poll() is None:
                check_cancelled()
                if time.time() >= clock["quit_epoch"] or time.monotonic() >= clock["quit_monotonic"]:
                    result["timed_out"] = True
                    raise ValueError("native Quit did not finish by its fixed deadline")
                time.sleep(0.1)
            check_cancelled()
            result["exit_code"] = child.wait(timeout=remaining())
            result["normal_exit"] = result["exit_code"] == 0 and not (state / "held-input.json").exists()
            return record
        try:
            PROBE.launch(args, state, manifest, supervise=supervise, on_spawn=remember, cleanup_budget=remaining, admitted=True)
        finally:
            for key, value in previous.items():
                if value is None:
                    os.environ.pop(key, None)
                else:
                    os.environ[key] = value
    except BaseException as failure:
        result["normal_exit"] = False
        result["owner_error"] = str(failure)
        raise
    finally:
        cleanup(process, "game", verify_game)
        cleanup(xvfb, "xvfb", verify_display)
        try:
            if not result.get("cleanup_errors") and all(child is None or child.poll() is not None for child in (process, xvfb)):
                authority.unlink(missing_ok=True)
        except OSError as failure:
            result.setdefault("cleanup_errors", []).append("authority: " + str(failure))
        if cancellation["signal"] is not None:
            result.update({"normal_exit": False, "cancelled_signal": cancellation["signal"]})
        result.update({"game_reaped": process is not None and process.poll() is not None,
                       "display_reaped": xvfb is not None and xvfb.poll() is not None, "authority_absent": not authority.exists(),
                       "socket_absent": not socket.exists(), "lock_absent": not lock_path.exists(), "finished_at": time.time()})
        if result.get("cleanup_errors") or not all(result[key] for key in ("game_reaped", "display_reaped", "authority_absent", "socket_absent", "lock_absent")):
            result["normal_exit"] = False
        PROBE.write_json(state / "result.json", result)
    check_cancelled()
    if not result["normal_exit"]:
        raise ValueError("foreground owner did not finish normal closure; inspect result.json")
    return result


def finish(state):
    manifest = load(state)
    result = json.loads((state / "result.json").read_text())
    display = json.loads((state / "display.json").read_text())
    if not result.get("normal_exit") or result.get("signal_fallback") or result.get("timed_out") or not result.get("game_reaped") or not result.get("display_reaped"):
        raise ValueError("the foreground owner has not completed a normal native Quit")
    record = manifest["processes"]["client"]
    if any(result.get(key) != expected for key, expected in (("pid", record["pid"]), ("start_ticks", record["start_ticks"]), ("launch_sha256", record["launch_sha256"]), ("xvfb_pid", display["xvfb"]["pid"]), ("xvfb_start_ticks", display["xvfb"]["start_ticks"]))) or digest(state / "launch.json") != record["launch_sha256"]:
        raise ValueError("normal-exit result does not match the exact launch identities")
    if Path(display["lock"]).exists() or Path(f"/proc/{record['pid']}").exists() or Path(f"/proc/{display['xvfb']['pid']}").exists() or Path(display["XAUTHORITY"]).exists() or Path(display["socket"]).exists() or (state / "held-input.json").exists():
        raise ValueError("owned process, display resource, or held input remains")
    PROBE.validate_artifacts(manifest)
    from readback import capture_state
    readback = capture_state(state, "closed-" + str(time.time_ns()))
    evidence = Path(manifest["evidence"])
    actions = [json.loads(line) for line in (evidence / "actions.jsonl").read_text().splitlines()]
    quits = [row for row in actions if row["command"] in {"quitclick", "quitkey"} and row["launch_sha256"] == result["launch_sha256"]]
    if not quits or quits[-1]["normal_quit_seconds_remaining"] <= 0:
        raise ValueError("normal Quit needs a matching ordinary-input action before the fixed deadline")
    report = {"normal_exit_code": result["exit_code"], "readback": readback["artifact"], "closed": True,
              "observer": manifest["observer"], "archive_sha256": manifest["archive_sha256"]}
    PROBE.write_json(state / "finish.json", report)
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["stage", "install", "launch", "finish", "doctor", "resize", "shot", "click", "right", "move", "double", "control", "key", "type", "type-file", "scroll", "drag", "quitclick", "quitkey", "release"])
    parser.add_argument("--state", required=True)
    parser.add_argument("--game", type=Path)
    parser.add_argument("--cache", type=Path)
    parser.add_argument("--server-cache", type=Path)
    parser.add_argument("--clone-cache", type=Path)
    parser.add_argument("--evidence", type=Path)
    parser.add_argument("--archive", type=Path)
    parser.add_argument("--archive-sha256")
    parser.add_argument("--expected-jar-sha256", default=JAR_PIN)
    parser.add_argument("--observer", action="store_true")
    parser.add_argument("--server-opt-in", action="store_true")
    parser.add_argument("--port", type=int, default=0)
    parser.add_argument("--udp-port", type=int, default=0)
    parser.add_argument("--support", type=Path)
    parser.add_argument("--vgl-display")
    parser.add_argument("--optional-seconds", type=float, default=1800)
    parser.add_argument("--quit-seconds", type=float, default=2700)
    parser.add_argument("--cleanup-seconds", type=float, default=3000)
    parser.add_argument("--width", type=int, default=1280)
    parser.add_argument("--height", type=int, default=720)
    parser.add_argument("--value")
    parser.add_argument("--xy", nargs="+", type=int)
    parser.add_argument("--expected-geometry", nargs=4, type=int)
    parser.add_argument("--menu-readiness", type=Path)
    parser.add_argument("--menu-journal", type=Path)
    parser.add_argument("--menu-action", type=int)
    parser.add_argument("--menu-journal-name", choices=["enter", "reopen-enter"])
    parser.add_argument("--work-deadline-epoch", type=float)
    parser.add_argument("--work-deadline-monotonic", type=float)
    parser.add_argument("--duration", type=float, default=0.18)
    parser.add_argument("--down", action="store_true")
    args = parser.parse_args()
    try:
        if not 0.18 <= args.duration <= 2 or not 640 <= args.width <= 3840 or not 480 <= args.height <= 2160:
            raise ValueError("invalid bounded hold duration or display dimensions")
        state = PROBE.private_path(args.state)
        if args.command == "stage":
            result = stage(args, state)
        elif args.command == "launch":
            result = launch(args, state)
        else:
            with (state / "input.lock").open("a") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                if args.command == "install":
                    result = install(args, state)
                elif args.command == "finish":
                    result = finish(state)
                else:
                    result = drive(args, state)
        print(json.dumps(result, indent=2))
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError, zipfile.BadZipFile) as failure:
        parser.exit(1, f"driver: {failure}\n")


if __name__ == "__main__":
    main()
