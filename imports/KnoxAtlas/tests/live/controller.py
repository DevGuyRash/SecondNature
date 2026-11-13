#!/usr/bin/env python3
"""Own an exclusive native Linux controller for an isolated game client."""

import argparse
import array
from dataclasses import dataclass
import fcntl
import hashlib
import json
import os
from pathlib import Path
import select
import secrets
import signal
import socket
import stat
import struct
import subprocess
import sys
import time

from vm_controller_guest import private_guest

ROOT = Path(__file__).resolve().parents[2]
JAR_PIN = "3c4a7c5f149d784758c6fb5f8fa85f3a21d572e38bc081400e89035f8120d287"
BUTTONS = {"a": 304, "b": 305, "x": 307, "y": 308, "lb": 310,
           "rb": 311, "back": 314, "start": 315, "ls": 317, "rs": 318}
AXES = {"lx": (0, -32768, 32767), "ly": (1, -32768, 32767),
        "lt": (2, 0, 255), "rx": (3, -32768, 32767),
        "ry": (4, -32768, 32767), "rt": (5, 0, 255),
        "dx": (16, -1, 1), "dy": (17, -1, 1)}
GUID = "03000000091200001aa7000001000000"
MAPPING = (GUID + ",Atlas isolated controller,a:b0,b:b1,x:b2,y:b3,leftshoulder:b4,"
           "rightshoulder:b5,back:b6,start:b7,leftstick:b8,rightstick:b9,"
           "leftx:a0,lefty:a1,lefttrigger:a2,rightx:a3,righty:a4,righttrigger:a5,"
           "dpup:h0.1,dpright:h0.2,dpdown:h0.4,dpleft:h0.8,platform:Linux,\n")
EVENT = struct.Struct("llHHi")


def ioc(direction, kind, number, size=0):
    return (direction << 30) | (size << 16) | (ord(kind) << 8) | number


def digest(path):
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


def write_json(path, value):
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text(json.dumps(value, indent=2) + "\n")
    temporary.replace(path)


def process_identity(pid):
    entry = Path("/proc") / str(pid)
    fields = (entry / "stat").read_text().rsplit(")", 1)[1].split()
    if fields[0] == "Z":
        raise ValueError("receiver exited")
    return {"pid": pid, "start_ticks": fields[19],
            "exe": str((entry / "exe").resolve(strict=True)),
            "cwd": str((entry / "cwd").resolve(strict=True)),
            "argv": [item.decode() for item in (entry / "cmdline").read_bytes().split(b"\0") if item]}


def build(output):
    output.mkdir(parents=True, exist_ok=True, mode=0o700)
    base = ["cc", "-std=c11", "-O2", "-Wall", "-Wextra", "-Werror", "-D_FORTIFY_SOURCE=3"]
    subprocess.run(base + ["-fPIC", "-shared", str(ROOT / "tests/live/controller_capture.c"),
                           "-o", str(output / "capture.so")], check=True)
    subprocess.run(base + [str(ROOT / "tests/live/controller_receiver.c"),
                           "-o", str(output / "receiver")], check=True)
    return {name: digest(output / name) for name in ("capture.so", "receiver")}


@dataclass
class Receiver:
    identity: dict
    duplicate: int
    pidfd: int
    guardian: subprocess.Popen


class Pad:
    def __init__(self, state, binaries):
        self.private_kernel = private_guest()
        self.state = state.resolve()
        self.binaries = binaries.resolve()
        self.state.mkdir(parents=True, exist_ok=True, mode=0o700)
        os.chmod(self.state, 0o700)
        self.nonce = secrets.token_hex(16)
        self.name = "Atlas isolated pad " + self.nonce
        self.phys = "atlas-test/" + self.nonce
        self.endpoint = self.state / "input.sock"
        self.uinput = -1
        self.receiver = None
        self.monitor = None
        self.monitor_log = None
        self.listener = None
        self.closed = False
        self.buttons = dict.fromkeys(BUTTONS, 0)
        self.axes = dict.fromkeys(AXES, 0)
        self.expected = None
        self.game_state = None
        self.runtime = None
        self.capture_digest = digest(self.binaries / "capture.so")
        try:
            self.uinput = os.open("/dev/uinput", os.O_WRONLY | os.O_NONBLOCK | os.O_CLOEXEC)
            for event_type in (1, 3):
                fcntl.ioctl(self.uinput, ioc(1, "U", 100, 4), event_type)
            for code in BUTTONS.values():
                fcntl.ioctl(self.uinput, ioc(1, "U", 101, 4), code)
            for code, minimum, maximum in AXES.values():
                fcntl.ioctl(self.uinput, ioc(1, "U", 103, 4), code)
                value = struct.pack("H2xiiiiii", code, 0, minimum, maximum, 0, 128 if maximum > 255 else 0, 0)
                fcntl.ioctl(self.uinput, ioc(1, "U", 4, len(value)), value)
            fcntl.ioctl(self.uinput, ioc(1, "U", 108, struct.calcsize("P")), self.phys.encode() + b"\0")
            setup = struct.pack("HHHH80sI", 3, 0x1209, 0xA71A, 1, self.name.encode(), 0)
            fcntl.ioctl(self.uinput, ioc(1, "U", 3, len(setup)), setup)
            fcntl.ioctl(self.uinput, ioc(0, "U", 1))
            sysname = bytearray(80)
            fcntl.ioctl(self.uinput, ioc(2, "U", 44, len(sysname)), sysname)
            self.sysname = sysname.rstrip(b"\0").decode()
            directory = Path("/sys/devices/virtual/input") / self.sysname
            deadline = time.monotonic() + 10
            while True:
                events = list(directory.glob("event*/dev"))
                if len(events) == 1:
                    self.node = Path("/dev/input") / events[0].parent.name
                    if self.node.exists() and os.access(self.node, os.R_OK):
                        break
                if time.monotonic() > deadline:
                    raise PermissionError("owned virtual evdev node was not readable within 10 seconds")
                time.sleep(0.02)
            self.rdev = self.node.stat().st_rdev
            self.verify_fd(os.open(self.node, os.O_RDONLY | os.O_NONBLOCK | os.O_CLOEXEC), close=True)
            self.listener = socket.socket(socket.AF_UNIX, socket.SOCK_SEQPACKET | socket.SOCK_CLOEXEC)
            self.listener.bind(str(self.endpoint))
            self.listener.listen(4)
            self.listener.settimeout(0.2)
            clean_env = {key: value for key, value in os.environ.items()
                         if key != "LD_PRELOAD" and not key.startswith("ATLAS_PAD_")}
            self.monitor_log = (self.state / "monitor.jsonl").open("w+")
            self.monitor = subprocess.Popen([str(self.binaries / "receiver"), "monitor", str(self.node), str(self.rdev)],
                                            env=clean_env, stdin=subprocess.PIPE, stdout=self.monitor_log,
                                            stderr=subprocess.STDOUT, text=True)
            deadline = time.monotonic() + 5
            while '"ready":true' not in (self.state / "monitor.jsonl").read_text():
                if self.monitor.poll() is not None or time.monotonic() > deadline:
                    raise ValueError("independent owned-device monitor did not become ready")
                time.sleep(0.01)
            write_json(self.state / "pad.json", self.description())
        except BaseException:
            self.close()
            raise

    def environment(self):
        return {"LD_PRELOAD": str(self.binaries / "capture.so"), "ATLAS_PAD_RDEV": str(self.rdev),
                "ATLAS_PAD_NAME": self.name, "ATLAS_PAD_PHYS": self.phys,
                "ATLAS_PAD_SOCKET": str(self.endpoint), "ATLAS_PAD_NONCE": self.nonce,
                "ATLAS_PAD_OWNER": str(os.getpid())}

    def description(self):
        return {"state": str(self.state), "owner": process_identity(os.getpid()),
                "private_kernel": self.private_kernel,
                "node": str(self.node), "rdev": self.rdev, "sysname": self.sysname,
                "environment": self.environment(), "receiver": self.receiver.identity if self.receiver else None,
                "mapping": MAPPING, "capture_sha256": self.capture_digest,
                "closed": self.closed}

    def verify_fd(self, fd, close=False):
        try:
            status = os.fstat(fd)
            if not stat.S_ISCHR(status.st_mode) or status.st_rdev != self.rdev:
                raise ValueError("descriptor does not identify the exact owned virtual device")
            for number, expected in ((6, self.name), (7, self.phys)):
                value = bytearray(256)
                fcntl.ioctl(fd, ioc(2, "E", number, len(value)), value)
                if value.rstrip(b"\0").decode() != expected:
                    raise ValueError("owned device nonce identity changed")
        finally:
            if close:
                os.close(fd)

    def verify_receiver(self, pid):
        actual = process_identity(pid)
        if self.game_state is not None:
            manifest = json.loads((self.game_state / "probe.json").read_text())
            record = manifest["processes"].get("client", {})
            if manifest["state"] != str(self.game_state) or manifest["game"] != str(self.runtime):
                raise ValueError("game manifest identity changed")
            if manifest["game_jar_sha256"] != JAR_PIN or digest(self.runtime / "projectzomboid.jar") != JAR_PIN:
                raise ValueError("game JAR differs from the exact approved runtime")
            if record.get("pid") != pid or record.get("start_ticks") != actual["start_ticks"]:
                raise ValueError("peer does not match the owned client record")
            if actual["exe"] != str((self.runtime / "jre64/bin/java").resolve()) or actual["cwd"] != str(self.runtime):
                raise ValueError("peer executable or runtime directory does not match")
            if f"-cachedir={self.game_state / 'client'}" not in actual["argv"] or "zombie.gameStates.MainScreenState" not in actual["argv"]:
                raise ValueError("peer does not use the owned client cache and native main class")
            env = dict(item.split(b"=", 1) for item in Path(f"/proc/{pid}/environ").read_bytes().split(b"\0") if b"=" in item)
            if any(env.get(key.encode()) != value.encode() for key, value in self.environment().items()):
                raise ValueError("peer does not have this exact controller isolation environment")
        elif actual != self.expected:
            raise ValueError("peer is not the owned dummy receiver")
        if digest(self.binaries / "capture.so") != self.capture_digest:
            raise ValueError("controller capture library changed")
        maps = Path(f"/proc/{pid}/maps").read_text().splitlines()
        if not any("r-xp" in line and line.endswith(str(self.binaries / "capture.so")) for line in maps):
            raise ValueError("exact controller capture library is not loaded by the receiver")
        return actual

    def accept_capture(self, connection, message, descriptors, pid):
        if message != self.nonce.encode() or len(descriptors) != 1 or self.receiver is not None:
            raise ValueError("invalid or duplicate capture handoff")
        fd = descriptors[0]
        self.verify_fd(fd)
        identity = self.verify_receiver(pid)
        clean_env = {key: value for key, value in os.environ.items()
                     if key != "LD_PRELOAD" and not key.startswith("ATLAS_PAD_")}
        guardian = subprocess.Popen([str(self.binaries / "receiver"), "guardian", str(fd),
                                     str(os.getpid()), str(self.rdev)], env=clean_env,
                                    pass_fds=(fd,), stdin=subprocess.DEVNULL,
                                    stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        try:
            if not select.select([guardian.stdout], [], [], 5)[0] or guardian.stdout.readline() != b'{"guardian_ready":true}\n':
                raise ValueError("grab guardian did not retain the owned descriptor")
            self.receiver = Receiver(identity, fd, os.pidfd_open(pid), guardian)
        except BaseException:
            guardian.terminate()
            guardian.wait(timeout=5)
            guardian.stdout.close()
            guardian.stderr.close()
            raise
        descriptors.clear()
        connection.send(b"A")
        write_json(self.state / "pad.json", self.description())

    def check(self):
        if self.closed or self.receiver is None:
            raise ValueError("controller cannot emit before a verified owned native capture")
        if select.select([self.receiver.pidfd], [], [], 0)[0]:
            self.close()
            raise ValueError("owned receiver exited; virtual device destroyed before grab release")
        try:
            if self.verify_receiver(self.receiver.identity["pid"]) != self.receiver.identity:
                raise ValueError("receiver process identity changed")
            if self.monitor.poll() is not None:
                raise ValueError("independent monitor exited")
            if self.receiver.guardian.poll() is not None:
                raise ValueError("grab guardian exited")
            if any('"type"' in line for line in (self.state / "monitor.jsonl").read_text().splitlines()):
                raise ValueError("independent monitor received an input event")
            self.verify_fd(self.receiver.duplicate)
        except BaseException:
            self.close()
            raise

    def emit(self, kind, code, value):
        self.check()
        if (kind == 1 and code in BUTTONS.values() and value in (0, 1)) or any(
                kind == 3 and code == axis and minimum <= value <= maximum
                for axis, minimum, maximum in AXES.values()):
            packet = EVENT.pack(0, 0, kind, code, value) + EVENT.pack(0, 0, 0, 0, 0)
            if os.write(self.uinput, packet) != len(packet):
                self.close()
                raise OSError("partial virtual controller write")
            with (self.state / "actions.jsonl").open("a") as log:
                log.write(json.dumps({"at": time.time(), "pid": self.receiver.identity["pid"],
                                      "type": kind, "code": code, "value": value}) + "\n")
        else:
            raise ValueError("event is outside declared controller buttons and axes")

    def command(self, request):
        operation = request["op"]
        if operation == "status":
            return self.description()
        if operation == "stop":
            self.close()
            return {"closed": True}
        self.check()
        if operation == "tap":
            hold = request.get("hold_ms", 100)
            if type(hold) is not int or not 20 <= hold <= 1000:
                raise ValueError("button hold must be an integer between 20 and 1000 milliseconds")
            code = BUTTONS[request["name"]]
            self.emit(1, code, 1)
            time.sleep(hold / 1000)
            self.emit(1, code, 0)
        elif operation == "axis":
            name, value = request["name"], request["value"]
            if type(value) is not int:
                raise ValueError("axis value must be an integer")
            self.emit(3, AXES[name][0], value)
            self.axes[name] = value
        elif operation == "neutral":
            for code in BUTTONS.values():
                self.emit(1, code, 0)
            for code, _, _ in AXES.values():
                self.emit(3, code, 0)
        else:
            raise ValueError("unknown controller operation")
        return {"completed": operation, "receiver": self.receiver.identity}

    def handle_one(self):
        try:
            connection, _ = self.listener.accept()
        except socket.timeout:
            if self.receiver is not None:
                self.check()
            return
        except OSError:
            if self.closed:
                return
            raise
        descriptors = []
        with connection:
            connection.settimeout(20)
            try:
                pid, uid, _ = struct.unpack("3i", connection.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, 12))
                if uid != os.getuid():
                    raise ValueError("controller peer UID differs")
                message, ancillary, flags, _ = connection.recvmsg(8192, socket.CMSG_SPACE(4), socket.MSG_CMSG_CLOEXEC)
                for level, kind, data in ancillary:
                    if level == socket.SOL_SOCKET and kind == socket.SCM_RIGHTS:
                        values = array.array("i")
                        values.frombytes(data[:len(data) - len(data) % values.itemsize])
                        descriptors.extend(values)
                if flags & (socket.MSG_TRUNC | socket.MSG_CTRUNC):
                    raise ValueError("controller handoff was truncated")
                if descriptors:
                    self.accept_capture(connection, message, descriptors, pid)
                else:
                    request = json.loads(message)
                    if request.pop("nonce", None) != self.nonce:
                        raise ValueError("controller command nonce differs")
                    connection.send(json.dumps({"ok": True, "result": self.command(request)}).encode())
            except (OSError, ValueError, KeyError, TypeError) as error:
                try:
                    connection.send(json.dumps({"ok": False, "error": str(error)}).encode())
                except OSError:
                    pass
                with (self.state / "rejections.jsonl").open("a") as log:
                    log.write(json.dumps({"at": time.time(), "error": str(error)}) + "\n")
            finally:
                for fd in descriptors:
                    os.close(fd)

    def close(self):
        if self.closed:
            return
        self.closed = True
        if self.uinput >= 0:
            try:
                fcntl.ioctl(self.uinput, ioc(0, "U", 2))
            finally:
                os.close(self.uinput)
                self.uinput = -1
        if self.receiver is not None:
            self.receiver.guardian.wait(timeout=5)
            self.receiver.guardian.stdout.close()
            self.receiver.guardian.stderr.close()
            os.close(self.receiver.duplicate)
            os.close(self.receiver.pidfd)
        if self.listener is not None:
            self.listener.close()
            self.endpoint.unlink(missing_ok=True)
        if self.monitor is not None:
            try:
                self.monitor.wait(timeout=3)
            except subprocess.TimeoutExpired:
                self.monitor.terminate()
                self.monitor.wait(timeout=3)
            self.monitor.stdin.close()
        if self.monitor_log is not None:
            self.monitor_log.close()
        if hasattr(self, "node"):
            write_json(self.state / "closed.json", {"closed": True, "sysname": self.sysname,
                                                     "node_removed": not self.node.exists()})


def request(state, command):
    private_guest()
    manifest = json.loads((state / "pad.json").read_text())
    owner = manifest["owner"]
    if process_identity(owner["pid"]) != owner:
        raise ValueError("controller owner identity changed")
    with socket.socket(socket.AF_UNIX, socket.SOCK_SEQPACKET) as connection:
        connection.settimeout(120 if command["op"] == "neutral" else 25)
        connection.connect(manifest["environment"]["ATLAS_PAD_SOCKET"])
        command["nonce"] = manifest["environment"]["ATLAS_PAD_NONCE"]
        connection.send(json.dumps(command).encode())
        reply = json.loads(connection.recv(65536))
    if not reply["ok"]:
        raise ValueError(reply["error"])
    return reply["result"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("operation", choices=["build", "serve", "status", "tap", "axis", "neutral", "stop"])
    parser.add_argument("--state", type=Path, required=True)
    parser.add_argument("--binaries", type=Path)
    parser.add_argument("--game-state", type=Path)
    parser.add_argument("--runtime", type=Path)
    parser.add_argument("--name")
    parser.add_argument("--value", type=int)
    parser.add_argument("--hold-ms", type=int, default=100)
    args = parser.parse_args()
    state = args.state.resolve()
    binaries = args.binaries.resolve() if args.binaries else state / "bin"
    if args.operation == "build":
        print(json.dumps(build(binaries)))
    elif args.operation == "serve":
        private_guest()
        if args.game_state is None or args.runtime is None:
            parser.error("serve requires the exact owned --game-state and --runtime")
        if state.exists() and any(state.iterdir()):
            parser.error("serve requires an empty state and separately built binaries")
        game_state, runtime = args.game_state.resolve(), args.runtime.resolve()
        manifest = json.loads((game_state / "probe.json").read_text())
        if manifest["state"] != str(game_state) or manifest["game"] != str(runtime) or digest(runtime / "projectzomboid.jar") != JAR_PIN:
            raise ValueError("owned state and approved native runtime do not match")
        if manifest.get("processes", {}).get("client"):
            raise ValueError("prepare the controller before launching its owned client")
        mapping = game_state / "client/joypads/gamecontrollerdb.txt"
        mapping.parent.mkdir(parents=True, exist_ok=True)
        if mapping.exists():
            raise ValueError("refusing to replace an existing native controller mapping")
        mapping.write_text(MAPPING)
        try:
            pad = Pad(state, binaries)
            pad.game_state, pad.runtime = game_state, runtime
            for signum in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
                signal.signal(signum, lambda *_: pad.close())
            print(json.dumps(pad.description()), flush=True)
            try:
                while not pad.closed:
                    pad.handle_one()
            finally:
                pad.close()
        finally:
            if mapping.exists() and mapping.read_text() == MAPPING:
                mapping.unlink()
    else:
        command = {"op": args.operation, "name": args.name, "value": args.value, "hold_ms": args.hold_ms}
        print(json.dumps(request(state, command), indent=2))


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        print(str(error), file=sys.stderr)
        raise SystemExit(1)
