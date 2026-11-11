#!/usr/bin/env python3
"""Own a disposable private Linux kernel for native controller verification."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import signal
import socket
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
PACKAGES = ["build-essential", "python3", "xvfb", "x11vnc", "xdotool", "xclip", "xauth",
            "libgl1-mesa-dri", "libglx-mesa0", "mesa-utils", "libxrandr2", "libxcursor1",
            "libxi6", "libxinerama1", "libxtst6", "libxxf86vm1", "libasound2t64",
            "libpulse0", "libglib2.0-0t64", "libnss3", "libgtk-3-0t64", "unzip"]


def digest(path):
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


def save(path, value):
    temporary = path.with_suffix(".tmp")
    temporary.write_text(json.dumps(value, indent=2) + "\n")
    temporary.chmod(0o600)
    temporary.replace(path)


def run(argv, **kwargs):
    return subprocess.run([str(item) for item in argv], check=True, text=True,
                          capture_output=True, timeout=kwargs.pop("timeout", 120), **kwargs)


def identity(pid):
    proc = Path("/proc") / str(pid)
    fields = (proc / "stat").read_text().rsplit(")", 1)[1].split()
    if fields[0] == "Z":
        raise ValueError("owned QEMU process exited")
    return {"pid": pid, "start_ticks": fields[19], "exe": str((proc / "exe").resolve(strict=True)),
            "argv": [x.decode() for x in (proc / "cmdline").read_bytes().split(b"\0") if x]}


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
    manifest = json.loads((state / "vm.json").read_text())
    if manifest["purpose"] != PURPOSE or manifest["state"] != str(state):
        raise ValueError("VM purpose or state identity differs")
    if identity(manifest["process"]["pid"]) != manifest["process"]:
        raise ValueError("QEMU process identity differs")
    if manifest["process"]["exe"] != str(Path(shutil.which("qemu-system-x86_64")).resolve()):
        raise ValueError("QEMU executable differs")
    if manifest["process"]["argv"] != qemu_argv(state, manifest):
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
    target = state / "shared/repo/tests/live"
    target.mkdir(parents=True, exist_ok=True)
    for name in ("controller.py", "controller_capture.c", "controller_receiver.c", "controller_check.py",
                 "vm_controller_guest.py", "driver.py"):
        shutil.copy2(ROOT / "tests/live" / name, target / name)
    (state / "shared/repo/tools").mkdir(exist_ok=True)
    shutil.copy2(ROOT / "tools/probe.py", state / "shared/repo/tools/probe.py")


def prepare(state):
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
    run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "KnoxAtlas disposable VM", "-f", state / "id_ed25519"])
    shared = state / "shared"
    shared.mkdir(mode=0o700)
    shutil.copytree(CACHE, shared / "game/client")
    cache_manifest.update({"game": "/mnt/runtime", "state": "/mnt/shared/game", "processes": {}})
    save(shared / "game/probe.json", cache_manifest)
    copy_helpers(state)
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
            "-machine", "q35,accel=kvm", "-cpu", "host", "-smp", "4", "-m", "8192", "-nodefaults",
            "-drive", f"file={state / 'guest.qcow2'},if=virtio,format=qcow2,cache=unsafe",
            "-drive", f"file={state / 'seed.iso'},if=virtio,format=raw,readonly=on",
            "-fsdev", f"local,id=runtime,path={RUNTIME.resolve()},security_model=none,readonly=on",
            "-device", "virtio-9p-pci,fsdev=runtime,mount_tag=runtime",
            "-fsdev", f"local,id=shared,path={state / 'shared'},security_model=mapped-xattr",
            "-device", "virtio-9p-pci,fsdev=shared,mount_tag=shared",
            "-netdev", network, "-device", "virtio-net-pci,netdev=net0",
            "-device", "virtio-vga", "-vnc", f"127.0.0.1:{manifest['vnc_port'] - 5900}",
            "-qmp", f"tcp:127.0.0.1:{manifest['qmp_port']},server=on,wait=off",
            "-display", "none", "-serial", f"file:{state / 'serial.log'}", "-monitor", "none",
            "-pidfile", str(state / "qemu.pid"), "-daemonize"]


def start(state, provision=False):
    manifest = json.loads((state / "fixture.json").read_text())
    if (state / "vm.json").exists():
        raise ValueError("a prior VM record exists; stop it before starting")
    if not provision and not manifest["provisioned"]:
        raise ValueError("first start requires --provision for official guest package downloads")
    if provision and manifest["provisioned"]:
        raise ValueError("provisioning is already complete")
    if digest(RUNTIME / "projectzomboid.jar") != JAR_PIN:
        raise ValueError("runtime JAR changed")
    manifest["ssh_port"], manifest["vnc_port"], manifest["qmp_port"] = free_ports()
    manifest["network"] = "package-provisioning" if provision else "restricted"
    run(qemu_argv(state, manifest))
    manifest["process"] = identity(int((state / "qemu.pid").read_text()))
    save(state / "vm.json", manifest)
    try:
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
            save(state / "fixture.json", {k: v for k, v in manifest.items() if k not in ("process", "ssh_port", "vnc_port", "qmp_port", "network")})
            stop(state)
            return {"provisioned": True, "running": False, "next": "start without --provision"}
        return doctor(state)
    except BaseException:
        stop(state)
        raise


def doctor(state):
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
        if actual != manifest["process"]:
            raise ValueError("QEMU process identity differs before stop")
        owned_vm(state)
        qmp(manifest, "quit")
    deadline = time.monotonic() + 15
    while True:
        try:
            actual = identity(manifest["process"]["pid"])
        except (OSError, ValueError):
            break
        if actual != manifest["process"]:
            raise ValueError("QEMU PID was reused during stop")
        if time.monotonic() >= deadline:
            raise ValueError("owned QEMU did not exit within 15 seconds")
        time.sleep(0.1)
    remaining = {key: value for key, value in host_inputs().items() if value.startswith("Atlas isolated pad ")}
    result = {"running": False, "qemu_process": manifest["process"], "host_atlas_input_nodes": remaining}
    save(state / "stopped.json", result)
    (state / "vm.json").unlink()
    (state / "qemu.pid").unlink(missing_ok=True)
    if remaining:
        raise ValueError("unexpected host Atlas controller exists")
    return result


def main():
    def interrupted(signum, _frame):
        raise SystemExit(128 + signum)
    for signum in (signal.SIGTERM, signal.SIGHUP):
        signal.signal(signum, interrupted)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("operation", choices=["prepare", "start", "doctor", "dummy", "exec", "input", "stop", "sync"])
    parser.add_argument("--state", type=Path, default=DEFAULT_STATE)
    parser.add_argument("--provision", action="store_true")
    arguments = sys.argv[1:]
    separator = arguments.index("--") if "--" in arguments else len(arguments)
    command = arguments[separator + 1:]
    args = parser.parse_args(arguments[:separator])
    state = owned_state(args.state)
    if args.operation == "prepare":
        result = prepare(state)
    elif args.operation == "start":
        result = start(state, args.provision)
    elif args.operation == "stop":
        result = stop(state)
    elif args.operation == "sync":
        copy_helpers(state)
        result = {"synced": True}
    else:
        proof = doctor(state)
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


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        print(str(error), file=sys.stderr)
        if isinstance(error, subprocess.CalledProcessError):
            print(error.stdout, error.stderr, file=sys.stderr)
        raise SystemExit(1)
