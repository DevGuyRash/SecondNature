#!/usr/bin/env python3
import copy
from contextlib import contextmanager, ExitStack, redirect_stdout
import hashlib
import io
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time
from types import SimpleNamespace
import unittest
from unittest.mock import patch

sys.dont_write_bytecode = True
import vm_controller as vm


class OverlayChecks(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="atlas-overlay-guards-")
        self.addCleanup(temporary.cleanup)
        self.work = Path(temporary.name).resolve()
        self.state = self.work / "state"
        self.state.mkdir(mode=0o700)
        (self.state / "image").mkdir()
        self.base = self.state / "image" / vm.IMAGE_NAME
        self.base.write_bytes(b"independent approved cloud image fixture")
        self.directory = self.work / "owned-storage"
        self.directory.mkdir(mode=0o700)
        self.overlay = self.directory / "guest.qcow2"
        self.overlay.write_bytes(b"independent disposable OS fixture")
        self.overlay.chmod(0o600)
        self.fixture = {"purpose": vm.PURPOSE, "state": str(self.state),
                        "uuid": "d65c9017-548d-4146-bc96-1d1232e24dbe",
                        "host_boot_id": Path("/proc/sys/kernel/random/boot_id").read_text().strip(),
                        "image_sha256": hashlib.sha256(self.base.read_bytes()).hexdigest(),
                        "provisioned": True, "retained_seed": "unchanged", "retained_share": "unchanged"}
        vm.save(self.state / "fixture.json", self.fixture)
        self.pin = patch.object(vm, "IMAGE_PIN", self.fixture["image_sha256"])
        self.pin.start()
        self.addCleanup(self.pin.stop)
        self.images = []
        self.info = {"filename": str(self.overlay), "format": "qcow2",
                     "full-backing-filename": str(self.base), "backing-filename-format": "qcow2"}

        def metadata(argv, **kwargs):
            self.assertEqual([str(item) for item in argv],
                             ["qemu-img", "info", "-f", "qcow2", "--output=json", self.info["filename"]])
            self.images.append(argv)
            return SimpleNamespace(stdout=json.dumps(self.info))

        command = patch.object(vm, "run", side_effect=metadata)
        command.start()
        self.addCleanup(command.stop)

    def bind(self, path=None, directory=None):
        return vm.bind_overlay(self.state, path or self.overlay, directory or self.directory)

    def refused_without_write(self, operation, errors=(ValueError, OSError)):
        before = (self.state / "fixture.json").read_bytes()
        with self.assertRaises(errors):
            operation()
        self.assertEqual((self.state / "fixture.json").read_bytes(), before)

    def cli(self, operation):
        handlers = {number: signal.getsignal(number) for number in (signal.SIGTERM, signal.SIGHUP)}
        try:
            with patch.object(vm, "DEFAULT_STATE", self.state), patch.object(sys, "argv", ["vm_controller.py", operation]), redirect_stdout(io.StringIO()) as output:
                vm.main()
            return json.loads(output.getvalue())
        finally:
            for number, handler in handlers.items():
                signal.signal(number, handler)

    @contextmanager
    def simulated_vm(self, on_launch=None, on_guest=None, on_capture=None, on_admission=None):
        runtime = self.work / "runtime"
        runtime.mkdir(exist_ok=True)
        jar = runtime / "projectzomboid.jar"
        jar.write_bytes(b"independent approved runtime fixture")
        simulation = SimpleNamespace(launches=[], qmp=[], guest=[], process={}, alive=False,
                                     gated=False, reaped=[], argv=[], writer=None, uuid=self.fixture["uuid"])
        original_pipe, original_close, original_waitpid = os.pipe, os.close, os.waitpid
        original_argv = vm.qemu_argv

        def arguments(state, manifest):
            simulation.argv = original_argv(state, manifest)
            return simulation.argv

        def command(argv, **kwargs):
            argv = [str(item) for item in argv]
            if argv[:2] == ["qemu-img", "info"]:
                return SimpleNamespace(stdout=json.dumps(self.info))
            raise AssertionError("QEMU cannot detach through subprocess.run")

        def pipe():
            reader, simulation.writer = original_pipe()
            return reader, simulation.writer

        def fork():
            simulation.gated = True
            simulation.process = {"pid": 700001, "start_ticks": "734145", "exe": "/usr/bin/python3",
                                  "argv": ["python3", "vm_controller.py", "start"]}
            return 700001

        def close(descriptor):
            original_close(descriptor)
            if descriptor == simulation.writer:
                simulation.gated = False

        def write(descriptor, packet):
            self.assertEqual((descriptor, packet), (simulation.writer, b"1"))
            record = json.loads((self.state / "vm.json").read_text())
            self.assertEqual(record["process"]["start_ticks"], "734145")
            try:
                if on_admission:
                    on_admission(simulation)
            finally:
                simulation.launches.append(list(simulation.argv))
                simulation.process = {"pid": 700001, "start_ticks": "734145",
                                      "exe": "/usr/bin/qemu-system-x86_64", "argv": list(simulation.argv)}
                simulation.gated = False
                simulation.alive = True
            try:
                if on_launch:
                    on_launch(simulation)
            finally:
                (self.state / "qemu.pid").write_text("700001")
            return 1

        def waitpid(pid, flags):
            if pid != 700001:
                return original_waitpid(pid, flags)
            if pid in simulation.reaped:
                raise ChildProcessError(pid)
            if simulation.alive or simulation.gated:
                self.assertEqual(flags, os.WNOHANG)
                return (0, 0)
            simulation.reaped.append(pid)
            return (pid, 0)

        def identity(pid):
            self.assertEqual(pid, 700001)
            if simulation.gated and on_capture:
                on_capture(simulation)
            if not simulation.alive and not simulation.gated:
                raise ProcessLookupError(pid)
            return copy.deepcopy(simulation.process)

        def qmp(manifest, operation):
            simulation.qmp.append(operation)
            if operation == "quit":
                simulation.alive = False
                return None
            self.assertEqual(operation, "query-uuid")
            return {"UUID": simulation.uuid}

        def guest(state, manifest, argv, **kwargs):
            simulation.guest.append(argv)
            if on_guest:
                on_guest(simulation)
            report = {"guest": {key: self.fixture[key] for key in ("uuid", "host_boot_id")},
                      "mounts": {"filesystems": [
                          {"target": "/mnt/runtime", "source": "runtime", "fstype": "9p", "options": "ro"},
                          {"target": "/mnt/shared", "source": "shared", "fstype": "9p", "options": "rw"}]},
                      "uinput_available": True}
            return SimpleNamespace(stdout=json.dumps(report), returncode=0, stderr="")

        with ExitStack() as stack:
            for name, value in (("RUNTIME", runtime), ("JAR_PIN", hashlib.sha256(jar.read_bytes()).hexdigest()),
                                ("run", command), ("identity", identity), ("qmp", qmp),
                                ("qemu_argv", arguments),
                                ("guest_run", guest), ("host_inputs", lambda: {}),
                                ("free_ports", lambda: [22001, 5901, 22002]),
                                ("loopback_listeners", lambda manifest: [22001, 5901, 22002])):
                stack.enter_context(patch.object(vm, name, value))
            for name, value in (("pipe", pipe), ("fork", fork), ("close", close),
                                ("write", write), ("waitpid", waitpid)):
                stack.enter_context(patch.object(vm.os, name, value))
            stack.enter_context(patch.object(vm.shutil, "which", return_value="/usr/bin/qemu-system-x86_64"))
            yield simulation

    def provisioned_binding(self):
        manifest = self.bind()
        manifest["provisioned"] = True
        vm.save(self.state / "fixture.json", manifest)
        return manifest

    @contextmanager
    def process_reads(self, simulation, phases):
        original = vm.identity
        pending = iter(phases)

        def sample(pid):
            actual = original(pid)
            if simulation.alive:
                phase = next(pending, "stable")
                record = json.loads((self.state / "vm.json").read_text())
                if phase == "preexec":
                    return record["launch_process"]
                if phase == "empty-argv":
                    return {**record["process"], "argv": []}
                if phase == "exited":
                    simulation.alive = False
                    raise ProcessLookupError(pid)
            return actual

        with patch.object(vm, "identity", side_effect=sample), patch.object(vm.time, "sleep"):
            yield

    def test_binding_preserves_fixture_and_all_consumers_use_recorded_path(self):
        manifest = self.bind()
        expected = {**self.fixture, "provisioned": False, "overlay": manifest["overlay"]}
        self.assertEqual(manifest, expected)
        self.assertEqual(json.loads((self.state / "fixture.json").read_text()), expected)
        self.assertEqual(manifest["overlay"]["path"], str(self.overlay))
        self.assertEqual(manifest["overlay"]["directory"], str(self.directory))
        self.assertEqual(vm.stopped_overlay(self.state), self.overlay)
        self.overlay.write_bytes(b"ordinary guest writes change size and contents without rebinding")
        self.assertEqual(vm.overlay_path(self.state, manifest), self.overlay)
        manifest.update(network="restricted", ssh_port=22001, vnc_port=5901, qmp_port=22002)
        with patch.object(vm.shutil, "which", return_value="/usr/bin/qemu-system-x86_64"):
            argv = vm.qemu_argv(self.state, manifest)
            self.assertIn(f"file={self.overlay},if=virtio,format=qcow2,cache=unsafe", argv)
            self.assertIn(f"file={self.state / 'seed.iso'},if=virtio,format=raw,readonly=on", argv)
            self.assertIn(f"local,id=shared,path={self.state / 'shared'},security_model=mapped-xattr", argv)
            self.assertIn(f"local,id=runtime,path={vm.RUNTIME.resolve()},security_model=none,readonly=on", argv)
            self.assertIn("user,id=net0,restrict=on,hostfwd=tcp:127.0.0.1:22001-:22", argv)
            process = {"pid": 12345, "start_ticks": "987654321", "exe": "/usr/bin/qemu-system-x86_64", "argv": argv}
            manifest["process"] = process
            manifest["launch_process"] = process
            vm.save(self.state / "vm.json", manifest)
            with patch.object(vm, "identity", return_value=process), patch.object(vm, "qmp", return_value={"UUID": manifest["uuid"]}):
                self.assertEqual(vm.owned_vm(self.state), manifest)
                changed = copy.deepcopy(manifest)
                changed["process"]["argv"][argv.index("-drive") + 1] = "file=/foreign.qcow2,if=virtio,format=qcow2,cache=unsafe"
                vm.save(self.state / "vm.json", changed)
                with patch.object(vm, "identity", return_value=changed["process"]):
                    with self.assertRaises(ValueError):
                        vm.owned_vm(self.state)
                changed = copy.deepcopy(manifest)
                changed["overlay"]["directory"] = str(self.work)
                vm.save(self.state / "vm.json", changed)
                with self.assertRaises(ValueError):
                    vm.owned_vm(self.state)

    def test_legacy_fixture_keeps_fixed_overlay_path(self):
        legacy = self.state / "guest.qcow2"
        legacy.write_bytes(b"existing fixed disposable overlay")
        legacy.chmod(0o600)
        self.info["filename"] = str(legacy)
        self.assertEqual(vm.stopped_overlay(self.state), legacy)
        self.assertNotIn("overlay", json.loads((self.state / "fixture.json").read_text()))

    def test_malformed_explicit_bindings_never_select_a_legacy_disk_or_mutate(self):
        manifest = self.bind()
        legacy = self.state / "guest.qcow2"
        legacy.write_bytes(b"leftover legacy disk must not be selected")
        legacy.chmod(0o600)
        binding = manifest["overlay"]
        invalid = [None, False, 0, [], "legacy", {}, {**binding, "inode": True},
                   {**binding, "device": -1}, {**binding, "path": None},
                   {key: value for key, value in binding.items() if key != "backing_inode"},
                   {**binding, "unexpected": "field"}]
        image_reads = len(self.images)
        process = {"pid": 700001, "start_ticks": "734145", "exe": "/usr/bin/qemu-system-x86_64", "argv": []}
        for value in invalid:
            with self.subTest(binding=value):
                malformed = {**manifest, "overlay": value, "process": process, "network": "restricted",
                             "ssh_port": 22001, "vnc_port": 5901, "qmp_port": 22002}
                vm.save(self.state / "fixture.json", malformed)
                for operation in (lambda: vm.fixture_manifest(self.state),
                                  lambda: vm.overlay_path(self.state, malformed),
                                  lambda: vm.stopped_overlay(self.state),
                                  lambda: vm.qemu_argv(self.state, malformed),
                                  lambda: vm.start(self.state), self.bind):
                    self.refused_without_write(operation, errors=(ValueError,))
                vm.save(self.state / "vm.json", malformed)
                with patch.object(vm, "identity", return_value=process), patch.object(vm, "qmp") as qmp:
                    self.refused_without_write(lambda: vm.owned_vm(self.state), errors=(ValueError,))
                    self.refused_without_write(lambda: vm.stop(self.state), errors=(ValueError,))
                    qmp.assert_not_called()
                (self.state / "vm.json").unlink()
        self.assertEqual(len(self.images), image_reads)

    def test_private_modes_hard_links_and_public_base_policy(self):
        for mode in (0o400, 0o440, 0o644, 0o660, 0o700, 0o4600):
            with self.subTest(overlay_mode=oct(mode)):
                self.overlay.chmod(mode)
                self.refused_without_write(self.bind)
        self.overlay.chmod(0o600)
        for mode in (0o500, 0o600, 0o750, 0o2700):
            with self.subTest(directory_mode=oct(mode)):
                self.directory.chmod(mode)
                self.refused_without_write(self.bind)
        self.directory.chmod(0o700)
        linked = self.directory / "hard-link.qcow2"
        linked.hardlink_to(self.overlay)
        self.refused_without_write(self.bind)
        linked.unlink()
        self.assertEqual(self.images, [])
        for mode in (0o400, 0o600, 0o644):
            self.base.chmod(mode)
            self.assertEqual(self.bind()["overlay"]["path"], str(self.overlay))
        self.base.chmod(0o666)
        self.refused_without_write(self.bind)

    def test_legacy_overlay_requires_the_same_private_modes(self):
        legacy = self.state / "guest.qcow2"
        legacy.write_bytes(b"existing legacy fixture")
        legacy.chmod(0o644)
        self.info["filename"] = str(legacy)
        self.refused_without_write(lambda: vm.stopped_overlay(self.state))
        legacy.chmod(0o600)
        self.state.chmod(0o750)
        self.refused_without_write(lambda: vm.stopped_overlay(self.state))
        self.state.chmod(0o700)
        self.assertEqual(vm.stopped_overlay(self.state), legacy)

    def test_start_excludes_competing_public_and_cli_mutations_before_pidfile(self):
        manifest = self.provisioned_binding()
        other = self.directory / "other.qcow2"
        other.write_bytes(b"other private disk")
        other.chmod(0o600)
        script = '''
import json
from pathlib import Path
import sys
import vm_controller as vm
state, overlay, directory = map(Path, sys.argv[1:])
vm.DEFAULT_STATE = state
def forbidden_read(*args):
    raise AssertionError("fixture was read before contention refusal")
vm.fixture_manifest = forbidden_read
operations = [lambda: vm.bind_overlay(state, overlay, directory), lambda: vm.start(state),
              lambda: vm.stop(state), lambda: vm.prepare(state), lambda: vm.doctor(state),
              lambda: vm.copy_helpers(state)]
denied = 0
for operation in operations:
    try:
        operation()
    except ValueError as failure:
        assert str(failure) == "another fixture operation is active", str(failure)
        denied += 1
    else:
        raise AssertionError("competing public mutation was admitted")
for operation in ("prepare", "bind-overlay", "start", "stop", "sync", "doctor", "exec", "dummy", "input"):
    sys.argv = ["vm_controller.py", operation, "--state", str(state)]
    if operation == "bind-overlay":
        sys.argv += ["--overlay", str(overlay), "--overlay-dir", str(directory)]
    try:
        vm.main()
    except ValueError as failure:
        assert str(failure) == "another fixture operation is active", str(failure)
        denied += 1
    else:
        raise AssertionError("competing CLI operation was admitted")
print(json.dumps({"denied": denied}))
'''
        receipts = []

        def competing(simulation):
            completed = subprocess.run([sys.executable, "-B", "-c", script, str(self.state), str(other),
                                        str(self.directory)], cwd=Path(vm.__file__).parent,
                                       stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=10)
            self.assertEqual(completed.returncode, 0, completed.stdout + completed.stderr)
            receipts.append(json.loads(completed.stdout))
            self.assertTrue((self.state / "vm.json").exists())
            self.assertFalse((self.state / "qemu.pid").exists())

        with self.simulated_vm(on_launch=competing) as simulation:
            self.assertEqual(vm.start(self.state)["network"], "restricted")
            self.assertEqual(receipts, [{"denied": 15}])
            self.assertEqual(len(simulation.launches), 1)
            self.assertTrue(simulation.alive)
            self.assertEqual(vm.owned_vm(self.state)["overlay"], manifest["overlay"])
            self.assertEqual(vm.fixture_manifest(self.state)["overlay"], manifest["overlay"])
            with self.assertRaises(ValueError):
                vm.stopped_overlay(self.state)
            self.assertEqual(simulation.qmp.count("quit"), 0)
            vm.stop(self.state)
            self.assertFalse(simulation.alive)
            self.assertEqual(simulation.qmp.count("quit"), 1)
            self.assertEqual(vm.stopped_overlay(self.state), self.overlay)

    def test_binding_excludes_start_until_its_fixture_is_published(self):
        refusals = []

        def metadata(argv, **kwargs):
            with self.assertRaisesRegex(ValueError, "another fixture operation is active"):
                vm.start(self.state)
            refusals.append(True)
            return SimpleNamespace(stdout=json.dumps(self.info))

        with patch.object(vm, "run", side_effect=metadata):
            manifest = self.bind()
        self.assertEqual(refusals, [True])
        self.assertEqual(vm.fixture_manifest(self.state), manifest)
        self.assertEqual(vm.stopped_overlay(self.state), self.overlay)
        self.assertFalse((self.state / "vm.json").exists())
        self.assertFalse((self.state / "qemu.pid").exists())

    def test_provisioning_stops_without_recursive_admission_and_restarts_same_disk(self):
        manifest = self.bind()
        with self.simulated_vm() as simulation:
            self.assertEqual(vm.start(self.state, provision=True),
                             {"provisioned": True, "running": False, "next": "start without --provision"})
            self.assertFalse(simulation.alive)
            self.assertEqual(vm.fixture_manifest(self.state), {**manifest, "provisioned": True})
            self.assertEqual(vm.stopped_overlay(self.state), self.overlay)
            self.assertIn(["cloud-init", "status", "--wait"], simulation.guest)
            self.assertEqual(vm.start(self.state)["network"], "restricted")
            self.assertEqual(vm.owned_vm(self.state)["overlay"], manifest["overlay"])
            vm.stop(self.state)
            self.assertEqual(simulation.qmp.count("quit"), 2)
            self.assertEqual(len(simulation.launches), 2)
            for argv in simulation.launches:
                self.assertIn(f"file={self.overlay},if=virtio,format=qcow2,cache=unsafe", argv)
            self.assertFalse((self.state / "vm.json").exists())
            self.assertFalse((self.state / "qemu.pid").exists())

    def test_publication_failure_blocks_launch_and_readiness_cancellation_stops_it(self):
        manifest = self.provisioned_binding()
        save = vm.save

        def publication_failure(path, value):
            if path == self.state / "vm.json":
                raise OSError("independent ownership publication failure")
            return save(path, value)

        with self.simulated_vm() as simulation, patch.object(vm, "save", side_effect=publication_failure):
            with self.assertRaisesRegex(OSError, "independent ownership publication failure"):
                vm.start(self.state)
            self.assertEqual(simulation.qmp, [])
            self.assertEqual(simulation.launches, [])
            self.assertEqual(simulation.reaped, [700001])
            self.assertFalse(simulation.alive)
            self.assertFalse((self.state / "vm.json").exists())
            self.assertFalse((self.state / "qemu.pid").exists())
        self.assertEqual(vm.fixture_manifest(self.state), manifest)

        def cancellation(simulation):
            raise KeyboardInterrupt("independent launch cancellation")

        with self.simulated_vm(on_guest=cancellation) as simulation:
            with self.assertRaises(KeyboardInterrupt):
                vm.start(self.state)
            self.assertEqual(simulation.qmp.count("quit"), 1)
            self.assertFalse(simulation.alive)
            self.assertFalse((self.state / "vm.json").exists())
            self.assertFalse((self.state / "qemu.pid").exists())
        self.assertEqual(vm.stopped_overlay(self.state), self.overlay)

    def test_cli_cancellation_before_identity_and_after_admission_preserves_ownership(self):
        self.provisioned_binding()
        for error in (KeyboardInterrupt, SystemExit, OSError):
            def cancellation(simulation):
                raise error("independent launch boundary cancellation")

            for seam in ("on_capture", "on_admission", "on_launch"):
                with self.subTest(seam=seam, error=error), self.simulated_vm(**{seam: cancellation}) as simulation:
                    with self.assertRaises(error):
                        self.cli("start")
                    admitted = seam != "on_capture"
                    self.assertEqual(len(simulation.launches), int(admitted))
                    self.assertEqual(simulation.qmp.count("quit"), int(admitted))
                    self.assertEqual(simulation.reaped, [700001])
                    self.assertFalse(simulation.gated or simulation.alive)
                    self.assertFalse((self.state / "vm.json").exists())
                    self.assertFalse((self.state / "qemu.pid").exists())
                    self.assertEqual(self.cli("stop"), {"running": False})
                    self.assertEqual(vm.stopped_overlay(self.state), self.overlay)
                    with vm.operation_lease(self.state):
                        pass

    def test_gate_child_executes_only_after_admission_with_detached_stdio(self):
        manifest = self.provisioned_binding()
        manifest.update(network="restricted", ssh_port=22001, vnc_port=5901, qmp_port=22002)

        class ChildExit(BaseException):
            pass

        for packet in (b"", b"1"):
            with self.subTest(packet=packet), ExitStack() as stack:
                mocks = {name: stack.enter_context(patch.object(vm.os, name))
                         for name in ("pipe", "fork", "close", "read", "open", "dup2", "setsid", "execv", "_exit")}
                mocks["pipe"].return_value = (300, 301)
                mocks["fork"].return_value = 0
                mocks["read"].return_value = packet
                mocks["open"].side_effect = [302, 303]
                mocks["_exit"].side_effect = ChildExit
                stack.enter_context(patch.object(vm.shutil, "which", return_value="/usr/bin/qemu-system-x86_64"))
                stack.enter_context(patch.object(vm.signal, "pthread_sigmask", return_value=set()))
                with self.assertRaises(ChildExit):
                    vm._launch(self.state, manifest)
                if not packet:
                    mocks["execv"].assert_not_called()
                    mocks["setsid"].assert_not_called()
                    self.assertEqual(mocks["_exit"].call_args_list[0].args, (0,))
                else:
                    mocks["setsid"].assert_called_once_with()
                    self.assertEqual(mocks["dup2"].call_args_list[0].args, (302, 1))
                    self.assertEqual(mocks["dup2"].call_args_list[1].args, (302, 2))
                    self.assertEqual(mocks["dup2"].call_args_list[2].args, (303, 0))
                    executable, argv = mocks["execv"].call_args.args
                    self.assertEqual(executable, "/usr/bin/qemu-system-x86_64")
                    self.assertNotIn("-daemonize", argv)
                    self.assertIn(f"file={self.overlay},if=virtio,format=qcow2,cache=unsafe", argv)

    def test_cli_recovers_recorded_child_after_post_admission_identity_interruptions(self):
        self.provisioned_binding()
        with self.simulated_vm() as simulation:
            original = vm.identity

            def interrupted(pid):
                if simulation.alive:
                    raise KeyboardInterrupt("independent post-admission identity interruption")
                return original(pid)

            with patch.object(vm, "identity", side_effect=interrupted):
                with self.assertRaises(KeyboardInterrupt):
                    self.cli("start")
            self.assertTrue(simulation.alive)
            self.assertTrue((self.state / "vm.json").is_file())
            self.assertEqual(simulation.qmp, [])
            self.assertFalse(self.cli("stop")["running"])
            self.assertEqual(simulation.qmp.count("quit"), 1)
            self.assertFalse(simulation.alive)
            self.assertFalse((self.state / "vm.json").exists())
            self.assertFalse((self.state / "qemu.pid").exists())

    def test_cli_preserves_recovery_record_when_qmp_is_not_ready(self):
        self.provisioned_binding()
        with self.simulated_vm() as simulation:
            now = [0]

            def unavailable(manifest, operation):
                now[0] += 20
                raise ConnectionRefusedError("independent QMP readiness failure")

            with patch.object(vm, "qmp", side_effect=unavailable), patch.object(vm.time, "monotonic", side_effect=lambda: now[0]):
                with self.assertRaises(ConnectionRefusedError):
                    self.cli("start")
            self.assertTrue(simulation.alive)
            self.assertTrue((self.state / "vm.json").is_file())
            self.assertEqual(simulation.qmp, [])
            self.assertFalse(self.cli("stop")["running"])
            self.assertEqual(simulation.qmp.count("quit"), 1)
            self.assertFalse(simulation.alive)

    def test_cli_start_and_stop_wait_for_preexec_and_observed_empty_argv(self):
        fixture = self.provisioned_binding()
        for operation in ("start", "stop"):
            with self.subTest(operation=operation), self.simulated_vm() as simulation:
                if operation == "stop":
                    self.cli("start")
                with self.process_reads(simulation, ("preexec", "empty-argv", "empty-argv")):
                    result = self.cli(operation)
                if operation == "start":
                    record = json.loads((self.state / "vm.json").read_text())
                    self.assertEqual(result["host_process"], record["process"])
                    self.assertEqual(result["network"], "restricted")
                    self.assertEqual(result["uuid"], fixture["uuid"])
                    self.assertTrue(simulation.alive)
                    self.cli("stop")
                else:
                    self.assertFalse(result["running"])
                self.assertEqual(simulation.qmp.count("quit"), 1)
                self.assertEqual(simulation.reaped, [700001])
                self.assertFalse(simulation.alive)
                self.assertFalse((self.state / "vm.json").exists())
                self.assertFalse((self.state / "qemu.pid").exists())
                self.assertEqual(vm.fixture_manifest(self.state), fixture)

    def test_cli_transition_timeout_preserves_ownership_without_quitting(self):
        fixture = self.provisioned_binding()
        for operation in ("start", "stop"):
            for phase in ("preexec", "empty-argv"):
                with self.subTest(operation=operation, phase=phase), self.simulated_vm() as simulation:
                    if operation == "stop":
                        self.cli("start")
                    simulation.qmp.clear()
                    ticks = iter(range(0, 160, 16))
                    with self.process_reads(simulation, [phase] * 8), patch.object(vm.time, "monotonic", side_effect=lambda: next(ticks)):
                        with self.assertRaisesRegex(ValueError, "did not start within 15 seconds"):
                            self.cli(operation)
                    self.assertTrue(simulation.alive)
                    self.assertEqual(simulation.qmp, [])
                    self.assertEqual(simulation.reaped, [])
                    record = json.loads((self.state / "vm.json").read_text())
                    self.assertEqual(record["process"], simulation.process)
                    self.assertEqual(record["overlay"], fixture["overlay"])
                    self.assertTrue((self.state / "qemu.pid").exists())
                    self.assertFalse(self.cli("stop")["running"])
                    self.assertEqual(simulation.qmp.count("quit"), 1)
                    self.assertEqual(simulation.reaped, [700001])
                    self.assertFalse((self.state / "vm.json").exists())
                    self.assertFalse((self.state / "qemu.pid").exists())
                    self.assertEqual(vm.fixture_manifest(self.state), fixture)

    def test_cli_transition_exit_cleans_only_the_recorded_child(self):
        self.provisioned_binding()
        for operation in ("start", "stop"):
            with self.subTest(operation=operation), self.simulated_vm() as simulation:
                if operation == "stop":
                    self.cli("start")
                simulation.qmp.clear()
                with self.process_reads(simulation, ("empty-argv", "empty-argv", "exited")):
                    if operation == "start":
                        with self.assertRaises(ProcessLookupError):
                            self.cli(operation)
                    else:
                        self.assertFalse(self.cli(operation)["running"])
                self.assertFalse(simulation.alive)
                self.assertEqual(simulation.qmp, [])
                self.assertEqual(simulation.reaped, [700001])
                self.assertFalse((self.state / "vm.json").exists())
                self.assertFalse((self.state / "qemu.pid").exists())

    def test_cli_transition_never_relaxes_doctor_or_legacy_identity(self):
        self.provisioned_binding()
        with self.simulated_vm() as simulation:
            self.cli("start")
            original = json.loads((self.state / "vm.json").read_text())
            for legacy in (False, True):
                with self.subTest(legacy=legacy):
                    record = copy.deepcopy(original)
                    if legacy:
                        record.pop("launch_process")
                    vm.save(self.state / "vm.json", record)
                    before = (self.state / "vm.json").read_bytes()
                    with self.process_reads(simulation, ("empty-argv",)):
                        with self.assertRaises(ValueError):
                            self.cli("doctor")
                    if legacy:
                        with self.process_reads(simulation, ("empty-argv",)):
                            with self.assertRaises(ValueError):
                                self.cli("stop")
                    self.assertTrue(simulation.alive)
                    self.assertEqual(simulation.qmp.count("quit"), 0)
                    self.assertEqual((self.state / "vm.json").read_bytes(), before)
            vm.save(self.state / "vm.json", original)
            self.assertFalse(self.cli("stop")["running"])

    def test_cli_rejects_wrong_identity_after_exec_transition(self):
        self.provisioned_binding()
        changes = ({"pid": 700002}, {"start_ticks": "734146"}, {"exe": "/foreign/qemu"},
                   {"argv": ["/foreign/process"]}, {"pid": 700002, "argv": []},
                   {"start_ticks": "734146", "argv": []}, {"exe": "/foreign/qemu", "argv": []},
                   {"uuid": "ffffffff-ffff-ffff-ffff-ffffffffffff"})
        for operation in ("start", "stop"):
            for change in changes:
                def changed(simulation):
                    if "uuid" in change:
                        simulation.uuid = change["uuid"]
                    else:
                        simulation.process.update(copy.deepcopy(change))

                with self.subTest(operation=operation, change=change), self.simulated_vm(on_launch=changed if operation == "start" else None) as simulation:
                    if operation == "stop":
                        self.cli("start")
                        changed(simulation)
                    simulation.qmp.clear()
                    with self.process_reads(simulation, ("empty-argv", "empty-argv")):
                        with self.assertRaisesRegex(ValueError, "QEMU (process identity|UUID) differs"):
                            self.cli(operation)
                    self.assertTrue(simulation.alive)
                    self.assertEqual(simulation.qmp.count("quit"), 0)
                    self.assertEqual(simulation.reaped, [])
                    record = json.loads((self.state / "vm.json").read_text())
                    self.assertTrue((self.state / "qemu.pid").exists())
                    simulation.process = copy.deepcopy(record["process"])
                    simulation.uuid = self.fixture["uuid"]
                    self.assertFalse(self.cli("stop")["running"])
                    self.assertEqual(simulation.qmp.count("quit"), 1)
                    self.assertEqual(simulation.reaped, [700001])

    def test_cli_cleans_exited_child_record_without_quitting_a_pidfile_process(self):
        self.provisioned_binding()
        with self.simulated_vm() as simulation:
            self.cli("start")
            simulation.alive = False
            (self.state / "qemu.pid").write_text("700002")
            self.assertFalse(self.cli("stop")["running"])
            self.assertEqual(simulation.qmp.count("quit"), 0)
            self.assertEqual(simulation.reaped, [700001])
            self.assertFalse((self.state / "vm.json").exists())
            self.assertFalse((self.state / "qemu.pid").exists())

    def test_fork_failure_and_interrupted_publication_admit_no_qemu(self):
        self.provisioned_binding()
        original_save = vm.save
        original_mask = signal.pthread_sigmask(signal.SIG_BLOCK, set())
        for seam in ("fork", "before_publication", "after_publication"):
            with self.subTest(seam=seam), self.simulated_vm() as simulation, ExitStack() as stack:
                if seam == "fork":
                    stack.enter_context(patch.object(vm.os, "fork", side_effect=OSError("independent fork failure")))
                else:
                    def publication(path, value):
                        if path != self.state / "vm.json":
                            return original_save(path, value)
                        if seam == "after_publication":
                            original_save(path, value)
                        raise OSError("independent publication failure")
                    stack.enter_context(patch.object(vm, "save", side_effect=publication))
                with self.assertRaises(OSError):
                    self.cli("start")
                self.assertEqual(simulation.launches, [])
                self.assertEqual(simulation.qmp, [])
                self.assertFalse(simulation.gated or simulation.alive)
                self.assertFalse((self.state / "vm.json").exists())
                self.assertFalse((self.state / "qemu.pid").exists())
                self.assertEqual(signal.pthread_sigmask(signal.SIG_BLOCK, set()), original_mask)
                self.assertEqual(vm.stopped_overlay(self.state), self.overlay)

    def test_cli_stop_keeps_all_identity_guards_after_gated_launch(self):
        manifest = self.provisioned_binding()
        guards = ("foreign_pid", "reused_pid", "foreign_executable", "foreign_arguments", "host_boot", "fixture", "disk", "qmp_uuid")
        for guard in guards:
            with self.subTest(guard=guard), self.simulated_vm() as simulation:
                self.cli("start")
                record = json.loads((self.state / "vm.json").read_text())
                original_process = copy.deepcopy(simulation.process)
                retained = self.overlay.with_suffix(".retained")
                if guard == "foreign_pid":
                    simulation.process["pid"] = 700002
                elif guard == "reused_pid":
                    simulation.process["start_ticks"] = "734146"
                elif guard == "foreign_executable":
                    record["process"]["exe"] = simulation.process["exe"] = "/foreign/qemu"
                elif guard == "foreign_arguments":
                    record["process"]["argv"] = simulation.process["argv"] = ["/foreign/process"]
                elif guard == "host_boot":
                    record["host_boot_id"] = "another-kernel-boot"
                elif guard == "fixture":
                    changed = copy.deepcopy(manifest)
                    changed["overlay"]["inode"] += 1
                    vm.save(self.state / "fixture.json", changed)
                elif guard == "disk":
                    self.overlay.rename(retained)
                    self.overlay.write_bytes(b"replaced private disk")
                    self.overlay.chmod(0o600)
                else:
                    simulation.uuid = "ffffffff-ffff-ffff-ffff-ffffffffffff"
                vm.save(self.state / "vm.json", record)
                with self.assertRaises(ValueError):
                    self.cli("stop")
                self.assertTrue(simulation.alive)
                self.assertEqual(simulation.qmp.count("quit"), 0)
                self.assertTrue((self.state / "vm.json").exists())
                simulation.process = original_process
                simulation.uuid = self.fixture["uuid"]
                if retained.exists():
                    self.overlay.unlink()
                    retained.rename(self.overlay)
                vm.save(self.state / "fixture.json", manifest)
                record["process"] = original_process
                record["host_boot_id"] = manifest["host_boot_id"]
                vm.save(self.state / "vm.json", record)
                self.assertFalse(self.cli("stop")["running"])
                self.assertFalse(simulation.alive)

    def test_cli_accepts_only_exact_legacy_daemon_arguments_for_old_records(self):
        self.provisioned_binding()
        cases = ((True, "16384", 0, False), (True, "8192", 0, False), (True, "16384", 1, False),
                 (True, "4096", 1, False), (True, "8192", 2, False), (True, "8192", 1, True),
                 (False, "8192", 1, False), (True, "8192", 1, False))
        for legacy, memory, daemons, extra in cases:
            with self.subTest(legacy=legacy, memory=memory, daemons=daemons, extra=extra), self.simulated_vm() as simulation:
                self.cli("start")
                original = json.loads((self.state / "vm.json").read_text())
                record = copy.deepcopy(original)
                if legacy:
                    record.pop("launch_process")
                record["process"]["argv"][record["process"]["argv"].index("-m") + 1] = memory
                record["process"]["argv"].extend(["-daemonize"] * daemons)
                if extra:
                    record["process"]["argv"].append("-foreign-option")
                simulation.process = copy.deepcopy(record["process"])
                vm.save(self.state / "vm.json", record)
                if legacy and memory == "8192" and daemons == 1 and not extra:
                    self.assertFalse(self.cli("stop")["running"])
                    self.assertFalse(simulation.alive)
                    self.assertEqual(simulation.qmp.count("quit"), 1)
                else:
                    with self.assertRaises(ValueError):
                        self.cli("stop")
                    self.assertTrue(simulation.alive)
                    self.assertEqual(simulation.qmp.count("quit"), 0)
                    simulation.process = copy.deepcopy(original["process"])
                    vm.save(self.state / "vm.json", original)
                    self.cli("stop")

    def test_failed_launch_cleanup_preserves_process_and_binding_guards(self):
        self.provisioned_binding()

        def changed_process(simulation):
            simulation.process["argv"] = ["/foreign/process"]

        with self.simulated_vm(on_launch=changed_process) as simulation:
            with self.assertRaisesRegex(ValueError, "QEMU process identity differs"):
                vm.start(self.state)
            self.assertTrue(simulation.alive)
            self.assertEqual(simulation.qmp, [])
            self.assertTrue((self.state / "vm.json").exists())
            self.assertTrue((self.state / "qemu.pid").exists())
            with self.assertRaises(ValueError):
                vm.stop(self.state)
            self.assertEqual(simulation.qmp, [])

    def test_stop_refuses_a_changed_fixture_binding_until_the_owned_binding_is_restored(self):
        manifest = self.provisioned_binding()
        other = self.directory / "other.qcow2"
        other.write_bytes(b"different private disk")
        other.chmod(0o600)
        metadata = other.stat()
        changed = copy.deepcopy(manifest)
        changed["overlay"].update(path=str(other), device=metadata.st_dev, inode=metadata.st_ino)
        with self.simulated_vm() as simulation:
            vm.start(self.state)
            vm.save(self.state / "fixture.json", changed)
            for operation in (lambda: vm.owned_vm(self.state), lambda: vm.stop(self.state)):
                with self.assertRaisesRegex(ValueError, "VM overlay binding differs"):
                    operation()
            self.assertTrue(simulation.alive)
            self.assertEqual(simulation.qmp.count("quit"), 0)
            self.assertTrue((self.state / "vm.json").exists())
            vm.save(self.state / "fixture.json", manifest)
            vm.stop(self.state)
            self.assertFalse(simulation.alive)
            self.assertEqual(simulation.qmp.count("quit"), 1)

    def test_foreign_alias_special_and_shared_paths_are_refused_before_image_read(self):
        foreign = self.work / "foreign.qcow2"
        foreign.write_bytes(b"foreign file")
        link = self.directory / "alias.qcow2"
        link.symlink_to(self.overlay)
        directory_link = self.work / "directory-alias"
        directory_link.symlink_to(self.directory)
        fifo = self.directory / "special.qcow2"
        os.mkfifo(fifo)
        for path, directory in ((foreign, self.directory), (link, self.directory),
                                (self.overlay, directory_link), (fifo, self.directory),
                                (self.directory / ".." / self.directory.name / self.overlay.name, self.directory)):
            with self.subTest(path=path, directory=directory):
                self.refused_without_write(lambda: self.bind(path, directory))
        self.directory.chmod(0o755)
        self.refused_without_write(self.bind)
        self.directory.chmod(0o700)
        with patch.object(vm.os, "geteuid", return_value=os.geteuid() + 1):
            self.refused_without_write(self.bind)
        self.assertEqual(self.images, [])

    def test_live_and_dangling_ownership_records_block_binding_and_start(self):
        for name in ("vm.json", "qemu.pid"):
            record = self.state / name
            for dangling in (False, True):
                if dangling:
                    record.symlink_to(self.state / "missing-owner")
                else:
                    record.write_text("existing ownership")
                self.refused_without_write(self.bind)
                self.refused_without_write(lambda: vm.start(self.state, provision=True))
                record.unlink()
        self.assertEqual(self.images, [])

    def test_wrong_backing_external_data_and_lock_failures_preserve_fixture(self):
        for change in ({"full-backing-filename": "/foreign/base.qcow2"},
                       {"backing-filename-format": "raw"}, {"format": "raw"},
                       {"format-specific": {"data": {"data-file": "/foreign/data.raw"}}}):
            original = self.info.copy()
            self.info.update(change)
            self.refused_without_write(self.bind)
            self.info = original
        with patch.object(vm, "run", side_effect=subprocess.CalledProcessError(1, ["qemu-img"], stderr="image is locked")):
            self.refused_without_write(self.bind, errors=(subprocess.CalledProcessError,))
        self.base.write_bytes(b"unapproved cloud image")
        self.refused_without_write(self.bind)

    def test_replaced_overlay_and_backing_fail_recorded_identity(self):
        manifest = self.bind()
        for path in (self.overlay, self.base):
            retained = path.with_suffix(".retained")
            path.rename(retained)
            path.write_bytes(retained.read_bytes())
            with self.assertRaises(ValueError):
                vm.overlay_path(self.state, manifest)
            path.unlink()
            retained.rename(path)

    def test_cli_reports_remote_command_failure_and_preserves_success(self):
        self.provisioned_binding()
        fork, waitpid = os.fork, os.waitpid
        with self.simulated_vm() as simulation:
            vm.start(self.state)
            guest = vm.guest_run

            def execute(state, manifest, argv, **kwargs):
                if argv == ["independent-command"]:
                    return subprocess.run([sys.executable, "-c", script], check=True, text=True,
                                          capture_output=True, timeout=10)
                return guest(state, manifest, argv, **kwargs)

            for status in (0, 23):
                script = ("import sys; print('independent stdout'); "
                          "print('independent stderr', file=sys.stderr); "
                          f"sys.exit({status})")
                stdout_path, stderr_path = self.work / "cli.stdout", self.work / "cli.stderr"
                with self.subTest(status=status), patch.object(vm, "DEFAULT_STATE", self.state), \
                        patch.object(vm, "guest_run", side_effect=execute), \
                        patch.object(sys, "argv", ["vm_controller.py", "exec", "--", "independent-command"]), \
                        stdout_path.open("w") as stdout, stderr_path.open("w") as stderr:
                    pid = fork()
                    if pid == 0:
                        os.dup2(stdout.fileno(), 1)
                        os.dup2(stderr.fileno(), 2)
                        try:
                            vm.main()
                        except SystemExit as error:
                            sys.stdout.flush()
                            sys.stderr.flush()
                            os._exit(error.code)
                        sys.stdout.flush()
                        sys.stderr.flush()
                        os._exit(0)
                    _, child_status = waitpid(pid, 0)
                self.assertEqual(os.waitstatus_to_exitcode(child_status), status)
                output, error = stdout_path.read_text(), stderr_path.read_text()
                result = json.loads(error if status else output)
                self.assertEqual(output if status else error, "")
                self.assertEqual(result, {"exit_code": status, "stdout": "independent stdout\n",
                                          "stderr": "independent stderr\n"})
            self.assertNotIn("quit", simulation.qmp)

    def test_cli_preserves_remote_signal_status(self):
        script = ("import signal, subprocess, vm_controller as vm; "
                  "failure = subprocess.CalledProcessError(-signal.SIGTERM, ['remote'], "
                  "output='signal stdout', stderr='signal stderr'); "
                  "vm._main = lambda: (_ for _ in ()).throw(failure); vm.main()")
        completed = subprocess.run([sys.executable, "-B", "-c", script],
                                   cwd=Path(vm.__file__).parent, stdin=subprocess.DEVNULL,
                                   capture_output=True, text=True, timeout=10)
        self.assertEqual(completed.returncode, -signal.SIGTERM)
        self.assertEqual(json.loads(completed.stderr), {"exit_code": -signal.SIGTERM,
                         "stdout": "signal stdout", "stderr": "signal stderr"})
        self.assertEqual(completed.stdout, "")

    def test_cli_requires_explicit_flags_and_refuses_foreign_state(self):
        cases = [(["--help"], 0, "bind-overlay"),
                 (["bind-overlay"], 2, "requires --overlay and --overlay-dir"),
                 (["start", "--overlay", str(self.overlay)], 2, "require bind-overlay"),
                 (["bind-overlay", "--state", str(self.state), "--overlay", str(self.overlay),
                   "--overlay-dir", str(self.directory)], 1, "explicitly owned controller-vm directory")]
        for arguments, code, expected in cases:
            completed = subprocess.run([sys.executable, "-B", str(Path(vm.__file__)), *arguments],
                                       stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=10)
            self.assertEqual(completed.returncode, code, completed.stderr)
            self.assertIn(expected, completed.stdout + completed.stderr)
        self.assertEqual(json.loads((self.state / "fixture.json").read_text()), self.fixture)

    def test_identity_samples_and_failures(self):
        proc = self.work / "proc" / "42"
        proc.mkdir(parents=True)
        stat = proc / "stat"
        stat.write_text("42 (owned) S " + "0 " * 18 + "123\n")
        (proc / "exe").symlink_to(sys.executable)
        (proc / "cmdline").write_bytes(b"foreign\0arg\0")
        original_path = vm.Path

        def path(value):
            return self.work / "proc" if value == "/proc" else original_path(value)

        with patch.object(vm, "Path", side_effect=path):
            expected = {"pid": 42, "start_ticks": "123", "exe": str(Path(sys.executable).resolve()),
                        "argv": ["foreign", "arg"]}
            self.assertEqual(vm.identity(42), expected)
            read_bytes = Path.read_bytes
            attempts = 0

            def transient_cmdline(file):
                nonlocal attempts
                attempts += 1
                if attempts == 1:
                    raise FileNotFoundError(file)
                return read_bytes(file)

            with patch.object(Path, "read_bytes", autospec=True, side_effect=transient_cmdline):
                self.assertEqual(vm.identity(42), expected)
            resolve = Path.resolve
            attempts = 0

            def transient_exe(file, *args, **kwargs):
                nonlocal attempts
                attempts += 1
                if attempts == 1:
                    raise FileNotFoundError(file)
                return resolve(file, *args, **kwargs)

            with patch.object(Path, "resolve", autospec=True, side_effect=transient_exe):
                self.assertEqual(vm.identity(42), expected)
            with patch.object(Path, "read_bytes", autospec=True,
                              side_effect=[b"old\0", b"new\0", b"new\0", b"new\0"]):
                self.assertEqual(vm.identity(42), {**expected, "argv": ["new"]})
            with patch.object(Path, "read_bytes", autospec=True,
                              side_effect=[b"old\0", b"new\0"] * 5):
                with self.assertRaises(vm.UnstableProcessIdentity):
                    vm.identity(42)
            with patch.object(Path, "read_bytes", autospec=True, side_effect=PermissionError):
                with self.assertRaises(vm.UnstableProcessIdentity):
                    vm.identity(42)
            (proc / "cmdline").write_bytes(b"")
            self.assertEqual(vm.identity(42), {**expected, "argv": []})
            (proc / "exe").unlink()
            with self.assertRaises(vm.UnstableProcessIdentity):
                vm.identity(42)
            stat.write_text("42 (owned) Z " + "0 " * 18 + "123\n")
            with self.assertRaises(ProcessLookupError):
                vm.identity(42)
            stat.write_text("malformed")
            with self.assertRaises(vm.UnstableProcessIdentity):
                vm.identity(42)
            stat.unlink()
            with self.assertRaises(ProcessLookupError):
                vm.identity(42)

    def test_identity_observes_owned_exec_and_exit(self):
        pid = os.fork()
        if pid == 0:
            os.execv("/bin/sleep", ["sleep", "10"])
        try:
            deadline = time.monotonic() + 5
            exe = str(Path("/bin/sleep").resolve())
            argv = ["sleep", "10"]
            while True:
                try:
                    actual = vm.identity(pid)
                except vm.UnstableProcessIdentity:
                    actual = None
                # exec can expose the new exe while cmdline is still empty.
                # Observe the complete child identity rather than that transition.
                if actual is not None and actual["exe"] == exe and actual["argv"] == argv:
                    break
                if time.monotonic() >= deadline:
                    self.fail(f"owned child identity did not settle: {actual!r}")
                time.sleep(0.01)
        finally:
            os.kill(pid, signal.SIGTERM)
            os.waitpid(pid, 0)
        with self.assertRaises(ProcessLookupError):
            vm.identity(pid)

    def test_unstable_identity_preserves_stop_records(self):
        self.provisioned_binding()
        for after_quit in (False, True):
            with self.subTest(after_quit=after_quit), self.simulated_vm() as simulation:
                self.cli("start")
                original = vm.identity
                calls = 0

                def unstable(pid):
                    nonlocal calls
                    calls += 1
                    if not after_quit or calls == 3:
                        raise vm.UnstableProcessIdentity("unreadable")
                    return original(pid)

                with patch.object(vm, "identity", side_effect=unstable):
                    with self.assertRaises(vm.UnstableProcessIdentity):
                        self.cli("stop")
                self.assertTrue((self.state / "vm.json").exists())
                self.assertTrue((self.state / "qemu.pid").exists())
                self.assertEqual(simulation.qmp.count("quit"), int(after_quit))
                self.cli("stop")

    def test_launch_retries_unstable_identity_but_not_foreign_identity(self):
        self.provisioned_binding()
        with self.simulated_vm() as simulation:
            original = vm.identity
            calls = 0

            def transient(pid):
                nonlocal calls
                calls += 1
                if calls == 2:
                    raise vm.UnstableProcessIdentity("transient")
                return original(pid)

            with patch.object(vm, "identity", side_effect=transient), patch.object(vm.time, "sleep"):
                self.cli("start")
            self.assertGreater(calls, 2)
            self.cli("stop")

        with self.simulated_vm() as simulation:
            self.cli("start")
            simulation.process["argv"] = ["foreign"]
            with self.assertRaises(ValueError):
                vm._await_launch(self.state, json.loads((self.state / "vm.json").read_text()))
            self.assertEqual(simulation.qmp.count("quit"), 0)
            simulation.process = json.loads((self.state / "vm.json").read_text())["process"]
            self.cli("stop")


if __name__ == "__main__":
    unittest.main()
