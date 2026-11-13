#!/usr/bin/env python3
"""Check finite scenario refusals and ownership with neutral Python-only controls."""

import ast
import ctypes
from contextlib import redirect_stderr, redirect_stdout
import io
import json
import os
from pathlib import Path
import resource
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from unittest import mock
from types import SimpleNamespace
import zlib

import scenarios


def require(value, message):
    if not value:
        raise AssertionError(message)


def refuses(operation, message):
    try:
        operation()
    except ValueError:
        return
    raise AssertionError(message)


def until(predicate, seconds=3):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if predicate():
            return
        time.sleep(0.01)
    raise AssertionError("bounded control handshake did not arrive")


def owned_state(path):
    path.mkdir(parents=True, exist_ok=True)
    manifest = {"schema_version": 1, "state": str(path), "processes": {}}
    binding = scenarios.PROBE.verification_root(path)
    if binding is not None:
        manifest["verification_root"] = binding
    scenarios.PROBE.write_json(path / "probe.json", manifest)
    return path


def check_cli(work):
    state = owned_state(work / "cli-state")
    original = (state / "probe.json").read_bytes()
    for scenario in ("T01", "T14", "T18"):
        evidence = work / scenario
        command = [sys.executable, "-B", str(Path(scenarios.__file__)), "--scenario", scenario, "--context", "mp",
                   "--subject-state", str(state), "--inputs", str(work / "absent-inputs"),
                   "--expected", str(work / "absent-expected"), "--evidence", str(evidence), "--seconds", "1", "--cleanup-seconds", "1"]
        result = subprocess.run(command, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=10)
        require(result.returncode == 2, "unsupported MP must exit blocked after root admission and before any launch")
        receipt = json.loads((evidence / "receipt.json").read_text())
        require(receipt["schema"] == 1 and receipt["status"] == "blocked" and receipt["qualification"]["complete"] is False,
                "blocked CLI must use the existing incomplete receipt shape")
        require(receipt["requirements"] == {} and receipt["settings"] == {} and receipt["environment"]["tags"] == [],
                "a control run cannot emit licensed-client identity or satisfy a requirement")
        require(receipt["menuReadiness"]["requested"] is False and receipt["menuReadiness"]["status"] == "not_requested",
                "an absent menu plan must explicitly retain geometry-only admission")
        proof = {"path": scenario + "/receipt.json", "sha256": scenarios.PROBE.digest(evidence / "receipt.json")}
        checked, missing = scenarios.COMPLETION.read_receipt(proof, work, receipt["runtimeFingerprint"], None,
            {"sources": {}, "evidencePolicy": {"requiredEnvironmentFields": ["build", "platform", "modFingerprint"]}})
        require(checked["status"] == "blocked" and "Receipt explicitly declares incomplete qualification" in missing,
                "the existing strict receipt reader must retain blocked observations as incomplete")
        require((state / "probe.json").read_bytes() == original and list(state.iterdir()) == [state / "probe.json"],
                "blocked MP must preserve admitted state without creating a native cache")
        repeat = subprocess.run(command, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=10)
        require(repeat.returncode == 1, "an existing immutable receipt directory must not be overwritten")
    result = subprocess.run([sys.executable, "-B", str(Path(scenarios.__file__)), "--help"], stdin=subprocess.DEVNULL,
                            capture_output=True, text=True, timeout=10)
    require(result.returncode == 0 and "--subject-state" in result.stdout and "--menu-readiness" in result.stdout,
            "the scenario command must expose its actual inputs and explicit menu plan")


def store(cache, count):
    scope = '{"id":"independent-scene","world":"disposable"}'
    data = json.dumps({"state": {"containers": {"crate": {"baseline": {"count": count}}}}}, separators=(",", ":")).encode()
    directory = cache / "Lua/KnoxAtlas/private" / f"{zlib.adler32(scope.encode()):08x}-{len(scope)}"
    directory.mkdir(parents=True)
    segment = directory / "memory.a.001.part.txt"
    segment.write_bytes(data)
    envelope = {"format": "knoxatlas-store", "formatVersion": 1, "scope": scope, "kind": "memory", "generation": 1,
                "bytes": len(data), "checksum": f"{zlib.adler32(data):08x}", "segments": [
                    {"path": str(segment.relative_to(cache / "Lua")), "bytes": len(data), "checksum": f"{zlib.adler32(data):08x}"}]}
    (directory / "memory.a.json").write_text(json.dumps(envelope))
    return segment


def check_readback(work):
    before, after = work / "before", work / "after"
    store(before, 3)
    segment = store(after, 5)
    baseline = {"phase": "before_launch", "privateStore": scenarios.readback.read_store(before, strict=True)}
    observed = {"phase": "closed_offline", "privateStore": scenarios.readback.read_store(after, strict=True)}
    key = next(iter(baseline["privateStore"]["latest"]))
    path = ["state", "containers", "crate", "baseline", "count"]
    rules = [{"key": key, "path": path, "source": "independent control scene with five direct items", "value": 5}]
    findings = scenarios.readback.compare_state(baseline, observed, rules)
    require(findings[0]["observed"] == 5 and findings[0]["result"] == "equal", "independent native-format readback must observe five authored items")
    rules[0].pop("value")
    rules[0]["retain"] = True
    findings = scenarios.readback.compare_state(baseline, observed, rules)
    require(findings[0]["expected"] == 3 and findings[0]["observed"] == 5 and findings[0]["result"] == "different",
            "retention must compare the original independent baseline rather than adopt the current value")
    segment.write_bytes(segment.read_bytes()[:-1])
    corrupt = {"phase": "closed_offline", "privateStore": scenarios.readback.read_store(after)}
    refuses(lambda: scenarios.readback.compare_state(baseline, corrupt, rules), "corruption cannot support a semantic assertion")


def check_journals(work):
    path = work / "actions.jsonl"
    rows = [{"at": 10, "command": "click", "xy": [20, 30], "value": None},
            {"at": 11.5, "command": "key", "xy": None, "value": "ctrl+F7"}]
    path.write_text("\n".join(json.dumps(row) for row in rows))
    require(scenarios.journal(path).actions == [(["click", "--xy", "20", "30"], 0), (["key", "--value", "ctrl+F7"], 1.5)],
            "existing driver records must replay normal actions and observed gaps")
    for change in ({"command": "quitkey"}, {"command": "scroll", "value": "1"}, {"at": True}, {"at": -1}, {"xy": [True, 2]}):
        invalid = [{**rows[0], **change}, rows[1]]
        path.write_text("\n".join(json.dumps(row) for row in invalid))
        refuses(lambda: scenarios.journal(path), "unsupported or ambiguous historical actions must fail before input")
    path.write_text(json.dumps({"at": 1, "command": "quitclick", "xy": [10, 10]}))
    require(scenarios.journal(path, quit_only=True).actions == [(["quitclick", "--xy", "10", "10"], 0)], "normal Quit must retain the existing final input operation")
    geometry = {"X": 8, "Y": 12, "WIDTH": 1024, "HEIGHT": 600}
    row = {"at": 10, "command": "move", "xy": [20, 30], "geometry": geometry}
    path.write_text(json.dumps(row))
    consumed = {}
    admitted = scenarios.journal(path, initial_layout=True, consumed=consumed)
    require(admitted.initial_geometry == geometry and consumed[path.name] == path.read_bytes()
            and admitted.actions == [(["move", "--xy", "20", "30"], 0)],
            "initial layout must come from the consumed journal without changing its bytes or action")
    for invalid in (None, {**geometry, "extra": 1}, {**geometry, "X": True}, {**geometry, "X": -1},
                    {**geometry, "WIDTH": 639}, {**geometry, "HEIGHT": 479}, {**geometry, "WIDTH": 3840},
                    {**geometry, "HEIGHT": 2160}):
        path.write_text(json.dumps({**row, "geometry": invalid}))
        refuses(lambda: scenarios.journal(path, initial_layout=True), "missing or invalid recorded geometry must refuse before launch")


def check_menu_readiness(work):
    menu, driver = scenarios.menu_readiness, scenarios.driver
    directory = work / "menu-controls"
    directory.mkdir()
    geometry = {"X": 0, "Y": 0, "WIDTH": 640, "HEIGHT": 480}
    rectangles = {"load": [20, 20, 40, 20], "saved-game": [100, 10, 60, 20], "play": [580, 440, 40, 20]}

    def png(names, brightness=255):
        pixels = bytearray(640 * 480)
        for name in names:
            x, y, width, height = rectangles[name]
            for row in range(4, height - 4):
                for column in range(4, width - 4):
                    if (row // 3 + column // 3) % 2:
                        pixels[(y + row) * 640 + x + column] = brightness
        def chunk(kind, data):
            return len(data).to_bytes(4, "big") + kind + data + zlib.crc32(kind + data).to_bytes(4, "big")
        header = (640).to_bytes(4, "big") + (480).to_bytes(4, "big") + b"\x08\x00\x00\x00\x00"
        rows = b"".join(b"\x00" + pixels[row * 640:(row + 1) * 640] for row in range(480))
        return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")

    images = {"black": png([]), "load": png(["load"]), "saved": png(["saved-game", "play"]),
              "header": png(["saved-game"]), "play": png(["play"]), "dim": png(["load"], 170)}
    paths = {}
    for name, data in images.items():
        paths[name] = directory / (name + ".png")
        paths[name].write_bytes(data)
    rows = [{"at": 10, "command": "click", "value": None, "xy": [25, 25], "geometry": geometry,
             "preframe": str(paths["load"]), "preframe_sha256": driver.digest(paths["load"])},
            {"at": 12, "command": "click", "value": None, "xy": [590, 450], "geometry": geometry,
             "preframe": str(paths["saved"]), "preframe_sha256": driver.digest(paths["saved"])}]
    journal = directory / "enter.jsonl"
    journal.write_text("\n".join(json.dumps(row) for row in rows) + "\n")
    data = journal.read_bytes()
    entries = [{"journal": "enter", "journal_sha256": menu.sha(data), "action": index,
                "preframe_sha256": row["preframe_sha256"],
                "regions": {name: rectangles[name] for name in (["load"] if index == 0 else ["saved-game", "play"])}}
               for index, row in enumerate(rows)]
    plan = directory / "plan.json"
    plan.write_text(json.dumps({"schema": 1, "entries": entries}))
    original_plan = plan.read_bytes()
    _, gates = menu.plan(plan, {"enter": data})
    require(set(gates) == {("enter", 0), ("enter", 1)}, "the declared initial journal must map to both existing clicks")
    for action, frame, expected in ((0, "load", 0), (0, "black", 2), (0, "dim", 2),
                                    (1, "saved", 0), (1, "load", 2), (1, "header", 2), (1, "play", 2)):
        result = subprocess.run([sys.executable, "-B", str(Path(menu.__file__)), "--plan", str(plan), "--journal", str(journal),
                                 "--action", str(action), "--frame", str(paths[frame])],
                                stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=15)
        require(result.returncode == expected,
                "the actual matcher CLI must distinguish the authored full-brightness shapes and absent or dim regions. "
                + json.dumps({"action": action, "frame": frame, "expectedReturncode": expected,
                              "returncode": result.returncode, "stdout": result.stdout, "stderr": result.stderr}, sort_keys=True))
        value = json.loads(result.stdout)
        require(value["matched"] == (expected == 0) and value["policy"] == {"glyph_iou": 0.85, "core_luminance": 0.80, "local_contrast": 0.50},
                "CLI evidence must retain the declared absolute thresholds")
    mutations = [entries[:1], entries + [entries[0]], [{**entries[0], "action": 5}, entries[1]],
                 [{**entries[0], "preframe_sha256": "0" * 64}, entries[1]],
                 [{**entries[0], "journal_sha256": "0" * 64}, entries[1]],
                 [entries[0], {**entries[1], "regions": {"play": rectangles["play"]}}],
                 [{**entries[0], "regions": {"load": [0, 0, 10, 10]}}, entries[1]],
                 [{**entries[0], "regions": {"load": [630, 470, 40, 20]}}, entries[1]]]
    for invalid in mutations:
        plan.write_text(json.dumps({"schema": 1, "entries": invalid}))
        refuses(lambda: menu.plan(plan, {"enter": data}), "missing, duplicate, unbound, misplaced, or out-of-range requirements must fail before input")
    plan.write_bytes(original_plan)
    refuses(lambda: menu.plan(plan, {"enter": data, "reopen-enter": data}), "every executed initial journal needs its own declared gates")
    try:
        menu.plan(directory / "absent.json", {"enter": data})
    except FileNotFoundError:
        pass
    else:
        raise AssertionError("a requested missing plan cannot silently disable the gate")

    def exercise(name, select, *, action=0, span=3, work_span=None, geometry_change=None, change_after=None):
        state = directory / name
        state.mkdir()
        frames = state / "frames"
        frames.mkdir()
        clock = [1000.0]
        launch = {"started_epoch": 1000, "started_monotonic": 1000, "width": 1024, "height": 768}
        for phase, seconds in (("optional", span), ("quit", span + 5), ("cleanup", span + 6)):
            launch.update({phase + "_seconds": seconds, phase + "_epoch": 1000 + seconds, phase + "_monotonic": 1000 + seconds})
        (state / "launch.json").write_text(json.dumps(launch))
        record = {"pid": 12345, "start_ticks": "neutral", "launch_sha256": driver.digest(state / "launch.json")}
        manifest = {"schema_version": 1, "state": str(state), "processes": {}, "evidence": str(frames)}
        manifest["verification_root"] = scenarios.PROBE.verification_root(state)
        (state / "probe.json").write_text(json.dumps(manifest))
        inputs, captures, input_calls = [], [], []
        current_geometry = [geometry]
        original_admit = menu.admit
        def admission(*args, **kwargs):
            result = original_admit(*args, **kwargs)
            if change_after == "admission":
                current_geometry[0] = geometry_change
            return result
        def locked():
            with (state / "input.lock").open("a") as lease:
                try:
                    driver.fcntl.flock(lease, driver.fcntl.LOCK_EX | driver.fcntl.LOCK_NB)
                except BlockingIOError:
                    return
            raise AssertionError("capture and original input must share the driver's actual input lock")
        def owned(*args, **kwargs):
            locked()
            remaining = driver.check_deadlines(launch, quit_action=kwargs.get("quit_action", False))
            end = min(1000 + span, kwargs.get("startup_deadline") or 1000 + span)
            return manifest, record, {"__ATLAS_DEADLINE_EPOCH": str(end), "__ATLAS_DEADLINE_MONOTONIC": str(end)}, "77"
        def native(argv, env, **kwargs):
            locked()
            if argv[0] == "import":
                final = Path(argv[-1]).name.startswith("pre-")
                image = select(final, len(captures))
                Path(argv[-1]).write_bytes(images[image])
                captures.append((final, image, clock[0]))
                require(float(env["__ATLAS_DEADLINE_MONOTONIC"]) <= 1000 + min(span, work_span if work_span is not None else span),
                        "every menu capture must retain the earlier existing work deadline")
                output = ""
            elif argv[0] == "identify":
                output = "640 480"
            elif argv[:2] == ["xdotool", "getwindowfocus"]:
                output = "77"
            else:
                require(argv[0] == "xdotool", "the neutral driver may only deliver its original input")
                if argv[1] in {"mousemove", "mousedown", "mouseup"}:
                    inputs.append((argv[1], clock[0]))
                    input_calls.append(list(map(str, argv)))
                    if change_after == argv[1]:
                        current_geometry[0] = geometry_change
                        if argv[1] == "mousedown":
                            raise ValueError("neutral input failure after the owned press")
                output = ""
            return SimpleNamespace(stdout=output)
        arguments = ["driver", "click", "--state", str(state), "--xy", *map(str, rows[action]["xy"]),
                     "--menu-readiness", str(plan), "--menu-journal", str(journal), "--menu-action", str(action)]
        if work_span is not None:
            arguments += ["--work-deadline-epoch", str(1000 + work_span), "--work-deadline-monotonic", str(1000 + work_span)]
        clock_api = SimpleNamespace(time=lambda: clock[0], monotonic=lambda: clock[0], time_ns=time.time_ns,
                                    sleep=lambda seconds: clock.__setitem__(0, clock[0] + seconds))
        with mock.patch.object(sys, "argv", arguments), redirect_stdout(io.StringIO()), redirect_stderr(io.StringIO()), \
                mock.patch.object(driver.PROBE, "private_path", return_value=state), mock.patch.object(driver, "owned", side_effect=owned), \
                mock.patch.object(driver, "geometry", side_effect=lambda *args: current_geometry[0]), mock.patch.object(driver, "native", side_effect=native), \
                mock.patch.object(menu, "admit", side_effect=admission), \
                mock.patch.object(driver, "time", clock_api), mock.patch.object(menu, "time", clock_api):
            try:
                driver.main()
                status = 0
            except SystemExit as failure:
                status = failure.code
        reports = [json.loads(path.read_text()) for path in frames.glob("menu-readiness-*.json")]
        require(len(reports) == 1 and not (state / "held-input.json").exists(), "each admitted or timed-out gate must retain its report and leave no held input")
        with (state / "input.lock").open("a") as lease:
            driver.fcntl.flock(lease, driver.fcntl.LOCK_EX | driver.fcntl.LOCK_NB)
        return SimpleNamespace(status=status, inputs=inputs, input_calls=input_calls, captures=captures,
                               report=reports[0], elapsed=clock[0] - 1000, state=state)

    success = exercise("black-then-load", lambda final, index: "black" if index == 0 else "load")
    require(success.status == 0 and [name for name, _ in success.inputs] == ["mousemove", "mousedown", "mouseup"],
            "black startup must wait and then send exactly the original click " + repr((success.status, success.inputs, success.report.get("error"))))
    observed = success.report["observations"]
    require(observed[-1]["final"] and observed[-2]["stable_seconds"] >= 0.5
            and observed[-1]["frame"] != observed[-2]["frame"] and observed[-1]["matched"]
            and success.report["admitted_frame"] == observed[-1]["frame"],
            "500 milliseconds of consecutive matches must precede a distinct fresh matching original preframe")
    reset = exercise("mismatch-reset", lambda final, index: "black" if index == 2 else "load")
    require(reset.status == 0 and reset.inputs[0][1] >= 1000.8, "a mismatch must restart the full interval rather than accumulate positive durations")
    final_misses = []
    def fresh(final, index):
        if final and not final_misses:
            final_misses.append(index)
            return "black"
        return "load"
    final_reset = exercise("fresh-final-reset", fresh)
    require(final_reset.status == 0 and len([item for item in final_reset.captures if item[0]]) == 2
            and final_reset.inputs[0][1] >= 1001.0,
            "a mismatching fresh final preframe must withhold input and restart all stability observations")
    for key in ("X", "Y", "WIDTH", "HEIGHT"):
        changed = {**geometry, key: geometry[key] + 100}
        result = exercise("post-admission-" + key, lambda final, index: "load",
                          geometry_change=changed, change_after="admission")
        require(result.status == 1 and not result.inputs,
                "a changed admitted " + key + " must refuse before pointer delivery without adapting the original coordinates")
    changed = {**geometry, "X": 100}
    before_press = exercise("post-move-geometry", lambda final, index: "load",
                            geometry_change=changed, change_after="mousemove")
    require(before_press.status == 1 and before_press.input_calls == [["xdotool", "mousemove", "25", "25"], ["xdotool", "mouseup", "1"]],
            "geometry changed after the original move must refuse the press and preserve held-input cleanup")
    after_press = exercise("post-press-failure", lambda final, index: "load",
                           geometry_change=changed, change_after="mousedown")
    require(after_press.status == 1 and [name for name, _ in after_press.inputs] == ["mousemove", "mousedown", "mouseup"],
            "a press delivered before a geometry change must still release on failure")
    for name, image, action, work_span in (("never-black", "black", 0, None), ("wrong-state", "load", 1, None),
                                           ("header-only", "header", 1, None), ("work-cutoff", "black", 0, 0.35)):
        result = exercise(name, lambda final, index: image, action=action, span=0.35 if work_span is None else 3, work_span=work_span)
        require(result.status == 1 and not result.inputs and 0.35 <= result.elapsed < 0.351
                and result.report["status"] == "blocked", "black or wrong-state observations must stop at the existing deadline without holding input")
    replay = scenarios.Run(directory, directory, scenarios.Deadline(20, 1))
    clock, starts = [1000.0], []
    def command(*args):
        starts.append(clock[0])
        clock[0] += 0.7
    clock_api = SimpleNamespace(time=lambda: clock[0], monotonic=lambda: clock[0], sleep=lambda seconds: clock.__setitem__(0, clock[0] + seconds))
    with mock.patch.object(scenarios, "time", clock_api), \
            mock.patch.object(replay.deadline, "check"), mock.patch.object(replay, "command", side_effect=command):
        replay.replay(scenarios.journal(journal))
    require(abs(starts[1] - starts[0] - 2.7) < 0.00001 and journal.read_bytes() == data,
            "waiting inside an admitted command must preserve the full later recorded gap and original journal bytes")
    copied = directory / "collected"
    copied.mkdir()
    collector = scenarios.Run(success.state, copied, scenarios.Deadline(20, 1))
    collector.menu_plan, collector.menu_gates = plan, {("enter", 0): gates[("enter", 0)]}
    stale = {**success.report, "identity": {**success.report["identity"], "launch_sha256": "stale-launch"}}
    (success.state / "frames/menu-readiness-stale.json").write_text(json.dumps(stale))
    with mock.patch.object(driver, "load", return_value={"evidence": str(success.state / "frames")}):
        collector.collect_menu_reports()
        collector.collect_menu_reports()
        require(len(collector.menu_reports) == 1 and json.loads((copied / collector.menu_reports[0]).read_text()) == success.report
                and driver.digest(copied / Path(success.report["admitted_frame"]).name) == success.report["admitted_frame_sha256"],
                "receipts must copy the actual admitted report and frame once while refusing stale-launch contamination")
        with mock.patch.object(collector, "command"):
            refuses(lambda: collector.replay(scenarios.Journal([scenarios.journal(journal).actions[0]]), menu_journal="enter"),
                    "a successful command without its newly admitted report cannot count as an executed gate")
        require(not collector.menu_executed, "an unproven gate must remain unexecuted")
        altered = Path(success.report["admitted_frame"])
        original_frame = altered.read_bytes()
        altered.write_bytes(images["black"])
        rejected = directory / "changed-frame"
        rejected.mkdir()
        broken = scenarios.Run(success.state, rejected, scenarios.Deadline(20, 1))
        broken.menu_plan = plan
        refuses(broken.collect_menu_reports, "a frame changed after admission cannot support copied receipt evidence")
        altered.write_bytes(original_frame)
    manifest = {"archive": "unused-control.zip"}
    actions = {"enter": scenarios.journal(journal)}
    consumed = {"enter.jsonl": data}
    with mock.patch.object(scenarios, "preflight", return_value=(manifest, actions, [], [], consumed)):
        receipt = scenarios.run_scenario("T14", "sp", owned_state(directory / "unused-state"), expected=directory / "unused-expected",
            inputs=directory, evidence=directory / "missing-plan-receipt", menu_plan=directory / "absent-plan.json", seconds=5, cleanup_seconds=1)
    require(receipt["status"] == "blocked" and receipt["menuReadiness"]["requested"] is True
            and receipt["menuReadiness"]["status"] == "incomplete" and receipt["requirements"] == {},
            "a requested unavailable plan must remain explicit and blocked in the persisted scenario receipt")


def check_commands(work):
    control = work / "scenario-control-child.py"
    control.write_text("import os,pathlib,signal,subprocess,sys\n"
                       "mode,ready=sys.argv[1:]\n"
                       "def publish(pid):\n"
                       " temporary=pathlib.Path(ready+'.tmp')\n"
                       " temporary.write_text(str(pid))\n"
                       " temporary.replace(ready)\n"
                       "if mode=='orphan':\n"
                       " child=subprocess.Popen([sys.executable,'-B','-c','import signal; signal.pause()'])\n"
                       " publish(child.pid)\n"
                       " os._exit(0)\n"
                       "if mode=='stubborn': signal.signal(signal.SIGTERM,signal.SIG_IGN)\n"
                       "publish(os.getpid())\n"
                       "signal.pause()\n")
    child_pids = []
    for mode in ("cancel", "timeout", "stubborn", "orphan"):
        marker = work / (mode + ".ready")
        deadline = scenarios.Deadline(0.05 if mode == "timeout" else 3, 3)
        command = scenarios.Command([sys.executable, "-B", control, mode, marker], work / (mode + ".log"), deadline)
        child_pids.append(command.process.pid)
        try:
            until(marker.exists)
            child_pids.append(int(marker.read_text()))
            if mode == "cancel":
                deadline.cancelled = signal.SIGTERM
                refuses(command.wait, "cancellation must fail and settle its admitted child")
            elif mode in {"timeout", "orphan"}:
                refuses(lambda: command.wait(seconds=0.05), "timeout or an orphan cannot pass command completion")
            else:
                command.stop(grace=0.05)
            require(command.process.poll() is not None and not scenarios.group_members(command.process.pid),
                    "every controlled command group must be reaped before its outcome is accepted")
        finally:
            command.stop(grace=0.05)
    deadline = scenarios.Deadline(1, 1)
    deadline.cancelled = signal.SIGINT
    absent = work / "not-admitted.log"
    refuses(lambda: scenarios.Command([sys.executable, "-B", control, "cancel", absent], absent, deadline),
            "pre-admission cancellation must prevent spawn and log creation")
    require(not absent.exists(), "cancelled admission must have no command side effect")
    require(all(not Path(f"/proc/{pid}").exists() for pid in child_pids), "no exact controlled child may remain")


def forbidden(*args, **kwargs):
    raise AssertionError("native and process operations are forbidden in pure controls")


def closed(scope, value):
    key = scenarios.readback.digest(scope) + "/settings"
    return {"phase": "closed_offline", "privateStore": {"errors": [], "latest": {
        key: {"payload": {"values": {"chosen": value}}, "contentSha256": scenarios.readback.digest(value)}}}}


def observation(world="world-a", value=7):
    identity = {"id": world, "world": world, "generation": "native-save-identity", "character": "account"}
    text = json.dumps(identity, separators=(",", ":"), sort_keys=True)
    return {"initialized": True, "capturedAtMs": 201000, "scope": {"world": world, "storageIdentity": identity},
            "storageScope": text, "subject": {"readOnly": True, "mode": "sp", "playerPresent": True, "world": world},
            "privateState": {"settings": {"values": {"chosen": value}}}}


def check_scope():
    first = observation()
    scope = first["storageScope"]
    key = scenarios.readback.digest(scope) + "/settings"
    rule = [{"key": key, "path": ["values", "chosen"], "source": "independently chosen seven", "value": 7}]
    first_closed = closed(scope, 7)
    second = observation("world-b", 2)
    retained = closed(second["storageScope"], 2)
    retained["privateStore"]["latest"].update(first_closed["privateStore"]["latest"])
    require(scenarios.readback.compare_state(first_closed, retained, rule)[0]["result"] == "equal",
            "the rejected closed-file comparison accepts unchanged A beside world B")
    refuses(lambda: scenarios.bind_closed(retained, scenarios.observed_scope(second), rule),
            "unchanged A files cannot establish a B observation as reopening A")
    refuses(lambda: scenarios.live_findings(second, rule, first_closed), "live B values cannot restore an A partition")
    require(scenarios.live_findings(first, rule, first_closed)[0]["result"] == "equal", "same-scope live value seven must compare equal")
    scenarios.bind_closed(first_closed, scope, rule)
    require(scenarios.live_findings(observation(value=2), rule, first_closed)[0]["result"] == "different",
            "unchanged persisted seven cannot substitute for an actual live value two")
    wrong = observation()
    wrong["subject"]["world"] = "world-b"
    refuses(lambda: scenarios.observed_scope(wrong), "native B cannot bind application A")
    for mode, presence in (("unknown", True), ("mp", True), ("sp", False)):
        wrong = observation()
        wrong["subject"].update(mode=mode, playerPresent=presence)
        refuses(lambda: scenarios.observed_scope(wrong), "caller SP cannot supply a missing native SP player")


def check_wait(work):
    cache = work / "cache"
    path = cache / "Lua/AtlasVerify/report.json"
    path.parent.mkdir(parents=True)
    run = scenarios.Run(work / "state", work, scenarios.Deadline(10, 1))
    run.owner = SimpleNamespace(process=SimpleNamespace(poll=lambda: None))
    def wait(data, written, ticks):
        path.write_text(json.dumps(data))
        os.utime(path, (written, written))
        with mock.patch.object(scenarios.driver, "load", return_value={}), \
                mock.patch.object(scenarios.PROBE, "cache_path", return_value=cache), \
                mock.patch.object(scenarios.driver, "owned", return_value=({}, {})), \
                mock.patch.object(scenarios.time, "monotonic", side_effect=ticks), \
                mock.patch.object(scenarios.time, "sleep", return_value=None), \
                mock.patch.object(run.deadline, "remaining", return_value=10), \
                mock.patch.object(run.deadline, "check", return_value=None):
            return run.wait_observer("report.json", 200)
    value = observation()
    refuses(lambda: wait(value, 150, [0, 0, 0, 20]), "report before final action cutoff must be rejected")
    stale = {**value, "capturedAtMs": 150000}
    refuses(lambda: wait(stale, 201, [0, 0, 0, 20]), "fresh file timestamp cannot disguise an old captured state")
    uninitialized = {**value, "initialized": False}
    refuses(lambda: wait(uninitialized, 201, [0, 0, 0, 20]), "phase label cannot establish initialization")
    data, actual = wait(value, 201, [0, 0])
    require(actual["capturedAtMs"] == 201000, "capture later than final action is admitted")
    tree = ast.parse(Path(scenarios.__file__).read_text())
    leg = next(node for node in ast.walk(tree) if isinstance(node, ast.FunctionDef) and node.name == "leg")
    phase = next(node for node in ast.walk(leg) if isinstance(node, ast.For) and isinstance(node.target, ast.Name) and node.target.id == "phase")
    require(phase.body[0].value.func.attr == "replay" and phase.body[1].value.func.attr == "capture",
            "leg must take its replay-return cutoff before capture")
    require('"actions_only" if scenario == "T14"' in Path(scenarios.__file__).read_text(), "T14 cannot declare a behavioral phase result")


def check_window_readiness(work):
    driver = scenarios.driver
    expected = {"X": 0, "Y": 0, "WIDTH": 1280, "HEIGHT": 720}
    small = {"X": 0, "Y": 0, "WIDTH": 640, "HEIGHT": 480}
    alternate = {"X": 8, "Y": 12, "WIDTH": 1024, "HEIGHT": 600}
    ready = (0, "77\n", "")
    empty = (1, "", "")

    class InputObserved(Exception):
        pass

    def frame(before, png=None, after=None):
        return {"before": before, "png": png or (before["WIDTH"], before["HEIGHT"]), "after": after or before}

    def exercise(name, frames, *, outputs=(ready,), seconds=60, layout=expected, pid="12345", owned=True,
                 launch_sha=None, boundary_error=None, pending=False, direct=False, resize=False, lease_pending=False, tool_failure=None,
                 post_admission=None, visibility_outputs=None, tool_output=None, tool_failure_before=None, diagnostic_failure=False):
        state = work / ("frame-" + name)
        state.mkdir()
        cache, evidence = state / "cache", state / "frames"
        (cache / "mods/KnoxAtlas").mkdir(parents=True)
        evidence.mkdir()
        clock = [1000.0]
        launch = {"started_epoch": 1000.0, "started_monotonic": 1000.0, "width": 1280, "height": 720}
        for phase, span in (("optional", 100), ("quit", 110), ("cleanup", 120)):
            launch.update({phase + "_seconds": span, phase + "_epoch": 1000.0 + span, phase + "_monotonic": 1000.0 + span})
        (state / "launch.json").write_text('{"previous_launch":true}')
        record = {"pid": 12345, "start_ticks": "1", "role": "client"}
        manifest = {"schema_version": 1, "state": str(state), "processes": {"client": record}, "observer": False,
                    "archive_sha256": "neutral-package", "evidence": str(evidence)}
        manifest["verification_root"] = scenarios.PROBE.verification_root(state)
        authority, lock, socket = (state / item for item in ("authority", "lock", "socket"))
        authority.write_text("neutral authority")
        authority.chmod(0o600)
        lock.write_text("67890")
        socket.touch()
        display = {"DISPLAY": ":neutral", "XAUTHORITY": str(authority), "authority_identity": driver.file_identity(authority),
                   "authority_sha256": driver.digest(authority), "lock": str(lock), "lock_identity": driver.file_identity(lock),
                   "socket": str(socket), "socket_identity": driver.file_identity(socket), "xvfb": {"pid": 67890}}
        (state / "display.json").write_text(json.dumps(display))
        rows = [{"at": 10, "command": "resize" if resize else "move", "xy": [900, 600] if resize else [600, 360], "geometry": layout},
                {"at": 48.80714273452759, "command": "move", "xy": [600, 360], "geometry": layout}]
        journal = state / "input.jsonl"
        journal.write_text("\n".join(json.dumps(row) for row in rows))
        initial = scenarios.journal(journal, initial_layout=True) if hasattr(scenarios, "Journal") else scenarios.journal(journal)
        reads = Path.read_bytes
        calls, inputs, focuses, failures, searches, captures = [], [], [], [], [], []
        expectations = []
        current = [None]
        selected = [None]
        before_reads, visible_searches = [], []
        pngs = {}
        lease_calls = []
        flock = driver.fcntl.flock

        def lease(*args):
            lease_calls.append(clock[0])
            if lease_pending and len(lease_calls) == 1:
                raise BlockingIOError("neutral owner still holds its admission lease")
            if post_admission == "lease-contention" and captures:
                raise BlockingIOError("neutral lease contention after fresh launch admission")
            return flock(*args)

        def png(width, height):
            size = (width, height)
            if size not in pngs:
                def chunk(kind, data):
                    return len(data).to_bytes(4, "big") + kind + data + zlib.crc32(kind + data).to_bytes(4, "big")
                header = width.to_bytes(4, "big") + height.to_bytes(4, "big") + b"\x08\x02\x00\x00\x00"
                pixels = zlib.compress((b"\x00" + bytes(width * 3)) * height)
                pngs[size] = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", pixels) + chunk(b"IEND", b"")
            return pngs[size]

        def native(argv, **kwargs):
            require(kwargs["check"] is True and kwargs["stdin"] == subprocess.DEVNULL,
                    "the native boundary must retain checked status and closed stdin")
            if hasattr(driver, "startup_frame") and not direct and not expectations:
                require(float(kwargs["env"]["__ATLAS_DEADLINE_MONOTONIC"]) <= 1000 + min(30, seconds)
                        and float(kwargs["env"]["__ATLAS_DEADLINE_EPOCH"]) <= 1000 + min(30, seconds),
                        "every startup native call must use the original readiness and scenario deadlines")
            calls.append((argv, clock[0]))
            if (tool_failure and (argv[0] == tool_failure or argv[:2] == ["xdotool", tool_failure])
                    and (tool_failure_before is None or selected[0]["before"] == tool_failure_before)):
                status, out, err = tool_output or (1, "", "external boundary refusal")
                failure = subprocess.CalledProcessError(status, argv, output=out, stderr=err)
                failures.append(failure)
                raise failure
            if argv[:2] == ["xdotool", "search"]:
                visibility = ["--onlyvisible"] if not direct and not expectations else []
                require(argv == ["xdotool", "search", *visibility, "--all", "--pid", "12345", "--name", "^Project Zomboid$"],
                        "discovery must bind the exact process and title")
                if "--onlyvisible" in argv and visibility_outputs is not None:
                    status, out, err = visibility_outputs[min(len(visible_searches), len(visibility_outputs) - 1)]
                else:
                    status, out, err = outputs[min(len(searches), len(outputs) - 1)]
                if "--onlyvisible" in argv:
                    visible_searches.append(clock[0])
                searches.append(clock[0])
            elif argv[:2] == ["xdotool", "getwindowpid"]:
                value = pid[min(len(captures), len(pid) - 1)] if isinstance(pid, list) else pid
                status, out, err = value if isinstance(value, tuple) else (0, value + "\n", "")
            elif argv[:2] == ["xdotool", "getwindowgeometry"]:
                if current[0] is None:
                    selected[0] = frames[min(len(before_reads), len(frames) - 1)]
                    before_reads.append(clock[0])
                    value = selected[0]["before"]
                else:
                    value = current[0]["after"]
                    current[0] = None
                status, out, err = 0, "\n".join(key + "=" + str(value[key]) for key in value), ""
            elif argv[0] == "import":
                current[0] = selected[0]
                Path(argv[-1]).write_bytes(png(*current[0]["png"]))
                captures.append((str(argv[-1]), clock[0]))
                if len(captures) == 1 and post_admission == "delete-launch":
                    (state / "launch.json").unlink()
                elif len(captures) == 1 and post_admission == "revert-launch":
                    (state / "launch.json").write_text('{"previous_launch":true}')
                status, out, err = 0, "", ""
            elif argv[0] == "identify":
                data = reads(Path(argv[-1]))
                width, height = int.from_bytes(data[16:20], "big"), int.from_bytes(data[20:24], "big")
                status, out, err = 0, str(width) + " " + str(height), ""
            elif argv[:2] == ["xdotool", "windowfocus"]:
                focuses.append(clock[0])
                status, out, err = 0, "", ""
            elif argv == ["xdotool", "getwindowfocus"]:
                status, out, err = 0, "77\n", ""
            elif argv[:2] == ["xdotool", "windowsize"]:
                inputs.append(("resize", argv[-2:], clock[0]))
                status, out, err = 0, "", ""
            elif argv[:2] == ["xdotool", "mousemove"]:
                inputs.append(("move", argv[-2:], clock[0]))
                raise InputObserved()
            else:
                raise AssertionError("unexpected native operation " + repr(argv))
            if status:
                failure = subprocess.CalledProcessError(status, argv, output=out, stderr=err)
                failures.append(failure)
                raise failure
            return subprocess.CompletedProcess(argv, status, out, err)

        def command(args, *, owner=False):
            if owner:
                require(args[0] == "launch", "the owner command must remain launch")
                run.owner = SimpleNamespace(process=SimpleNamespace(poll=lambda: None), wait=forbidden)
                if pending == "missing":
                    (state / "launch.json").unlink()
                if not pending:
                    (state / "launch.json").write_text(json.dumps(launch))
                    record["launch_sha256"] = launch_sha or driver.digest(state / "launch.json")
                    (state / "probe.json").write_text(json.dumps(manifest))
                return
            require(args[0] in {"move", "resize"}, "readiness cannot inject a command or a wait")
            split = args.index("--expected-geometry") if "--expected-geometry" in args else len(args)
            values = list(map(int, args[args.index("--xy") + 1:split]))
            expectation = list(map(int, args[split + 1:])) if split < len(args) else None
            expectations.append(expectation)
            driver.drive(SimpleNamespace(command=args[0], xy=values, value=None, duration=0.18, down=False,
                                         expected_geometry=expectation), state)

        open_file = driver.os.open
        def diagnostic_open(path, flags, mode=0o777, *args, **kwargs):
            if diagnostic_failure and str(path).endswith(".failure.json"):
                raise OSError("neutral diagnostic write refused")
            return open_file(path, flags, mode, *args, **kwargs)

        with mock.patch.object(driver.os, "open", side_effect=diagnostic_open), \
                mock.patch.object(driver.PROBE, "owned_process", side_effect=lambda *args: owned), \
                mock.patch.object(driver.PROBE, "validate_artifacts", side_effect=boundary_error if name == "source" else None), \
                mock.patch.object(driver.PROBE, "cache_path", return_value=cache), \
                mock.patch.object(driver, "display_server", side_effect=boundary_error if name == "display-owner" else None), \
                mock.patch.object(driver.stat, "S_ISSOCK", return_value=True), \
                mock.patch.object(driver.fcntl, "flock", side_effect=lease), \
                mock.patch.object(Path, "read_bytes", lambda path: ("DISPLAY=:neutral\0XAUTHORITY=" + str(authority) + "\0").encode()
                                  if path == Path("/proc/12345/environ") else reads(path)), \
                mock.patch.object(subprocess, "run", side_effect=native), \
                mock.patch.object(scenarios.time, "time", side_effect=lambda: clock[0]), \
                mock.patch.object(scenarios.time, "monotonic", side_effect=lambda: clock[0]), \
                mock.patch.object(scenarios.time, "sleep", side_effect=lambda span: clock.__setitem__(0, clock[0] + span)):
            run = scenarios.Run(state, state, scenarios.Deadline(seconds, 1))
            with mock.patch.object(run, "command", side_effect=command):
                try:
                    if direct:
                        command(["launch"], owner=True)
                        driver.drive(SimpleNamespace(command="move", xy=[600, 360], value=None, duration=0.18, down=False), state)
                    else:
                        run.leg("first", (), {"enter": initial}, [], [], {}, "T18")
                except (InputObserved, OSError, ValueError, subprocess.SubprocessError) as failure:
                    result = failure
                else:
                    raise AssertionError("control must reach refusal or actual first input")
        metadata = [json.loads(Path(path).with_suffix(".json").read_text()) for path, _ in captures
                    if Path(path).with_suffix(".json").exists()]
        with (work / "results.jsonl").open("a") as output:
            output.write(json.dumps({"name": name, "result": type(result).__name__, "error": str(result), "inputs": inputs,
                                     "focuses": focuses, "captures": len(captures), "metadata": len(metadata),
                                     "elapsed": clock[0] - 1000.0, "expectations": expectations}) + "\n")
        diagnostics = [json.loads(path.read_text()) for path in evidence.glob("*.failure.json")]
        return SimpleNamespace(result=result, diagnostics=diagnostics, before_reads=before_reads, visible_searches=visible_searches, calls=calls, inputs=inputs, focuses=focuses, failures=failures, searches=searches,
                               captures=captures, metadata=metadata, elapsed=clock[0] - 1000.0, initial=initial, expectations=expectations)

    race = exercise("resize-race", [frame(small, (1280, 720), expected), frame(expected)])
    require(isinstance(race.result, InputObserved) and race.inputs == [("move", ["600", "360"], 1000.1)] and race.focuses == [1000.1],
            "the actual Run.leg and first driver action must withhold every input until a stable recorded frame, got " + repr(race.result))
    require(len(race.captures) == 2 and all(item["geometry"] == expected and item["verified"] is True for item in race.metadata)
            and race.before_reads[0] == 1000 and race.captures[0][1] == 1000.1,
            "the known startup geometry mismatch must be withheld before import, focus, and input")
    require(race.initial.actions[1][1] == 38.80714273452759, "the original observed wait must remain unmodified")
    for name, first in (("png-mismatch", frame(expected, (1024, 600))), ("after-mismatch", frame(expected, after=alternate))):
        result = exercise(name, [first, frame(expected)])
        require(isinstance(result.result, InputObserved) and len(result.captures) == 3 and result.inputs[0][2] == 1000.1,
                "each independently mismatched captured frame predicate must delay the first real input")
        require(result.metadata[0]["verified"] is False and result.diagnostics[0]["stage"] == "verify_geometry",
                "late capture changes must retain actual rejected geometry without weakening admission")
    result = exercise("wrong-layout", [frame(small), frame(expected)])
    require(isinstance(result.result, InputObserved) and len(result.captures) == 2 and result.inputs[0][2] == 1000.1,
            "a visible window with the wrong journal layout must not be imported before the matching layout")
    result = exercise("journal-layout", [frame(expected), frame(alternate)], layout=alternate)
    require(isinstance(result.result, InputObserved) and result.metadata[0]["expected_geometry"] == alternate
            and all(item["geometry"] == alternate for item in result.metadata),
            "readiness must use the declared journal layout rather than a hardcoded display size")
    result = exercise("unviewable-then-visible", [frame(expected)], visibility_outputs=(empty, ready))
    require(isinstance(result.result, InputObserved) and result.inputs[0][2] == 1000.1
            and result.focuses == [1000.1] and all(at == 1000.1 for _, at in result.captures)
            and result.before_reads[0] == 1000.1,
            "an exact owned title that is initially not IsViewable must not be imported, focused, or sent input")
    for seconds, bound in ((60, 30), (20, 20)):
        for state in ("wrong-layout", "unviewable"):
            options = {"visibility_outputs": (empty,)} if state == "unviewable" else {}
            result = exercise("never-" + state + "-" + str(seconds), [frame(small)], seconds=seconds, **options)
            require(isinstance(result.result, scenarios.Blocked) and not result.inputs and not result.focuses
                    and bound <= result.elapsed < bound + 0.001 and not result.captures and not result.metadata,
                    "startup must withhold import and input and refuse at the original readiness or shorter scenario deadline")
    for name, options in (("appears", {"outputs": (empty, ready)}), ("pending", {"pending": True})):
        result = exercise(name, [frame(expected)], **options)
        require((isinstance(result.result, InputObserved) and result.inputs[0][2] == 1000.1) if name == "appears"
                else (isinstance(result.result, scenarios.Blocked) and not result.calls and not result.inputs),
                "only an absent window or the pending original owner transition may wait")
    for name, options in (("missing-launch", {"pending": "missing"}), ("owner-lease", {"lease_pending": True}),
                          ("empty-success", {"outputs": ((0, "", ""), ready)})):
        result = exercise(name, [frame(expected)], **options)
        require((isinstance(result.result, scenarios.Blocked) and not result.calls and not result.inputs) if name == "missing-launch"
                else (isinstance(result.result, InputObserved) and result.inputs[0][2] == 1000.1),
                "pending launch publication, the admission lease, and initial zero matches must preserve the original finite wait")
    for name, options in (("wrong-pid", {"pid": "54321"}), ("ambiguous", {"outputs": ((0, "77\n88\n", ""),)}),
                          ("stale-process", {"owned": False}), ("stale-launch", {"launch_sha": "changed"}),
                          ("changed-window", {"outputs": (ready, (0, "88\n", ""))}),
                          ("changed-pid", {"pid": ["12345", "54321"]})):
        result = exercise(name, [frame(expected)], **options)
        require(isinstance(result.result, ValueError) and not result.inputs and not result.focuses and result.elapsed == 0,
                "wrong ownership, stale identities, ambiguity, and changed PID or window must fail closed without retry")
    for name in ("source", "display-owner"):
        error = ValueError(name + " integrity refusal")
        result = exercise(name, [frame(expected)], boundary_error=error)
        require(result.result is error and not result.inputs and result.elapsed == 0 and not result.calls,
                "source and display integrity refusals must propagate before native commands")
    for name, output in (("auth", (1, "", "Authorization required\n")), ("display", (1, "", "Error: Can't open display\n")),
                         ("other-status", (2, "", "")), ("output-failure", (1, "77\n", "")),
                         ("none-search", (1, None, None)), ("whitespace-search", (1, " ", "")),
                         ("bytes-search", (1, b"", b""))):
        result = exercise(name, [frame(expected)], outputs=(output,))
        require(result.failures and result.result is result.failures[-1] and result.elapsed == 0 and not result.inputs,
                "authentication, display, and other native errors must propagate unchanged without retry")
    result = exercise("pid-command-failure", [frame(expected)], pid=empty)
    require(result.failures and result.result is result.failures[-1] and result.elapsed == 0 and not result.inputs,
            "window PID lookup failures must propagate unchanged without retry")
    for tool in ("import", "identify", "getwindowgeometry"):
        result = exercise("tool-" + tool, [frame(expected)], tool_failure=tool)
        require(result.failures and result.result is result.failures[-1] and result.elapsed == 0 and not result.inputs,
                "capture and geometry tool failures cannot become startup-frame retries")
    for name, output in (("none-streams", (1, None, None)), ("whitespace-streams", (1, " \n", "\t\n")),
                         ("bytes-streams", (1, b"\x00", b"\xff")), ("other-import-status", (2, "out", "err")),
                         ("bounded-streams", (1, "o" * 8193, "s" * 8193))):
        result = exercise(name, [frame(expected)], tool_failure="import", tool_output=output)
        require(result.result is result.failures[-1] and result.elapsed == 0 and not result.inputs and not result.focuses
                and not result.captures and not result.metadata and len(result.diagnostics) == 1,
                "every real import failure must propagate unchanged and retain its diagnostic before any PNG exists")
        diagnostic = result.diagnostics[0]
        require(diagnostic["stage"] == "import" and diagnostic["argv"] == result.result.cmd
                and diagnostic["returncode"] == output[0] and diagnostic["geometry"] == expected
                and diagnostic["expected_geometry"] == expected and diagnostic["launch_sha256"]
                and not any(key in diagnostic for key in ("after_geometry", "frame_sha256", "dimensions", "verified")),
                "a failed import must retain exact argv, status, binding and before layout without invented PNG or after fields")
        for key, value in zip(("stdout", "stderr"), output[1:]):
            observed = diagnostic[key]
            require(observed["type"] == type(value).__name__, "capture streams must retain their original type")
            if value is None:
                require(observed == {"type": "NoneType", "value": None}, "None cannot be normalized into empty text")
            else:
                field = "text" if isinstance(value, str) else "hex"
                require(observed["length"] == len(value) and observed["truncated"] == (len(value) > 8192)
                        and observed[field] == (value[:8192] if isinstance(value, str) else value[:8192].hex()),
                        "bounded capture streams must retain whitespace, bytes, original length and truncation")
    result = exercise("identify-diagnostic", [frame(expected)], tool_failure="identify", tool_output=(1, "raw out", "raw identify error"))
    require(result.result is result.failures[-1] and len(result.captures) == 1 and len(result.diagnostics) == 1
            and result.diagnostics[0]["stage"] == "identify" and result.diagnostics[0]["geometry"] == expected
            and result.diagnostics[0]["stderr"]["text"] == "raw identify error"
            and not any(key in result.diagnostics[0] for key in ("after_geometry", "frame_sha256", "dimensions")),
            "identify failure must retain the actual error without inventing dimensions or after geometry")
    failure = result.result
    evidence = work / "capture-failed-receipt"
    with mock.patch.object(scenarios, "preflight", side_effect=failure):
        receipt = scenarios.run_scenario("T18", "sp", owned_state(work / "unused-state"), expected=work / "unused-expected",
                                         inputs=work / "unused-inputs", evidence=evidence, seconds=5, cleanup_seconds=1)
    require(receipt["status"] == "failed" and receipt["requirements"] == {} and receipt["qualification"]["complete"] is False
            and receipt["captureFailure"] == result.diagnostics[0]
            and json.loads((evidence / "capture.failure.json").read_text()) == result.diagnostics[0]
            and any(item["path"] == "capture.failure.json" and item["sha256"] == driver.digest(evidence / "capture.failure.json")
                    for item in receipt["artifacts"]),
            "the persisted failed receipt must bind actual capture streams while retaining incomplete qualification")
    result = exercise("diagnostic-write-failure", [frame(expected)], tool_failure="import", diagnostic_failure=True)
    require(isinstance(result.result, OSError) and result.result.__context__ is result.failures[-1]
            and not result.inputs and not result.focuses and not result.diagnostics and result.elapsed == 0,
            "a diagnostic write failure must remain fatal and retain the original command failure as its exception context")
    invalid = {"X": 1, "Y": 0, "WIDTH": 1280, "HEIGHT": 720}
    result = exercise("after-outside-display", [frame(expected, after=invalid)])
    require(isinstance(result.result, ValueError) and not result.inputs and result.elapsed == 0
            and result.metadata[0]["after_geometry"] == invalid and result.metadata[0]["expected_geometry"] == expected,
            "out-of-display geometry must remain fatal while retaining the actual rejected geometry")
    result = exercise("lost-window", [frame(expected)], outputs=(ready, empty))
    require(result.failures and result.result is result.failures[-1] and len(result.captures) == 1 and not result.inputs,
            "a persisted owned window cannot become a retryable absent-window state")
    for change in ("delete-launch", "revert-launch", "lease-contention"):
        result = exercise("admitted-" + change, [frame(expected, (1024, 600))], post_admission=change)
        require(isinstance(result.result, (OSError, ValueError)) and not isinstance(result.result, driver.StartupNotReady)
                and not result.inputs and not result.focuses and len(result.captures) == 1 and result.elapsed == 1000.1 - 1000,
                "missing or reverted launch identity and lease contention after fresh admission must fail closed without another pending loop")
    result = exercise("after-admission", [frame(small, (1280, 720), expected)], direct=True)
    require(isinstance(result.result, ValueError) and not result.inputs and len(result.captures) == 1 and result.elapsed == 0,
            "frame loss before an admitted action must fail once and never retry that action")
    result = exercise("changed-after-readiness", [frame(expected), frame(small)])
    require(isinstance(result.result, ValueError) and not result.inputs and not result.focuses and len(result.captures) == 2
            and result.elapsed == 0 and result.metadata[0]["verified"] is True and result.metadata[1]["verified"] is False
            and result.metadata[1]["geometry"] == small and result.metadata[1]["expected_geometry"] == expected,
            "the first real action must refuse a changed initial layout before every input and without retry")
    resized = {"X": 0, "Y": 0, "WIDTH": 900, "HEIGHT": 600}
    result = exercise("later-resize", [frame(expected), frame(expected), frame(resized)], resize=True)
    require(isinstance(result.result, InputObserved) and [item[0] for item in result.inputs] == ["resize", "move"]
            and result.inputs[0][1] == ["900", "600"] and result.metadata[-1]["geometry"] == resized
            and result.expectations == [[0, 0, 1280, 720], None] and "expected_geometry" not in result.metadata[-1],
            "later user resize must keep its normal preframe and following geometry contract")


def authority_clause(path):
    tree = ast.parse(path.read_text())
    return next(node for node in ast.walk(tree) if isinstance(node, ast.Try) and node.body and
                any(isinstance(child, ast.Call) and isinstance(child.func, ast.Attribute) and child.func.attr == "unlink"
                    and isinstance(child.func.value, ast.Name) and child.func.value.id == "authority" for child in ast.walk(node.body[0])))


def check_cleanup(work):
    path = work / "authority"
    clause = authority_clause(Path(scenarios.driver.__file__))
    for errors, alive, removed in ((["cleanup failed"], True, False), ([], True, False), ([], False, True)):
        path.write_text("owned neutral resource")
        result = {"cleanup_errors": errors} if errors else {}
        child = SimpleNamespace(poll=lambda: None if alive else 0)
        exec(compile(ast.Module(body=[clause], type_ignores=[]), "actual-driver-authority-cleanup", "exec"),
             {"authority": path, "result": result, "process": child, "xvfb": child})
        require(path.exists() is not removed, "authority deletion must follow proven native child closure")
    resources = [work / name for name in ("authority", "socket", "lock")]
    for path in resources:
        path.write_text("owned neutral resource")
    state = work / "state"
    state.mkdir(exist_ok=True)
    (state / "result.json").write_text(json.dumps({"cleanup_errors": ["identity refused"], "game_reaped": False}))
    run = scenarios.Run(state, work, scenarios.Deadline(1, 1))
    refuses(run.cleanup_native, "unproved native closure must fail")
    require(all(path.exists() for path in resources), "scenario must preserve authority socket and lock after cleanup failure")
    require(not any(isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute) and node.func.attr == "unlink"
                    for node in ast.walk(ast.parse(Path(scenarios.__file__).read_text()))), "scenario cannot duplicate native resource deletion")


def check_receipts(work):
    state = owned_state(work / "receipt-state")
    original = (state / "probe.json").read_bytes()
    for case in ("T01", "T14", "T18"):
        evidence = work / ("in-process-" + case)
        receipt = scenarios.run_scenario(case, "mp", state, expected=work / "missing-expected",
                                         inputs=work / "missing-inputs", evidence=evidence, seconds=1, cleanup_seconds=1)
        require(receipt["status"] == "blocked" and receipt["requirements"] == {} and receipt["environment"]["tags"] == [],
                "MP must block before launch without subject or requirement tags")
        require(receipt["qualification"]["complete"] is False, "finite evidence must stay incomplete")
        proof = {"path": evidence.name + "/receipt.json", "sha256": scenarios.PROBE.digest(evidence / "receipt.json")}
        _, gaps = scenarios.COMPLETION.read_receipt(proof, work, receipt["runtimeFingerprint"], None,
            {"sources": {}, "evidencePolicy": {"requiredEnvironmentFields": ["build", "platform", "modFingerprint"]}})
        require("Receipt explicitly declares incomplete qualification" in gaps, "strict reader must retain qualification gap")
        require((state / "probe.json").read_bytes() == original and list(state.iterdir()) == [state / "probe.json"],
                "blocked MP must preserve admitted subject state")
    source = Path(scenarios.__file__).read_text()
    require("subject:normal-player" not in source, "no caller-derived normal player assertion may be emitted")
    require('receipt["context"] = run.legs[0]["observations"][0]["subject"]["mode"]' in source, "positive context must use native observation")
    require('receipt["requirements"]["MEM' not in source, "T14 cannot emit MEM satisfaction")


def check_observer(work):
    cache = work / "observer-cache"
    target = cache / "mods/AtlasVerify"
    shutil.copytree(scenarios.ROOT / "tests/live/fixtures/AtlasVerify", target)
    with mock.patch.object(scenarios.PROBE, "cache_path", return_value=cache):
        scenarios.validate_observer({}, work)
        changed = target / "42/media/lua/client/AtlasVerifySubject.lua"
        changed.write_text(changed.read_text() + "\n")
        refuses(lambda: scenarios.validate_observer({}, work), "a changed installed observer cannot establish reviewed native facts")


def check_version_receipts(work):
    cache = work / "version-cache"
    (cache / "mods").mkdir(parents=True)
    (cache / "mods/default.txt").write_text("mod = KnoxAtlas\nmod = AtlasVerify\n")
    initial = observation()
    scope = initial["storageScope"]
    snapshot = closed(scope, 7)
    baseline = work / "version-baseline.json"
    baseline.write_text(json.dumps(snapshot))
    rules = [{"key": scenarios.readback.digest(scope) + "/settings", "path": ["values", "chosen"],
              "source": "independently chosen seven", "value": 7}]
    manifest = {"archive": "unused-control.zip", "installed_files": {},
                "game_jar_sha256": "3c4a7c5f149d784758c6fb5f8fa85f3a21d572e38bc081400e89035f8120d287"}
    versions = ("42.22.2 3d39148846", "42.22.2", "42.22.20 3d39148846", "42.22.2bogus 3d39148846",
                "42.22.3 3d39148846", "42.22.2 0000000000", "42.22.2 3d39148846 extra",
                " 42.22.2 3d39148846", "42.22.2 3d39148846\n", None, 42)
    for index, version in enumerate(versions):
        evidence = work / ("version-receipt-" + str(index))
        def leg(run, name, phases, inputs, quits, expected, before, scenario):
            observed = {**initial, "path": name + ".observer.json", "applicationFindings": [
                {"expected": 7, "observed": 7, "result": "equal"}]}
            native = {"gameVersion": version, "readOnly": True}
            run.copy_bytes(json.dumps(observed).encode(), observed["path"])
            run.copy_bytes(json.dumps(native).encode(), name + ".native-facts.json")
            run.legs.append({"name": name, "native": native, "observations": [observed], "storageScope": scope})
            return snapshot
        with mock.patch.object(scenarios, "preflight", return_value=(manifest, {}, [], rules, {})), \
                mock.patch.object(scenarios, "validate_observer", return_value=None), \
                mock.patch.object(scenarios.PROBE, "cache_path", return_value=cache), \
                mock.patch.object(scenarios.COMPLETION, "package_identity", return_value="control-package"), \
                mock.patch.object(scenarios.readback, "capture_state", return_value={"artifact": str(baseline)}), \
                mock.patch.object(scenarios.Run, "leg", new=leg):
            receipt = scenarios.run_scenario("T18", "sp", owned_state(work / "unused-state"), expected=work / "unused-expected",
                                             inputs=work / "unused-inputs", evidence=evidence, seconds=5, cleanup_seconds=1)
        saved = json.loads((evidence / "receipt.json").read_text())
        require(saved == receipt and receipt["qualification"]["complete"] is False,
                "version admission must preserve the persisted incomplete receipt contract")
        require(all(item["native"]["gameVersion"] == version for item in saved["observations"]),
                "receipt observations must preserve the complete native version without normalization")
        if index == 0:
            require(receipt["status"] == "partial" and receipt["environment"]["build"] == "42.22.2 Stable",
                    "the recorded stock 42.22.2 revision must reach partial receipt completion")
            execution = json.loads((evidence / "execution.json").read_text())
            require(all(item["native"]["gameVersion"] == "42.22.2 3d39148846" for item in execution["legs"]),
                    "execution evidence must retain the complete observed stock version")
        else:
            require(receipt["status"] == "blocked" and receipt["requirements"] == {} and receipt["environment"]["tags"] == [],
                    "a short, different, malformed, or absent native version cannot establish the pinned build")
            require(not (evidence / "execution.json").exists(), "a refused version cannot emit admitted execution evidence")


def check_capture_diagnostic_files(work):
    driver = scenarios.driver
    geometry = {"X": 0, "Y": 0, "WIDTH": 1280, "HEIGHT": 720}
    record = {"pid": 12345, "start_ticks": "1", "launch_sha256": "neutral-launch"}
    now, monotonic = time.time(), time.monotonic()
    launch = {"started_epoch": now, "started_monotonic": monotonic}
    for phase, span in (("optional", 60), ("quit", 70), ("cleanup", 80)):
        launch.update({phase + "_seconds": span, phase + "_epoch": now + span, phase + "_monotonic": monotonic + span})
    outcomes = []
    for case in ("temporary-symlink", "final-symlink", "final-dangling-symlink", "final-regular"):
        directory = work / ("diagnostic-" + case)
        evidence = directory / "evidence"
        evidence.mkdir(parents=True)
        sentinel = directory / "outside-evidence.txt"
        sentinel.write_bytes(b"unchanged outside evidence\x00\xff")
        frame = evidence / "capture.png"
        final = frame.with_suffix(".failure.json")
        temporary = frame.with_suffix(".failure.tmp")
        if case == "temporary-symlink":
            temporary.symlink_to(sentinel)
        elif case == "final-symlink":
            final.symlink_to(sentinel)
        elif case == "final-dangling-symlink":
            final.symlink_to(directory / "absent.txt")
        else:
            final.write_bytes(b"existing diagnostic must remain unchanged")
        before = final.lstat() if case != "temporary-symlink" else None
        failure = subprocess.CalledProcessError(1, ["import", "-window", "77", str(frame)],
                                                output="", stderr="neutral import refused")
        with mock.patch.object(driver, "native", side_effect=failure) as native:
            try:
                driver.capture_frame({"evidence": str(evidence)}, record, {}, "77", launch, frame,
                                     before=geometry, expected_geometry=geometry)
            except (OSError, subprocess.SubprocessError) as caught:
                if case == "temporary-symlink":
                    require(caught is failure, "successful diagnostic creation must rethrow the original capture failure")
                else:
                    require(isinstance(caught, FileExistsError) and caught.__context__ is failure,
                            "an existing final diagnostic must refuse creation and preserve the capture failure as context")
            else:
                raise AssertionError("capture failure must stay fatal")
        require(native.call_count == 1 and native.call_args.args[0] == ["import", "-window", "77", frame],
                "diagnostic refusal must not retry capture or call another native command")
        require(sentinel.read_bytes() == b"unchanged outside evidence\x00\xff" and not frame.exists(),
                "diagnostics must preserve outside bytes and cannot invent a PNG")
        require(not (directory / "absent.txt").exists(), "a dangling diagnostic link must not create its target")
        if case == "temporary-symlink":
            observed = final.lstat()
            require(observed.st_mode & 0o170000 == 0o100000 and observed.st_mode & 0o777 == 0o600,
                    "a fresh diagnostic must be a regular file with mode 0600")
            require(temporary.is_symlink() and temporary.readlink() == sentinel,
                    "the unused legacy temporary symlink must remain unopened and unchanged")
            diagnostic = json.loads(final.read_text())
            require(diagnostic["stage"] == "import" and diagnostic["geometry"] == geometry
                    and diagnostic["expected_geometry"] == geometry and diagnostic["returncode"] == 1
                    and diagnostic["stderr"] == {"type": "str", "length": 22, "truncated": False, "text": "neutral import refused"}
                    and diagnostic["argv"] == failure.cmd
                    and not any(key in diagnostic for key in ("dimensions", "frame_sha256", "after_geometry", "verified")),
                    "a complete failure diagnostic must contain actual import evidence without invented frame values")
            require(failure.capture_failure_path == final and failure.capture_failure == diagnostic,
                    "only a fully written diagnostic may attach evidence to the original exception")
        else:
            require(final.lstat() == before, "a colliding diagnostic must retain its original metadata")
            require(not hasattr(failure, "capture_failure") and not hasattr(failure, "capture_failure_path"),
                    "a failed diagnostic writer cannot bind diagnostic evidence to the capture failure")
            if case == "final-regular":
                require(final.read_bytes() == b"existing diagnostic must remain unchanged",
                        "a colliding regular diagnostic must retain every original byte")
        outcomes.append({"case": case, "status": "pass", "outsideBytesUnchanged": True,
                         "originalCaptureFailurePreserved": True, "nativeCalls": native.call_count})
    evidence = work / "diagnostic-incomplete"
    evidence.mkdir()
    frame = evidence / "capture.png"
    failure = subprocess.CalledProcessError(1, ["import", "-window", "77", str(frame)], output="", stderr="neutral refusal")
    write_failure = OSError("neutral serialization refused after exclusive creation")
    with mock.patch.object(driver, "native", side_effect=failure), \
            mock.patch.object(driver.json, "dumps", side_effect=write_failure):
        try:
            driver.capture_frame({"evidence": str(evidence)}, record, {}, "77", launch, frame,
                                 before=geometry, expected_geometry=geometry)
        except OSError as caught:
            require(caught is write_failure and caught.__context__ is failure,
                    "failure after exclusive creation must retain the original capture exception as context")
        else:
            raise AssertionError("an incomplete diagnostic cannot pass capture")
    final = frame.with_suffix(".failure.json")
    require(final.read_bytes() == b"" and final.lstat().st_mode & 0o777 == 0o600 and not final.is_symlink()
            and not frame.exists(), "an incomplete diagnostic must remain private failed data without an invented PNG")
    require(not hasattr(failure, "capture_failure") and not hasattr(write_failure, "capture_failure")
            and not hasattr(failure, "capture_failure_path") and not hasattr(write_failure, "capture_failure_path"),
            "an incomplete diagnostic cannot attach evidence to either exception")
    receipt_directory = work / "diagnostic-incomplete-receipt"
    with mock.patch.object(scenarios, "preflight", side_effect=write_failure):
        receipt = scenarios.run_scenario("T18", "sp", owned_state(work / "unused-state"), expected=work / "unused-expected",
                                         inputs=work / "unused-inputs", evidence=receipt_directory, seconds=5, cleanup_seconds=1)
    require(receipt["status"] == "failed" and receipt["requirements"] == {} and receipt["qualification"]["complete"] is False
            and "captureFailure" not in receipt and not (receipt_directory / "capture.failure.json").exists()
            and not any(item["path"] == "capture.failure.json" for item in receipt["artifacts"]),
            "an incomplete private diagnostic cannot become receipt evidence or establish qualification")
    outcomes.append({"case": "incomplete-diagnostic", "status": "pass", "privateEmptyFile": True,
                     "originalCaptureFailurePreserved": True, "receiptHasNoDiagnosticBinding": True})
    return outcomes


def main():
    if sys.platform != "linux" or ctypes.CDLL(None, use_errno=True).prctl(36, 1, 0, 0, 0) != 0:
        raise SystemExit("Linux child-subreaper ownership is required")
    with tempfile.TemporaryDirectory(prefix="finite-boundaries-") as temporary:
        root = Path(temporary).resolve() / "app-verification/KnoxAtlas"
        root.parent.mkdir()
        scenarios.PROBE.initialize_root(root)
        work = root / "controls"
        work.mkdir()
        check_cli(work)
        check_readback(work)
        check_journals(work)
        check_menu_readiness(work)
        check_commands(work)
        with mock.patch.object(subprocess, "Popen", side_effect=forbidden), \
                mock.patch.object(os, "kill", side_effect=forbidden), mock.patch.object(os, "killpg", side_effect=forbidden), \
                mock.patch.object(scenarios.PROBE, "process_identity", side_effect=forbidden), \
                mock.patch.object(scenarios.PROBE, "active_cache", side_effect=forbidden):
            check_scope()
            check_wait(work)
            check_window_readiness(work)
            check_capture_diagnostic_files(work)
            check_cleanup(work)
            check_receipts(work)
            check_observer(work)
            check_version_receipts(work)
    print(json.dumps({"status": "pass", "liveGame": "not_run", "positiveClientReceipts": 0,
                      "checks": ["blocked CLI and immutable receipts", "independent native-format readback", "journal admission", "SHA-bound menu plan, real matcher CLI, same-lock stable admission, fresh final reset and unheld bounded refusal", "neutral Python ownership", "same observed scope and restored values", "after-final-action capture", "bounded owned-window startup discovery", "native cleanup preservation", "native-derived subject and blocked MP", "exact native version receipt admission"],
                      "affinity": sorted(os.sched_getaffinity(0)), "coreLimits": list(resource.getrlimit(resource.RLIMIT_CORE))}))


if __name__ == "__main__":
    main()
