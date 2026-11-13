#!/usr/bin/env python3
"""Exercise exclusive native controller capture without touching a game or physical device."""

import argparse
import ctypes
import concurrent.futures
import importlib.util
import json
import os
from pathlib import Path
import select
import signal
import socket
import subprocess
import sys
import time

import controller


def lines(process, expected, timeout=5):
    deadline = time.monotonic() + timeout
    result = []
    pending = b""
    while len(result) < expected:
        remaining = deadline - time.monotonic()
        if remaining <= 0 or not select.select([process.stdout], [], [], remaining)[0]:
            raise AssertionError(f"receiver returned {result}, expected {expected} messages")
        data = os.read(process.stdout.fileno(), 65536)
        if not data:
            raise AssertionError(f"receiver exited with {process.poll()} and messages {result}")
        pending += data
        while b"\n" in pending:
            line, pending = pending.split(b"\n", 1)
            result.append(json.loads(line))
    if pending:
        raise AssertionError("receiver produced a partial message")
    return result


def expect_rejection(action, text):
    try:
        action()
    except ValueError as error:
        if text not in str(error):
            raise
        return str(error)
    raise AssertionError("unsafe operation was accepted")


def spawn(pad, env=None):
    return subprocess.Popen([str(pad.binaries / "receiver"), "receiver", str(pad.node), str(pad.rdev)],
                            env=dict(os.environ, **(env or pad.environment())),
                            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def finish(process):
    if process.poll() is None:
        process.terminate()
    process.wait(timeout=5)
    for stream in (process.stdin, process.stdout, process.stderr):
        stream.close()


def owner_worker(state, binaries):
    pad = controller.Pad(state, binaries)
    receiver = spawn(pad)
    try:
        pad.expected = controller.process_identity(receiver.pid)
        pad.handle_one()
        assert lines(receiver, 1) == [{"ready": True}]
        receiver.stdin.write(b"close\n")
        receiver.stdin.flush()
        assert lines(receiver, 1) == [{"closed": True}]
        def stop(*_):
            raise SystemExit(0)
        signal.signal(signal.SIGTERM, stop)
        print(json.dumps({"node": str(pad.node), "rdev": pad.rdev, "sysname": pad.sysname,
                          "children": [controller.process_identity(receiver.pid),
                                       controller.process_identity(pad.monitor.pid),
                                       controller.process_identity(pad.receiver.guardian.pid)]}), flush=True)
        assert sys.stdin.readline().strip() == "hold"
        pad.emit(1, controller.BUTTONS["a"], 1)
        print(json.dumps({"held": True}), flush=True)
        sys.stdin.readline()
    finally:
        pad.close()
        finish(receiver)


def owner_signal_case(state, binaries, signum):
    worker = subprocess.Popen([sys.executable, str(Path(__file__).resolve()), "--worker", "--state", str(state),
                               "--binaries", str(binaries)], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE)
    outside = None
    record = None
    try:
        record = lines(worker, 1)[0]
        outside = subprocess.Popen([str(binaries / "receiver"), "monitor", record["node"], str(record["rdev"])],
                                   stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        assert lines(outside, 1) == [{"ready": True}]
        worker.stdin.write(b"hold\n")
        worker.stdin.flush()
        assert lines(worker, 1) == [{"held": True}]
        worker.send_signal(signum)
        worker.wait(timeout=10)
        assert lines(outside, 1) == [{"removed": True}]
        assert outside.wait(timeout=5) == 0
        assert outside.stdout.read() == b""
        assert not Path(record["node"]).exists()
        assert not (state / "input.sock").exists() if signum == signal.SIGTERM else True
        if signum == signal.SIGKILL:
            for child in record["children"]:
                deadline = time.monotonic() + 5
                while True:
                    pid, _ = os.waitpid(child["pid"], os.WNOHANG)
                    if pid == child["pid"]:
                        break
                    if time.monotonic() > deadline:
                        raise AssertionError("owned orphan did not exit after owner loss")
                    time.sleep(0.02)
            (state / "input.sock").unlink(missing_ok=True)
        return {"owner_signal": signal.Signals(signum).name, "outside_events": 0,
                "held_button_during_owner_loss": True, "device_removed": True}
    finally:
        finish(worker)
        if outside is not None:
            finish(outside)


def neutral_reply_case(state, binaries, old_controller):
    pad = controller.Pad(state, binaries)
    receiver = spawn(pad)
    try:
        pad.expected = controller.process_identity(receiver.pid)
        pad.handle_one()
        assert lines(receiver, 1) == [{"ready": True}]
        original_check = pad.check

        def slow_check():
            time.sleep(1.5)
            original_check()

        def exercise(client, expect_timeout):
            for code in controller.BUTTONS.values():
                pad.emit(1, code, 1)
            for code, _, _ in controller.AXES.values():
                pad.emit(3, code, 1)
            lines(receiver, 36)
            pad.check = slow_check
            try:
                with concurrent.futures.ThreadPoolExecutor(max_workers=1) as pool:
                    serving = pool.submit(pad.handle_one)
                    try:
                        reply = client(pad.state, {"op": "neutral"})
                    except socket.timeout:
                        if not expect_timeout:
                            raise
                        reply = None
                    else:
                        assert not expect_timeout and reply["completed"] == "neutral"
                    serving.result(timeout=60)
            finally:
                pad.check = original_check
            events = lines(receiver, 36)
            expected = ([(1, code, 0) for code in (304, 305, 307, 308, 310, 311, 314, 315, 317, 318)] +
                        [(3, code, 0) for code in (0, 1, 2, 3, 4, 5, 16, 17)])
            assert all(event == {"type": 0, "code": 0, "value": 0} for event in events[1::2])
            assert sorted((event["type"], event["code"], event["value"]) for event in events[::2]) == sorted(expected)
            assert '"type"' not in (pad.state / "monitor.jsonl").read_text()
            return {"reply": reply, "reset_events": 18, "outside_events": 0}

        result = {}
        if old_controller:
            spec = importlib.util.spec_from_file_location("old_controller", old_controller)
            old = importlib.util.module_from_spec(spec)
            sys.modules[spec.name] = old
            spec.loader.exec_module(old)
            result["old"] = exercise(old.request, True)
        result["current"] = exercise(controller.request, False)
        return result
    finally:
        pad.close()
        finish(receiver)


def run(args):
    state = args.state.resolve()
    state.mkdir(parents=True, exist_ok=True, mode=0o700)
    binaries = state / "bin"
    hashes = controller.build(binaries)
    report = {"build": hashes, "emitted_only_to_owned_dummy": True, "cases": []}
    contract = subprocess.run([str(binaries / "receiver"), "contract", str(state / "ordinary-file")],
                              env=dict(os.environ, LD_PRELOAD=str(binaries / "capture.so"), ATLAS_PAD_RDEV="0"),
                              check=True, capture_output=True, text=True)
    report["cases"].append(json.loads(contract.stdout))
    pad = controller.Pad(state / "session", binaries)
    receiver = None
    try:
        report["device"] = pad.description()
        report["cases"].append({"before_capture": expect_rejection(
            lambda: pad.command({"op": "tap", "name": "a"}), "before a verified")})
        assert not (pad.state / "actions.jsonl").exists()

        impostor = spawn(pad)
        try:
            pad.expected = {"pid": -1}
            pad.handle_one()
            assert impostor.wait(timeout=5) == 3
            assert pad.receiver is None
            assert not (pad.state / "actions.jsonl").exists()
            report["cases"].append({"wrong_receiver_identity_rejected": True})
        finally:
            finish(impostor)

        receiver = spawn(pad)
        pad.expected = controller.process_identity(receiver.pid)
        pad.handle_one()
        assert lines(receiver, 1) == [{"ready": True}]
        assert pad.receiver.identity == pad.expected
        report["cases"].append({"captured": pad.receiver.identity, "duplicate_fd": pad.receiver.duplicate})

        for command in ("ungrab", "revoke"):
            receiver.stdin.write((command + "\n").encode())
            receiver.stdin.flush()
            assert lines(receiver, 1) == [{command: -1, "errno": 1}]
        report["cases"].append({"explicit_ungrab_and_revoke": "both denied with EPERM"})

        pad.command({"op": "tap", "name": "a", "hold_ms": 20})
        expected = [{"type": kind, "code": code, "value": value} for kind, code, value in
                    [(1, 304, 1), (0, 0, 0), (1, 304, 0), (0, 0, 0)]]
        assert lines(receiver, 4) == expected
        for name, value in (("lx", 16000), ("lx", 0), ("dy", -1), ("dy", 0)):
            pad.command({"op": "axis", "name": name, "value": value})
            assert lines(receiver, 2) == [{"type": 3, "code": controller.AXES[name][0], "value": value},
                                         {"type": 0, "code": 0, "value": 0}]
        report["cases"].append({"native_button_axis_and_hat_packets": "exact kernel events observed"})
        report["cases"].append({"keyboard_event_rejected": expect_rejection(
            lambda: pad.emit(1, 30, 1), "outside declared")})
        report["cases"].append({"axis_bounds_rejected": expect_rejection(
            lambda: pad.emit(3, 0, 100000), "outside declared")})

        receiver.stdin.write(b"close\n")
        receiver.stdin.flush()
        assert lines(receiver, 1) == [{"closed": True}]
        pad.command({"op": "tap", "name": "b", "hold_ms": 20})
        pad.check()
        report["cases"].append({"native_receiver_close_retains_exclusive_duplicate": True})
        pad.emit(1, controller.BUTTONS["a"], 1)
        receiver.kill()
        receiver.wait(timeout=5)
        report["cases"].append({"receiver_sigkill": expect_rejection(pad.check, "receiver exited")})
        assert pad.closed
        assert not pad.node.exists()
        assert not pad.endpoint.exists()
        monitor = (pad.state / "monitor.jsonl").read_text()
        assert '"type"' not in monitor
        assert '"removed":true' in monitor
        report["cases"].append({"independent_monitor": monitor.splitlines(),
                                 "events_outside_receiver": 0, "device_removed_before_duplicate_close": True})
    finally:
        pad.close()
        if receiver is not None:
            finish(receiver)
    guardian_case = controller.Pad(state / "guardian-loss", binaries)
    receiver = spawn(guardian_case)
    try:
        guardian_case.expected = controller.process_identity(receiver.pid)
        guardian_case.handle_one()
        assert lines(receiver, 1) == [{"ready": True}]
        receiver.stdin.write(b"close\n")
        receiver.stdin.flush()
        assert lines(receiver, 1) == [{"closed": True}]
        guardian_case.emit(1, controller.BUTTONS["a"], 1)
        guardian_case.receiver.guardian.kill()
        guardian_case.receiver.guardian.wait(timeout=5)
        expect_rejection(guardian_case.check, "guardian exited")
        assert guardian_case.closed and not guardian_case.node.exists()
        assert '"type"' not in (guardian_case.state / "monitor.jsonl").read_text()
        report["cases"].append({"guardian_sigkill": "owner retained capture until device destruction", "outside_events": 0})
    finally:
        guardian_case.close()
        finish(receiver)
    controller.write_json(state / "result.json", report)
    if ctypes.CDLL(None, use_errno=True).prctl(36, 1, 0, 0, 0) != 0:
        raise OSError(ctypes.get_errno(), "could not own orphan cleanup for SIGKILL check")
    try:
        for signum in (signal.SIGTERM, signal.SIGKILL):
            report["cases"].append(owner_signal_case(state / signal.Signals(signum).name.lower(), binaries, signum))
    finally:
        ctypes.CDLL(None).prctl(36, 0, 0, 0, 0)
    report["cases"].append({"slow_neutral_reply": neutral_reply_case(state / "slow-neutral", binaries, args.old_controller)})
    controller.write_json(state / "result.json", report)
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--state", type=Path, required=True)
    parser.add_argument("--binaries", type=Path)
    parser.add_argument("--worker", action="store_true")
    parser.add_argument("--old-controller", type=Path)
    arguments = parser.parse_args()
    try:
        controller.private_guest()
        if arguments.worker:
            owner_worker(arguments.state, arguments.binaries)
        else:
            run(arguments)
    except (OSError, ValueError, AssertionError, subprocess.SubprocessError) as error:
        print(str(error), file=sys.stderr)
        raise SystemExit(1)
