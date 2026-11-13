#!/usr/bin/env python3
"""Own a disposable private Linux kernel for native controller verification."""

import argparse
from contextlib import contextmanager
import fcntl
import hashlib
import json
import os
from pathlib import Path
import shutil
import signal
import socket
import stat
import subprocess
import sys
import time
import urllib.request
import uuid

from vm_controller_guest import PURPOSE

ROOT = Path(__file__).resolve().parents[2]
DEFAULT_STATE = Path.home() / ".local/state/app-verification/KnoxAtlas/prd-completion/controller-vm"
RUNTIME = Path.home() / ".local/state/app-verification/KnoxAtlas/compat42-22-2/runtime"
CACHE = Path.home() / ".local/state/app-verification/KnoxAtlas/prd-completion/native-game/facts/client"
JAR_PIN = "3c4a7c5f149d784758c6fb5f8fa85f3a21d572e38bc081400e89035f8120d287"
IMAGE_BASE = "https://cloud-images.ubuntu.com/minimal/releases/noble/release/"
IMAGE_NAME = "ubuntu-24.04-minimal-cloudimg-amd64.img"
IMAGE_PIN = "406630c08b5e545fcc7209854b129d47e3af822db128c9f19336593b5a2d3fe0"
SIGNER = "D2EB44626FDDC30B513D5BB71A5D6C4C7DB87C81"
PACKAGES = ["build-essential", "python3", "imagemagick", "xvfb", "x11vnc", "xdotool", "xclip", "xauth",
            "libgl1-mesa-dri", "libglx-mesa0", "mesa-utils", "libxrandr2", "libxcursor1",
            "libxi6", "libxinerama1", "libxtst6", "libxxf86vm1", "libasound2t64",
            "libpulse0", "libglib2.0-0t64", "libnss3", "libgtk-3-0t64", "unzip"]


def digest(path):
    sha = hashlib.sha256()
    with path.open("rb") as source:
        for block in iter(lambda: source.read(1048576), b""):
            sha.update(block)
    return sha.hexdigest()


def save(path, value):
    temporary = path.with_suffix(".tmp")
    temporary.write_text(json.dumps(value, indent=2) + "\n")
    temporary.chmod(0o600)
    temporary.replace(path)


def run(argv, **kwargs):
    return subprocess.run([str(item) for item in argv], check=True, text=True,
                          capture_output=True, timeout=kwargs.pop("timeout", 120), **kwargs)


class UnstableProcessIdentity(RuntimeError):
    pass


def identity(pid):
    proc = Path("/proc") / str(pid)

    def birth():
        try:
            fields = (proc / "stat").read_text().rsplit(")", 1)[1].split()
            if fields[0] == "Z":
                raise ProcessLookupError("owned QEMU process exited")
            return fields[19]
        except FileNotFoundError as failure:
            raise ProcessLookupError("owned QEMU process exited") from failure
        except ProcessLookupError:
            raise
        except (OSError, ValueError, IndexError) as failure:
            raise UnstableProcessIdentity("cannot read process identity") from failure

    def sample():
        before = birth()
        try:
            exe = str((proc / "exe").resolve(strict=True))
            argv = [x.decode() for x in (proc / "cmdline").read_bytes().split(b"\0") if x]
        except FileNotFoundError:
            birth()
            return None
        except (OSError, UnicodeError, ValueError) as failure:
            raise UnstableProcessIdentity("cannot read process identity") from failure
        after = birth()
        if before != after:
            return None
        return {"pid": pid, "start_ticks": before, "exe": exe, "argv": argv}

    for _ in range(5):
        first = sample()
        second = sample()
        if first is not None and first == second:
            return first
        time.sleep(0.001)
    raise UnstableProcessIdentity("process identity did not stabilize")


def host_inputs():
    result = {}
    for entry in Path("/sys/class/input").glob("input*/name"):
        name = entry.read_text().strip()
        if name.startswith("Atlas isolated pad "):
            result[entry.parent.name] = name
    return result


def owned_state(raw):
    state = raw.expanduser().resolve()
    if state != DEFAULT_STATE.resolve():
        raise ValueError("--state must be the explicitly owned controller-vm directory")
    return state


@contextmanager
def operation_lease(state):
    state.parent.mkdir(parents=True, exist_ok=True)
    path = state.with_name("." + state.name + ".operation.lock")
    with os.fdopen(os.open(path, os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600), "a") as lease:
        metadata = os.fstat(lease.fileno())
        if (not stat.S_ISREG(metadata.st_mode) or metadata.st_uid != os.geteuid()
                or stat.S_IMODE(metadata.st_mode) != 0o600 or metadata.st_nlink != 1):
            raise ValueError("fixture operation lease must be a private owned regular file")
        try:
            fcntl.flock(lease, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as failure:
            raise ValueError("another fixture operation is active") from failure
        yield


def fixture_manifest(state):
    manifest = json.loads((state / "fixture.json").read_text())
    if manifest["purpose"] != PURPOSE or manifest["state"] != str(state):
        raise ValueError("fixture purpose or state identity differs")
    overlay_binding(manifest)
    return manifest


def owned_path(raw, *, directory=False, private=True):
    path = Path(raw)
    if not path.is_absolute() or path.is_symlink() or path.resolve(strict=True) != path:
        raise ValueError("overlay paths must be canonical and contain no symlinks")
    metadata = path.stat()
    expected = stat.S_ISDIR if directory else stat.S_ISREG
    if not expected(metadata.st_mode) or metadata.st_uid != os.geteuid():
        raise ValueError("overlay storage must have an owned directory and regular file")
    if directory or private:
        if stat.S_IMODE(metadata.st_mode) != (0o700 if directory else 0o600):
            raise ValueError("overlay directory mode must be 0700 and overlay file mode must be 0600")
    elif metadata.st_mode & 0o022:
        raise ValueError("overlay backing image must not be writable by others")
    if not directory and metadata.st_nlink != 1:
        raise ValueError("overlay files must not have other hard links")
    if any(character in str(path) for character in (",", "\n", "\r")):
        raise ValueError("overlay paths cannot contain QEMU option separators")
    return path, metadata


def overlay_binding(manifest):
    if "overlay" not in manifest:
        return None
    binding = manifest["overlay"]
    fields = {"path", "directory", "device", "inode", "backing_device", "backing_inode"}
    if (not isinstance(binding, dict) or set(binding) != fields
            or any(not isinstance(binding[key], str) for key in ("path", "directory"))
            or any(type(binding[key]) is not int or binding[key] < 0
                   for key in ("device", "inode", "backing_device", "backing_inode"))):
        raise ValueError("overlay binding is malformed")
    return binding


def overlay_path(state, manifest):
    binding = overlay_binding(manifest)
    if binding is None:
        owned_path(state, directory=True)
        return owned_path(state / "guest.qcow2")[0]
    directory, _ = owned_path(binding["directory"], directory=True)
    path, metadata = owned_path(binding["path"])
    if directory not in path.parents:
        raise ValueError("overlay must be beneath its explicitly selected directory")
    if (metadata.st_dev, metadata.st_ino) != (binding["device"], binding["inode"]):
        raise ValueError("overlay file identity differs from its binding")
    _, backing = owned_path(state / "image" / IMAGE_NAME, private=False)
    if (backing.st_dev, backing.st_ino) != (binding["backing_device"], binding["backing_inode"]):
        raise ValueError("overlay backing image identity differs from its binding")
    return path


def stopped_overlay(state, manifest=None):
    if any(path.exists() or path.is_symlink() for path in (state / "vm.json", state / "qemu.pid")):
        raise ValueError("a prior VM ownership record exists; stop it before selecting an overlay")
    manifest = fixture_manifest(state) if manifest is None else manifest
    path = overlay_path(state, manifest)
    base, _ = owned_path(state / "image" / IMAGE_NAME, private=False)
    if manifest["image_sha256"] != IMAGE_PIN or digest(base) != IMAGE_PIN:
        raise ValueError("overlay backing image checksum differs")
    image = json.loads(run(["qemu-img", "info", "-f", "qcow2", "--output=json", path]).stdout)
    if (image.get("format") != "qcow2" or image.get("filename") != str(path)
            or image.get("full-backing-filename") != str(base)
            or image.get("backing-filename-format") != "qcow2"
            or "data-file" in image.get("format-specific", {}).get("data", {})):
        raise ValueError("overlay must use only the validated cloud image as its backing image")
    return path


def bind_overlay(state, overlay, directory):
    with operation_lease(state):
        return _bind_overlay(state, overlay, directory)


def _bind_overlay(state, overlay, directory):
    manifest = fixture_manifest(state)
    if manifest["host_boot_id"] != Path("/proc/sys/kernel/random/boot_id").read_text().strip():
        raise ValueError("host kernel restarted; rebuild the guest identity seed")
    directory, _ = owned_path(directory, directory=True)
    path, metadata = owned_path(overlay)
    _, backing = owned_path(state / "image" / IMAGE_NAME, private=False)
    manifest["overlay"] = {"path": str(path), "directory": str(directory),
                           "device": metadata.st_dev, "inode": metadata.st_ino,
                           "backing_device": backing.st_dev, "backing_inode": backing.st_ino}
    stopped_overlay(state, manifest)
    manifest["provisioned"] = False
    save(state / "fixture.json", manifest)
    return manifest


def download(url, target):
    partial = target.with_suffix(target.suffix + ".part")
    with urllib.request.urlopen(url, timeout=60) as source, partial.open("wb") as output:
        shutil.copyfileobj(source, output)
    partial.replace(target)


def qmp(manifest, operation):
    with socket.create_connection(("127.0.0.1", manifest["qmp_port"]), timeout=5) as connection:
        stream = connection.makefile("rwb", buffering=0)
        if "QMP" not in json.loads(stream.readline()):
            raise ValueError("owned QMP greeting is absent")
        for command in ("qmp_capabilities", operation):
            stream.write(json.dumps({"execute": command}).encode() + b"\n")
            while True:
                try:
                    packet = stream.readline()
                except ConnectionResetError:
                    if command == "quit":
                        return None
                    raise
                if not packet and command == "quit":
                    return None
                result = json.loads(packet)
                if "error" in result:
                    raise ValueError(result["error"])
                if "return" in result:
                    break
        return result["return"]


def owned_vm(state):
    return _validate_vm(state, json.loads((state / "vm.json").read_text()))


def _launch_pending(manifest, actual):
    if "launch_process" not in manifest:
        return False
    return actual == manifest["launch_process"] or actual == {**manifest["process"], "argv": []}


def _validate_vm(state, manifest, *, _launching=False):
    if manifest["purpose"] != PURPOSE or manifest["state"] != str(state):
        raise ValueError("VM purpose or state identity differs")
    if manifest.get("overlay") != fixture_manifest(state).get("overlay"):
        raise ValueError("VM overlay binding differs from its fixture")
    actual = identity(manifest["process"]["pid"])
    if _launching and _launch_pending(manifest, actual):
        return None
    if actual != manifest["process"]:
        raise ValueError("QEMU process identity differs")
    if manifest["process"]["exe"] != str(Path(shutil.which("qemu-system-x86_64")).resolve()):
        raise ValueError("QEMU executable differs")
    arguments = qemu_argv(state, manifest)
    if "launch_process" not in manifest:
        arguments[arguments.index("-m") + 1] = "8192"
        arguments.append("-daemonize")
    if manifest["process"]["argv"] != arguments:
        raise ValueError("QEMU arguments differ from the private-input fixture")
    if manifest["host_boot_id"] != Path("/proc/sys/kernel/random/boot_id").read_text().strip():
        raise ValueError("host kernel restarted; rebuild the guest identity seed")
    if qmp(manifest, "query-uuid")["UUID"].lower() != manifest["uuid"]:
        raise ValueError("QEMU UUID differs")
    return manifest


def loopback_listeners(manifest):
    descriptors = Path("/proc") / str(manifest["process"]["pid"]) / "fd"
    inodes = set()
    for entry in descriptors.iterdir():
        try:
            target = entry.readlink().as_posix()
        except FileNotFoundError:
            continue
        if target.startswith("socket:["):
            inodes.add(target[8:-1])
    listeners = []
    for line in Path("/proc/net/tcp").read_text().splitlines()[1:]:
        fields = line.split()
        if fields[3] == "0A" and fields[9] in inodes:
            address, port = fields[1].split(":")
            if address != "0100007F":
                raise ValueError("owned QEMU has a non-loopback listener")
            listeners.append(int(port, 16))
    expected = sorted(manifest[key] for key in ("ssh_port", "vnc_port", "qmp_port"))
    if sorted(listeners) != expected:
        raise ValueError("owned QEMU listener ports differ")
    return expected


def ssh_argv(state, manifest):
    return ["/usr/bin/ssh", "-F", "/dev/null", "-i", str(state / "id_ed25519"),
            "-o", "IdentitiesOnly=yes", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5",
            "-o", "StrictHostKeyChecking=accept-new", "-o", "UserKnownHostsFile=" + str(state / "known_hosts"),
            "-p", str(manifest["ssh_port"]), "root@127.0.0.1"]


def guest_run(state, manifest, argv, timeout=120):
    import shlex
    return run(ssh_argv(state, manifest) + [shlex.join([str(x) for x in argv])], timeout=timeout)


def copy_helpers(state):
    with operation_lease(state):
        return _copy_helpers(state)


def _copy_helpers(state):
    target = state / "shared/repo/tests/live"
    target.mkdir(parents=True, exist_ok=True)
    for name in ("controller.py", "controller_capture.c", "controller_receiver.c", "controller_check.py",
                 "vm_controller_guest.py", "driver.py"):
        shutil.copy2(ROOT / "tests/live" / name, target / name)
    (state / "shared/repo/tools").mkdir(exist_ok=True)
    shutil.copy2(ROOT / "tools/probe.py", state / "shared/repo/tools/probe.py")


def prepare(state):
    with operation_lease(state):
        return _prepare(state)


def _prepare(state):
    if state.exists() and any(state.iterdir()):
        raise ValueError("prepare requires an empty controller-vm directory")
    if not os.access("/dev/kvm", os.R_OK | os.W_OK):
        raise ValueError("writable /dev/kvm is required; host input is never a fallback")
    if digest(RUNTIME / "projectzomboid.jar") != JAR_PIN:
        raise ValueError("approved runtime JAR differs")
    cache_manifest = json.loads((CACHE.parent / "probe.json").read_text())
    if cache_manifest.get("processes"):
        raise ValueError("the cache must be stopped before cloning")
    for executable in ("qemu-system-x86_64", "qemu-img", "genisoimage", "ssh-keygen", "gpg", "gpgv", "/usr/bin/ssh"):
        if not shutil.which(executable):
            raise ValueError("missing VM dependency " + executable)
    state.mkdir(parents=True, mode=0o700)
    state.chmod(0o700)
    images = state / "image"
    images.mkdir()
    for name in ("SHA256SUMS", "SHA256SUMS.gpg"):
        download(IMAGE_BASE + name, images / name)
    key = images / "ubuntu-cloud-key.asc"
    download("https://keyserver.ubuntu.com/pks/lookup?op=get&search=0x" + SIGNER, key)
    keyring = images / "gnupg"
    keyring.mkdir(mode=0o700)
    run(["gpg", "--homedir", keyring, "--no-autostart", "--batch", "--dearmor", "--output", images / "cloud-key.gpg", key])
    verified = run(["gpgv", "--homedir", keyring, "--keyring", images / "cloud-key.gpg", "--status-fd", "1",
                    images / "SHA256SUMS.gpg", images / "SHA256SUMS"])
    if "[GNUPG:] VALIDSIG " + SIGNER + " " not in verified.stdout:
        raise ValueError("Ubuntu cloud checksum signer differs from its documented fingerprint")
    if IMAGE_PIN + " *" + IMAGE_NAME not in (images / "SHA256SUMS").read_text().splitlines():
        raise ValueError("Ubuntu release changed; inspect its signed checksums before updating the pin")
    download(IMAGE_BASE + IMAGE_NAME, images / IMAGE_NAME)
    if digest(images / IMAGE_NAME) != IMAGE_PIN:
        raise ValueError("cloud image checksum differs")
    (images / IMAGE_NAME).chmod(0o400)
    (images / "signature.txt").write_text(verified.stdout + verified.stderr)
    run(["qemu-img", "create", "-f", "qcow2", "-F", "qcow2", "-b", images / IMAGE_NAME,
         state / "guest.qcow2", "16G"])
    (state / "guest.qcow2").chmod(0o600)
    run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "KnoxAtlas disposable VM", "-f", state / "id_ed25519"])
    shared = state / "shared"
    shared.mkdir(mode=0o700)
    shutil.copytree(CACHE, shared / "game/client")
    cache_manifest.update({"game": "/mnt/runtime", "state": "/mnt/shared/game", "processes": {}})
    save(shared / "game/probe.json", cache_manifest)
    _copy_helpers(state)
    manifest = {"purpose": PURPOSE, "state": str(state), "uuid": str(uuid.uuid4()),
                "runtime": str(RUNTIME.resolve()), "runtime_jar_sha256": JAR_PIN,
                "image_url": IMAGE_BASE + IMAGE_NAME, "image_sha256": IMAGE_PIN,
                "signer": SIGNER, "host_boot_id": Path("/proc/sys/kernel/random/boot_id").read_text().strip(),
                "host_input_baseline": host_inputs(), "provisioned": False}
    save(state / "fixture.json", manifest)
    marker = {key: manifest[key] for key in ("purpose", "uuid", "host_boot_id")}
    boot_script = "\n".join(["#!/usr/bin/python3", "import json, pathlib", "m = " + repr(marker),
        "m['boot_id'] = pathlib.Path('/proc/sys/kernel/random/boot_id').read_text().strip()",
        "p = pathlib.Path('/run/atlas-controller-vm.json')", "p.write_text(json.dumps(m))", "p.chmod(0o600)"])
    service = "[Unit]\nAfter=local-fs.target\nBefore=ssh.service\n[Service]\nType=oneshot\nExecStart=/usr/local/sbin/atlas-vm-marker\nRemainAfterExit=yes\n[Install]\nWantedBy=multi-user.target\n"
    config = {"disable_root": False, "ssh_pwauth": False,
              "users": [{"name": "root", "lock_passwd": True,
                         "ssh_authorized_keys": [(state / "id_ed25519.pub").read_text().strip()]}],
              "package_update": True, "packages": PACKAGES,
              "write_files": [{"path": "/usr/local/sbin/atlas-vm-marker", "permissions": "0700", "content": boot_script},
                              {"path": "/etc/systemd/system/atlas-vm-marker.service", "content": service},
                              {"path": "/etc/modules-load.d/atlas-uinput.conf", "content": "uinput\n"}],
              "runcmd": [["modprobe", "uinput"], ["systemctl", "enable", "--now", "atlas-vm-marker.service"],
                         ["touch", "/var/lib/atlas-provisioned"]],
              "mounts": [["runtime", "/mnt/runtime", "9p", "trans=virtio,version=9p2000.L,ro,nofail", "0", "0"],
                         ["shared", "/mnt/shared", "9p", "trans=virtio,version=9p2000.L,nofail", "0", "0"]]}
    seed = state / "seed"
    seed.mkdir()
    (seed / "user-data").write_text("#cloud-config\n" + json.dumps(config))
    (seed / "meta-data").write_text(json.dumps({"instance-id": manifest["uuid"], "local-hostname": "atlas-controller-vm"}))
    run(["genisoimage", "-quiet", "-output", state / "seed.iso", "-volid", "cidata", "-joliet", "-rock",
         seed / "user-data", seed / "meta-data"])
    return manifest


def free_ports():
    sockets = []
    try:
        for _ in range(3):
            sock = socket.socket()
            sock.bind(("127.0.0.1", 0))
            sockets.append(sock)
        return [sock.getsockname()[1] for sock in sockets]
    finally:
        for sock in sockets:
            sock.close()


def qemu_argv(state, manifest):
    if manifest["network"] not in ("package-provisioning", "restricted"):
        raise ValueError("unknown VM network phase")
    network = "user,id=net0,restrict=" + ("off" if manifest["network"] == "package-provisioning" else "on")
    network += f",hostfwd=tcp:127.0.0.1:{manifest['ssh_port']}-:22"
    return [shutil.which("qemu-system-x86_64"), "-name", "KnoxAtlas-owned-controller", "-uuid", manifest["uuid"],
            "-machine", "q35,accel=kvm", "-cpu", "host", "-smp", "4", "-m", "16384", "-nodefaults",
            "-drive", f"file={overlay_path(state, manifest)},if=virtio,format=qcow2,cache=unsafe",
            "-drive", f"file={state / 'seed.iso'},if=virtio,format=raw,readonly=on",
            "-fsdev", f"local,id=runtime,path={RUNTIME.resolve()},security_model=none,readonly=on",
            "-device", "virtio-9p-pci,fsdev=runtime,mount_tag=runtime",
            "-fsdev", f"local,id=shared,path={state / 'shared'},security_model=mapped-xattr",
            "-device", "virtio-9p-pci,fsdev=shared,mount_tag=shared",
            "-netdev", network, "-device", "virtio-net-pci,netdev=net0",
            "-device", "virtio-vga", "-vnc", f"127.0.0.1:{manifest['vnc_port'] - 5900}",
            "-qmp", f"tcp:127.0.0.1:{manifest['qmp_port']},server=on,wait=off",
            "-display", "none", "-serial", f"file:{state / 'serial.log'}", "-monitor", "none",
            "-pidfile", str(state / "qemu.pid")]


def _launch(state, manifest):
    argv = qemu_argv(state, manifest)
    reader, writer = os.pipe()
    pid = None
    admitted = False
    deferred = {signal.SIGINT, signal.SIGTERM, signal.SIGHUP}
    previous = signal.pthread_sigmask(signal.SIG_BLOCK, deferred)
    try:
        try:
            pid = os.fork()
            if pid == 0:
                try:
                    os.close(writer)
                    if os.read(reader, 1) != b"1":
                        os._exit(0)
                    os.close(reader)
                    os.setsid()
                    descriptor = os.open(state / "qemu.log", os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_NOFOLLOW, 0o600)
                    os.dup2(descriptor, 1)
                    os.dup2(descriptor, 2)
                    os.close(descriptor)
                    descriptor = os.open(os.devnull, os.O_RDONLY)
                    os.dup2(descriptor, 0)
                    os.close(descriptor)
                    for name in ("SIGPIPE", "SIGXFZ", "SIGXFSZ"):
                        if hasattr(signal, name):
                            signal.signal(getattr(signal, name), signal.SIG_DFL)
                    signal.pthread_sigmask(signal.SIG_SETMASK, previous)
                    os.execv(argv[0], argv)
                finally:
                    os._exit(127)
        finally:
            if pid != 0:
                signal.pthread_sigmask(signal.SIG_SETMASK, previous)
        os.close(reader)
        reader = None
        manifest["launch_process"] = identity(pid)
        manifest["process"] = {**manifest["launch_process"],
                               "exe": str(Path(argv[0]).resolve()), "argv": argv}
        save(state / "vm.json", manifest)
        admitted = True
        os.write(writer, b"1")
    finally:
        if pid != 0:
            mask = signal.pthread_sigmask(signal.SIG_BLOCK, deferred)
            try:
                if reader is not None:
                    os.close(reader)
                os.close(writer)
                if pid is not None and not admitted:
                    os.waitpid(pid, 0)
            finally:
                signal.pthread_sigmask(signal.SIG_SETMASK, mask)


def _await_launch(state, manifest):
    deadline = time.monotonic() + 15
    while True:
        try:
            ready = _validate_vm(state, manifest, _launching=True)
            if ready is not None:
                return ready
        except (ConnectionError, socket.timeout, UnstableProcessIdentity):
            pass
        if time.monotonic() >= deadline:
            raise ValueError("owned QEMU did not start within 15 seconds; inspect qemu.log")
        time.sleep(0.1)


def start(state, provision=False):
    with operation_lease(state):
        return _start(state, provision)


def _start(state, provision=False):
    manifest = fixture_manifest(state)
    stopped_overlay(state, manifest)
    if not provision and not manifest["provisioned"]:
        raise ValueError("first start requires --provision for official guest package downloads")
    if provision and manifest["provisioned"]:
        raise ValueError("provisioning is already complete")
    if digest(RUNTIME / "projectzomboid.jar") != JAR_PIN:
        raise ValueError("runtime JAR changed")
    manifest["ssh_port"], manifest["vnc_port"], manifest["qmp_port"] = free_ports()
    manifest["network"] = "package-provisioning" if provision else "restricted"
    try:
        _launch(state, manifest)
        _await_launch(state, manifest)
        deadline = time.monotonic() + 180
        while True:
            owned_vm(state)
            try:
                guest_run(state, manifest, ["true"], timeout=10)
                break
            except subprocess.SubprocessError:
                if time.monotonic() >= deadline:
                    raise ValueError("guest SSH did not start within 180 seconds; inspect serial.log")
                time.sleep(2)
        if provision:
            guest_run(state, manifest, ["cloud-init", "status", "--wait"], timeout=900)
            guest_run(state, manifest, ["test", "-f", "/var/lib/atlas-provisioned"])
            manifest["provisioned"] = True
            save(state / "fixture.json", {k: v for k, v in manifest.items() if k not in ("process", "launch_process", "ssh_port", "vnc_port", "qmp_port", "network")})
            _stop(state, manifest)
            return {"provisioned": True, "running": False, "next": "start without --provision"}
        return _doctor(state)
    except BaseException:
        if "process" in manifest:
            _stop(state, manifest)
        raise


def doctor(state):
    with operation_lease(state):
        return _doctor(state)


def _doctor(state):
    manifest = owned_vm(state)
    listeners = loopback_listeners(manifest)
    actual = host_inputs()
    added = {k: v for k, v in actual.items() if k not in manifest["host_input_baseline"]}
    if any(name.startswith("Atlas isolated pad ") for name in actual.values()):
        raise ValueError("a host Atlas controller is present; private-kernel guarantee cannot pass")
    guest = json.loads(guest_run(state, manifest, ["python3", "/mnt/shared/repo/tests/live/vm_controller_guest.py"]).stdout)
    if guest["guest"]["uuid"] != manifest["uuid"] or guest["guest"]["host_boot_id"] != manifest["host_boot_id"]:
        raise ValueError("guest marker differs from owned QEMU record")
    def walk(items):
        for item in items:
            yield item
            yield from walk(item.get("children", []))
    mounts = {item["target"]: item for item in walk(guest["mounts"]["filesystems"])}
    for target, source, readonly in (("/mnt/runtime", "runtime", True), ("/mnt/shared", "shared", False)):
        mount = mounts[target]
        if mount["source"] != source or mount["fstype"] != "9p" or (("ro" in mount["options"].split(",")) != readonly):
            raise ValueError("guest mount identity or write boundary differs")
    if not guest["uinput_available"]:
        raise ValueError("guest /dev/uinput is unavailable")
    proof = {"purpose": PURPOSE, "host_process": manifest["process"], "uuid": manifest["uuid"],
             "network": manifest["network"], "loopback_ports": {key: manifest[key] for key in ("ssh_port", "vnc_port", "qmp_port")},
             "verified_loopback_listeners": listeners,
             "host_new_input_names": added, "host_atlas_input_nodes": [], "guest": guest}
    save(state / "doctor.json", proof)
    return proof


def stop(state):
    with operation_lease(state):
        return _stop(state)


def _stop(state, manifest=None):
    if manifest is None:
        if not (state / "vm.json").exists():
            return {"running": False}
        manifest = json.loads((state / "vm.json").read_text())
    if manifest["purpose"] != PURPOSE or manifest["state"] != str(state):
        raise ValueError("VM purpose or state identity differs")
    try:
        actual = identity(manifest["process"]["pid"])
    except (FileNotFoundError, ProcessLookupError, ValueError):
        actual = None
    if actual is not None:
        if _launch_pending(manifest, actual):
            try:
                _await_launch(state, manifest)
            except (FileNotFoundError, ProcessLookupError):
                actual = None
            else:
                actual = identity(manifest["process"]["pid"])
    if actual is not None:
        if actual != manifest["process"]:
            raise ValueError("QEMU process identity differs before stop")
        _validate_vm(state, manifest)
        qmp(manifest, "quit")
    deadline = time.monotonic() + 15
    while True:
        try:
            actual = identity(manifest["process"]["pid"])
        except (OSError, ValueError):
            break
        if actual != manifest["process"]:
            differing = sorted(key for key in actual.keys() | manifest["process"].keys()
                               if actual.get(key) != manifest["process"].get(key))
            raise ValueError(f"QEMU process identity differs during stop: {', '.join(differing)}; "
                             f"argv counts {len(actual['argv'])}/{len(manifest['process']['argv'])}")
        if time.monotonic() >= deadline:
            raise ValueError("owned QEMU did not exit within 15 seconds")
        time.sleep(0.1)
    try:
        os.waitpid(manifest["process"]["pid"], os.WNOHANG)
    except ChildProcessError:
        pass
    remaining = {key: value for key, value in host_inputs().items() if value.startswith("Atlas isolated pad ")}
    result = {"running": False, "qemu_process": manifest["process"], "host_atlas_input_nodes": remaining}
    save(state / "stopped.json", result)
    (state / "vm.json").unlink(missing_ok=True)
    (state / "qemu.pid").unlink(missing_ok=True)
    if remaining:
        raise ValueError("unexpected host Atlas controller exists")
    return result


def _main():
    def interrupted(signum, _frame):
        raise SystemExit(128 + signum)
    for signum in (signal.SIGTERM, signal.SIGHUP):
        signal.signal(signum, interrupted)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("operation", choices=["prepare", "bind-overlay", "start", "doctor", "dummy", "exec", "input", "stop", "sync"])
    parser.add_argument("--state", type=Path, default=DEFAULT_STATE)
    parser.add_argument("--provision", action="store_true")
    parser.add_argument("--overlay", type=Path, help="existing qcow2 to bind to the stopped fixture")
    parser.add_argument("--overlay-dir", type=Path, help="explicitly owned private directory containing the overlay")
    arguments = sys.argv[1:]
    separator = arguments.index("--") if "--" in arguments else len(arguments)
    command = arguments[separator + 1:]
    args = parser.parse_args(arguments[:separator])
    if args.operation == "bind-overlay":
        if args.overlay is None or args.overlay_dir is None:
            parser.error("bind-overlay requires --overlay and --overlay-dir")
    elif args.overlay is not None or args.overlay_dir is not None:
        parser.error("--overlay and --overlay-dir require bind-overlay")
    state = owned_state(args.state)
    with operation_lease(state):
        if args.operation == "prepare":
            result = _prepare(state)
        elif args.operation == "bind-overlay":
            result = _bind_overlay(state, args.overlay, args.overlay_dir)
        elif args.operation == "start":
            result = _start(state, args.provision)
        elif args.operation == "stop":
            result = _stop(state)
        elif args.operation == "sync":
            _copy_helpers(state)
            result = {"synced": True}
        else:
            proof = _doctor(state)
            manifest = owned_vm(state)
            if args.operation == "doctor":
                result = proof
            else:
                if manifest["network"] != "restricted":
                    raise ValueError("controller and game commands require restricted guest networking")
                if args.operation == "dummy":
                    evidence = "/mnt/shared/dummy/" + uuid.uuid4().hex[:16]
                    command = ["python3", "/mnt/shared/repo/tests/live/controller_check.py", "--state", evidence]
                elif args.operation == "input":
                    command = ["python3", "/mnt/shared/repo/tests/live/controller.py", *command]
                if not command:
                    parser.error("exec and input require a command after --")
                completed = guest_run(state, manifest, command, timeout=180)
                result = {"exit_code": completed.returncode, "stdout": completed.stdout, "stderr": completed.stderr}
    print(json.dumps(result, indent=2))


def main():
    try:
        _main()
    except subprocess.CalledProcessError as error:
        print(json.dumps({"exit_code": error.returncode, "stdout": error.stdout,
                          "stderr": error.stderr}, indent=2), file=sys.stderr, flush=True)
        if error.returncode < 0:
            signum = -error.returncode
            if signum not in (signal.SIGKILL, signal.SIGSTOP):
                signal.signal(signum, signal.SIG_DFL)
            os.kill(os.getpid(), signum)
        raise SystemExit(error.returncode)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        print(str(error), file=sys.stderr)
        raise SystemExit(1)
