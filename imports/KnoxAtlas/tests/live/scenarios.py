#!/usr/bin/env python3
"""Run finite Atlas workflows through the existing driver and private-store reader."""

import argparse
import ctypes
from dataclasses import dataclass
from datetime import datetime, timezone
import importlib.util
import json
import math
import os
from pathlib import Path
import resource
import signal
import subprocess
import sys
import time

import driver
import menu_readiness
import readback

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("atlas_scenario_completion", ROOT / "tools/completion.py")
COMPLETION = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(COMPLETION)
PROBE = driver.PROBE
SCENARIOS = {
    "T01": (("activation", "reopen"), (
        "Server restart, character change, hosted transition, disable/re-enable, and package update were not exercised.",
        "Native mode and active mods are observed read-only. Player role and privileges remain partial and establish no normal-player qualification.")),
    "T14": (("pass", "inspect", "transfer", "revisit"), (
        "The current observer has no independent native container identity, direct contents, or synchronization-completion observation. No memory requirement is satisfied.",
        "Supported automation, delayed synchronization, duplicate updates, nested bags, basements, and container-class coverage were not exercised.")),
    "T18": (("write", "reopen"), (
        "Interrupted writes, truncation, quota exhaustion, schema changes, downgrade, reinstall, profile changes, hostile import, and public-cache purge were not exercised.",
        "Outgoing request capture, export review/redaction, and native-save integrity require independent observations not supplied by the current reader.")),
}
REPLAY = {"click", "right", "move", "double", "control", "key", "type", "scroll", "drag", "resize"}
SOURCES = ("PRD.md", "docs/approved-scope.md", "tools/probe.py", "tools/completion.py", "tests/live/driver.py", "tests/live/readback.py", "tests/live/scenarios.py", "tests/live/menu_readiness.py", "tests/live/fixtures/AtlasVerify/42/media/lua/client/AtlasVerify.lua", "tests/live/fixtures/AtlasVerify/42/media/lua/client/NativeFacts.lua", "tests/live/fixtures/AtlasVerify/42/media/lua/client/AtlasVerifySubject.lua")


class Blocked(ValueError):
    pass


@dataclass(frozen=True)
class Journal:
    actions: list
    initial_geometry: dict = None


def read_json(path, maximum=4194304):
    return readback.decode(readback.bounded_read(Path(path), maximum))


def write_once(path, value):
    with path.open("x", encoding="utf-8") as stream:
        json.dump(value, stream, indent=2, ensure_ascii=False, allow_nan=False)
        stream.write("\n")
    path.chmod(0o600)
    return path


def group_members(group):
    members = {}
    for entry in Path("/proc").iterdir():
        if entry.name.isdigit():
            try:
                fields = entry.joinpath("stat").read_text().rsplit(")", 1)[1].split()
                if int(fields[2]) == group and int(fields[3]) == group and entry.stat().st_uid == os.getuid():
                    members[int(entry.name)] = int(fields[19])
            except (FileNotFoundError, ProcessLookupError, PermissionError):
                continue
    return members


class Deadline:
    def __init__(self, seconds, cleanup_seconds):
        self.epoch, self.monotonic = time.time(), time.monotonic()
        self.work = seconds
        self.cleanup = seconds + cleanup_seconds
        self.cancelled = None

    def remaining(self, cleanup=False):
        span = self.cleanup if cleanup else self.work
        return max(0, min(self.epoch + span - time.time(), self.monotonic + span - time.monotonic()))

    def check(self):
        if self.cancelled is not None:
            raise ValueError("scenario cancelled by " + signal.Signals(self.cancelled).name)
        if self.remaining() <= 0:
            raise ValueError("fixed scenario deadline reached")


class Command:
    def __init__(self, argv, log, deadline):
        deadline.check()
        self.deadline = deadline
        self.argv = list(map(str, argv))
        self.log = log
        with log.open("xb") as output:
            log.chmod(0o600)
            self.process = subprocess.Popen(self.argv, stdin=subprocess.DEVNULL, stdout=output,
                                            stderr=subprocess.STDOUT, start_new_session=True)

    def stop(self, grace=2):
        for signum, grace in ((signal.SIGTERM, grace), (signal.SIGKILL, self.deadline.remaining(cleanup=True))):
            if group_members(self.process.pid):
                os.killpg(self.process.pid, signum)
            end = time.monotonic() + min(grace, self.deadline.remaining(cleanup=True))
            while time.monotonic() < end and group_members(self.process.pid):
                self.reap()
                time.sleep(min(0.02, max(0, end - time.monotonic())))
            self.reap()
        if self.process.poll() is None or group_members(self.process.pid):
            raise ValueError("owned command did not settle by its fixed cleanup deadline")

    def reap(self):
        self.process.poll()
        for pid in group_members(self.process.pid):
            if pid != self.process.pid:
                try:
                    os.waitpid(pid, os.WNOHANG)
                except ChildProcessError:
                    pass

    def wait(self, seconds=None):
        end = time.monotonic() + min(seconds if seconds is not None else self.deadline.remaining(), self.deadline.remaining())
        try:
            while self.process.poll() is None:
                self.deadline.check()
                if time.monotonic() >= end:
                    raise ValueError("bounded command deadline reached")
                time.sleep(min(0.02, max(0, end - time.monotonic())))
            if group_members(self.process.pid):
                raise ValueError("owned command left descendants after its leader exited")
            if self.process.returncode:
                raise ValueError("driver command failed; inspect " + self.log.name)
        except BaseException:
            self.stop()
            raise


def journal(path, *, quit_only=False, consumed=None, initial_layout=False):
    data = readback.bounded_read(path, 1048576)
    if consumed is not None:
        consumed[path.name] = data
    rows = [readback.decode(line) for line in data.splitlines() if line.strip()]
    if not 1 <= len(rows) <= 128:
        raise Blocked("each existing driver action journal needs 1 to 128 actions")
    commands = {"quitclick", "quitkey"} if quit_only else REPLAY
    result = []
    previous = None
    for row in rows:
        if not isinstance(row, dict) or row.get("command") not in commands:
            raise Blocked("journal contains an unsupported driver action")
        command = row["command"]
        observed_at = row.get("at")
        if isinstance(observed_at, bool) or not isinstance(observed_at, (int, float)) or not math.isfinite(observed_at) or observed_at <= 0:
            raise Blocked("journal needs the driver's actual finite action timestamps")
        delay = 0 if previous is None else observed_at - previous
        if not 0 <= delay <= 180:
            raise Blocked("journal action times must be ordered with gaps at most 180 seconds")
        previous = observed_at
        argv = [command]
        if row.get("value") is not None:
            if not isinstance(row["value"], str) or len(row["value"]) > 4096:
                raise Blocked("journal action value must be bounded text")
            argv += ["--value", row["value"]]
        if row.get("xy") is not None:
            if not isinstance(row["xy"], list) or any(type(value) is not int for value in row["xy"]):
                raise Blocked("journal coordinates must be integers")
            argv += ["--xy", *map(str, row["xy"])]
        if command == "scroll":
            raise Blocked("historical driver logs do not record scroll direction; re-record that input with keys")
        result.append((argv, delay))
    if quit_only and len(result) != 1:
        raise Blocked("Quit journal must contain exactly one final native Quit action")
    initial_geometry = rows[0].get("geometry") if initial_layout else None
    if initial_layout:
        try:
            driver.check_geometry(initial_geometry, {"width": 3840, "height": 2160})
        except driver.WindowGeometryError as failure:
            raise Blocked("initial input requires its recorded complete-window geometry") from failure
    return Journal(result, initial_geometry)


class Run:
    def __init__(self, state, evidence, deadline):
        self.state, self.evidence, self.deadline = state, evidence, deadline
        self.owner = None
        self.counter = 0
        self.artifacts = set()
        self.legs = []
        self.peak_rss = 0
        self.menu_plan = None
        self.menu_gates = {}
        self.menu_executed = set()
        self.menu_reports = []

    def artifact(self, path):
        self.artifacts.add(path.relative_to(self.evidence).as_posix())
        return path

    def copy(self, path, name):
        data = readback.bounded_read(path, 16777216)
        return self.copy_bytes(data, name)

    def copy_bytes(self, data, name):
        target = self.evidence / name
        with target.open("xb") as stream:
            stream.write(data)
        target.chmod(0o600)
        return self.artifact(target)

    def command(self, args, *, owner=False):
        self.counter += 1
        log = self.artifact(self.evidence / f"command-{self.counter:03d}.log")
        child = Command([sys.executable, "-B", Path(driver.__file__), *args, "--state", self.state], log, self.deadline)
        if owner:
            self.owner = child
        else:
            child.wait()
        return child

    def collect_menu_reports(self):
        source = Path(driver.load(self.state)["evidence"])
        launch_sha = PROBE.digest(self.state / "launch.json")
        for report in sorted(source.glob("menu-readiness-*.json")):
            if report.name in self.menu_reports:
                continue
            data = readback.bounded_read(report, 4194304)
            value = readback.decode(data)
            if (value.get("binding", {}).get("plan_sha256") != PROBE.digest(self.menu_plan)
                    or value.get("identity", {}).get("launch_sha256") != launch_sha):
                continue
            self.copy_bytes(data, report.name)
            self.menu_reports.append(report.name)
            frames = {value.get("admitted_frame")}
            if value.get("observations"):
                frames.add(value["observations"][-1]["frame"])
            for item in frames - {None}:
                frame = Path(item)
                if frame.parent != source:
                    raise ValueError("menu readiness frame left the owned evidence directory")
                expected_sha = next(observation["frame_sha256"] for observation in value["observations"] if observation["frame"] == item)
                if PROBE.digest(frame) != expected_sha:
                    raise ValueError("menu readiness observation frame changed")
                copied = self.copy(frame, frame.name)
                if PROBE.digest(copied) != expected_sha:
                    raise ValueError("menu readiness copied frame changed")
                self.copy(frame.with_suffix(".json"), frame.with_suffix(".json").name)

    def replay(self, actions, *, expected_geometry=None, menu_journal=None):
        for index, (action, delay) in enumerate(actions.actions):
            self.deadline.check()
            end = time.monotonic() + delay
            while time.monotonic() < end:
                self.deadline.check()
                time.sleep(min(0.1, max(0, end - time.monotonic())))
            expectation = ["--expected-geometry", *(str(expected_geometry[key]) for key in ("X", "Y", "WIDTH", "HEIGHT"))] if index == 0 and expected_geometry is not None else []
            gate = (menu_journal, index)
            admission = []
            previous_reports = len(self.menu_reports)
            if gate in self.menu_gates:
                admission = ["--menu-readiness", self.menu_plan, "--menu-journal", self.evidence / ("input-" + menu_journal + ".jsonl"),
                             "--menu-action", str(index), "--menu-journal-name", menu_journal,
                             "--work-deadline-epoch", str(self.deadline.epoch + self.deadline.work),
                             "--work-deadline-monotonic", str(self.deadline.monotonic + self.deadline.work)]
            try:
                self.command(action + expectation + admission)
            finally:
                if admission:
                    self.collect_menu_reports()
            if admission:
                reports = [read_json(self.evidence / name) for name in self.menu_reports[previous_reports:]]
                if len(reports) != 1 or reports[0].get("status") != "admitted" or reports[0].get("binding") != self.menu_gates[gate].binding:
                    raise ValueError("executed menu readiness action lacks its bound admitted report")
                self.menu_executed.add(gate)
        return time.time()

    def wait_observer(self, name, launch_epoch):
        manifest = driver.load(self.state)
        cache = PROBE.cache_path(manifest, "client", self.state)
        path = cache / "Lua/AtlasVerify" / name
        end = time.monotonic() + min(30, self.deadline.remaining())
        while time.monotonic() < end:
            self.deadline.check()
            if self.owner.process.poll() is not None:
                raise ValueError("foreground owner exited before the required observation")
            driver.owned(self.state)
            try:
                before = path.stat()
                data = readback.bounded_read(path, 4194304)
                value = readback.decode(data)
                after = path.stat()
                stable = all(getattr(before, key) == getattr(after, key) for key in ("st_dev", "st_ino", "st_mtime_ns", "st_size"))
                if not isinstance(value, dict):
                    raise Blocked("observer output must be an actual JSON object")
                if stable and before.st_mtime > launch_epoch and (name != "report.json" or (value.get("initialized") is True and type(value.get("capturedAtMs")) in (int, float) and value["capturedAtMs"] / 1000 > launch_epoch)):
                    if name == "native-facts.json" and (value.get("readOnly") is not True or value.get("capturedAtMs", 0) / 1000 < launch_epoch - 2):
                        raise ValueError("native facts do not belong to this launch")
                    return data, value
            except (FileNotFoundError, json.JSONDecodeError):
                pass
            time.sleep(min(0.1, max(0, end - time.monotonic())))
        raise Blocked("fresh observer prerequisite unavailable: " + name)

    def capture(self, label, since):
        data, value = self.wait_observer("report.json", since)
        copied = self.copy_bytes(data, label + ".observer.json")
        frame = "scenario-" + str(time.time_ns()) + "-" + label + ".png"
        self.command(["shot", "--value", frame])
        manifest = driver.load(self.state)
        self.copy(Path(manifest["evidence"]) / frame, label + ".png")
        self.copy((Path(manifest["evidence"]) / frame).with_suffix(".json"), label + ".frame.json")
        record = manifest["processes"]["client"]
        status = Path("/proc") / str(record["pid"]) / "status"
        for line in status.read_text().splitlines():
            if line.startswith("VmHWM:"):
                self.peak_rss = max(self.peak_rss, int(line.split()[1]) * 1024)
        return copied, value

    def leg(self, name, phases, inputs, quit_actions, rules, baseline, scenario):
        initial = inputs["reopen-enter" if name == "reopen" else "enter"]
        if initial.initial_geometry is None:
            raise Blocked("initial input requires its recorded complete-window geometry")
        remaining = self.deadline.remaining()
        if remaining <= 10:
            raise ValueError("not enough original deadline remains to admit a game leg")
        previous_launch = PROBE.digest(self.state / "launch.json") if (self.state / "launch.json").exists() else None
        self.command(["launch", "--optional-seconds", str(remaining * 0.7), "--quit-seconds", str(remaining * 0.9),
                      "--cleanup-seconds", str(min(86400, self.deadline.remaining(cleanup=True)))], owner=True)
        end = time.monotonic() + min(30, self.deadline.remaining())
        admitted_launch = None
        while time.monotonic() < end:
            self.deadline.check()
            if self.owner.process.poll() is not None:
                self.owner.wait()
                raise ValueError("owner ended before input admission")
            try:
                if admitted_launch is None:
                    admitted_launch = driver.startup_launch(self.state, previous_launch)
                frame = driver.startup_frame(self.state, initial.initial_geometry, end, admitted_launch)
                self.copy(frame, name + ".ready.png")
                self.copy(frame.with_suffix(".json"), name + ".ready.json")
                break
            except driver.StartupNotReady:
                time.sleep(min(0.1, max(0, end - time.monotonic())))
        else:
            raise Blocked("owned native window did not establish the recorded initial frame")
        launch = read_json(self.state / "launch.json")
        self.replay(initial, expected_geometry=initial.initial_geometry,
                    menu_journal="reopen-enter" if name == "reopen" else "enter")
        native_data, native = self.wait_observer("native-facts.json", launch["started_epoch"])
        self.copy_bytes(native_data, name + ".native-facts.json")
        observations = []
        for phase in phases:
            since = self.replay(inputs[phase])
            path, value = self.capture(phase, since)
            binding = observed_scope(value)
            if observations and observations[0]["storageScope"] != binding:
                raise ValueError("observed subject scope changed within a leg")
            live = live_findings(value, rules, baseline) if scenario != "T14" else []
            if any(item["result"] != "equal" for item in live):
                raise ValueError("observed application value differs after final phase action")
            observations.append({"phase": phase, "behavior": "actions_only" if scenario == "T14" else "observed_values",
                                 "path": path.name, "initialized": True, "storageScope": binding,
                                 "subject": value["subject"], "afterActionsEpoch": since,
                                 "capturedAtMs": value["capturedAtMs"], "applicationFindings": live})
        self.replay(quit_actions)
        self.owner.wait()
        self.owner = None
        self.command(["finish"])
        finish = read_json(self.state / "finish.json")
        closed = self.copy(Path(finish["readback"]), name + ".closed.readback.json")
        for file in ("probe.json", "launch.json", "display.json", "result.json", "finish.json"):
            self.copy(self.state / file, name + "." + file)
        launch_sha = PROBE.digest(self.state / "launch.json")
        action_data = readback.bounded_read(Path(driver.load(self.state)["evidence"]) / "actions.jsonl", 16777216)
        rows = [readback.decode(line) for line in action_data.splitlines() if line.strip()]
        owned_actions = [row for row in rows if row.get("launch_sha256") == launch_sha]
        self.artifact(write_once(self.evidence / (name + ".actions.json"), owned_actions))
        source_evidence = Path(driver.load(self.state)["evidence"])
        for index, action in enumerate(owned_actions):
            frame = Path(action["preframe"])
            if frame.parent != source_evidence or PROBE.digest(frame) != action["preframe_sha256"]:
                raise ValueError("action preframe provenance changed")
            self.copy(frame, f"{name}.action-{index:03d}.png")
            self.copy(frame.with_suffix(".json"), f"{name}.action-{index:03d}.json")
        result = read_json(closed)
        bind_closed(result, observations[-1]["storageScope"], rules)
        self.legs.append({"name": name, "native": native, "observations": observations, "closed": closed.name,
                          "storageScope": observations[-1]["storageScope"]})
        return result

    def cleanup(self):
        errors = []
        if self.owner is not None:
            try:
                self.owner.stop(grace=min(20, self.deadline.remaining(cleanup=True)))
            except (OSError, ValueError) as failure:
                errors.append(str(failure))
            self.owner = None
            try:
                self.cleanup_native()
            except (OSError, ValueError, KeyError, TypeError) as failure:
                errors.append(str(failure))
        return errors

    def cleanup_native(self):
        result = read_json(self.state / "result.json")
        fields = ("game_reaped", "display_reaped", "authority_absent", "socket_absent", "lock_absent")
        if result.get("cleanup_errors") or not all(result.get(key) is True for key in fields):
            raise ValueError("foreground driver cleanup did not prove native closure; display resources preserved")


def observed_scope(value):
    subject = value.get("subject", {})
    if subject.get("readOnly") is not True or subject.get("mode") != "sp" or subject.get("playerPresent") is not True:
        raise Blocked("native observation does not establish an SP player subject")
    scope = value.get("scope", {})
    text = value.get("storageScope")
    if not isinstance(text, str):
        raise Blocked("observer has no actual application storage scope")
    identity = readback.decode(text)
    if (not isinstance(identity, dict) or not isinstance(identity.get("id"), str) or not identity["id"]
            or identity != scope.get("storageIdentity") or not isinstance(identity.get("world"), str)
            or not identity["world"] or identity["world"] != subject.get("world") or scope.get("world") != identity["world"]):
        raise ValueError("application storage scope does not match the native observed world")
    return text


def bind_closed(closed, storage_scope, rules):
    if closed.get("phase") != "closed_offline" or closed["privateStore"]["errors"]:
        raise ValueError("scope binding requires an error-free closed readback")
    prefix = readback.digest(storage_scope) + "/"
    for rule in rules:
        if not rule["key"].startswith(prefix) or rule["key"] not in closed["privateStore"]["latest"]:
            raise ValueError("closed comparison partition does not belong to the observed subject scope")


def live_findings(value, rules, baseline):
    scope = observed_scope(value)
    prefix = readback.digest(scope) + "/"
    actual = {}
    for rule in rules:
        if not rule["key"].startswith(prefix):
            raise ValueError("application comparison partition does not belong to the observed subject scope")
        kind = rule["key"][len(prefix):]
        if kind not in value.get("privateState", {}):
            raise Blocked("observer does not expose actual restored application values for " + kind)
        actual[rule["key"]] = {"payload": value["privateState"][kind], "contentSha256": readback.digest(value["privateState"][kind])}
    return readback.compare_state(baseline, {"phase": "observed_application", "privateStore": {"latest": actual, "errors": []}}, rules)


def validate_observer(manifest, state):
    source = ROOT / "tests/live/fixtures/AtlasVerify"
    installed = PROBE.cache_path(manifest, "client", state) / "mods/AtlasVerify"
    if PROBE.tree_files(installed) != PROBE.tree_files(source):
        raise Blocked("installed developer observer differs from the reviewed source; stage a fresh cache")


def preflight(scenario, context, state, inputs, expected, manifest):
    if context != "sp":
        raise Blocked("MP requires independently observed native subject role, peer identity, server readiness, and ordinary metadata activation; the current observer does not supply them")
    PROBE.validate_artifacts(manifest)
    if manifest.get("mod_id") != "KnoxAtlas" or not manifest.get("archive") or not manifest.get("observer"):
        raise Blocked("stage the frozen KnoxAtlas archive with the explicit --observer diagnostic lane")
    validate_observer(manifest, state)
    if manifest.get("game_jar_sha256") != driver.JAR_PIN:
        raise Blocked("this finite runner requires the reviewed 42.22.2 Stable engine identity")
    if PROBE.active_cache(PROBE.cache_path(manifest, "client", state)):
        raise Blocked("scenario owns its foreground launches and requires a stopped disposable cache")
    if (state / "launch.json").exists() and not (state / "finish.json").exists():
        raise Blocked("finish the previous normal Quit before running a scenario")
    phases = SCENARIOS[scenario][0]
    names = ("enter", *phases, *(("reopen-enter",) if scenario != "T14" else ()))
    consumed = {}
    journals = {name: journal(inputs / (name + ".jsonl"), consumed=consumed, initial_layout=name in {"enter", "reopen-enter"}) for name in names}
    quits = journal(inputs / "quit.jsonl", quit_only=True, consumed=consumed)
    consumed["expected.json"] = readback.bounded_read(expected, 4194304)
    rules = readback.decode(consumed["expected.json"])
    if not isinstance(rules, list) or not 1 <= len(rules) <= 128:
        raise Blocked("provide 1 to 128 independent existing readback comparison rules")
    for rule in rules:
        if (not isinstance(rule, dict) or not isinstance(rule.get("key"), str) or not isinstance(rule.get("path"), list)
                or not isinstance(rule.get("source"), str) or not rule["source"].strip()
                or ("value" in rule) == (rule.get("retain") is True)):
            raise Blocked("invalid existing readback comparison rule")
        if len(rule["path"]) > 64 or any(not isinstance(part, str) and (type(part) is not int or part < 0) for part in rule["path"]):
            raise Blocked("readback paths require at most 64 string keys or nonnegative integer indices")
        if scenario == "T14" and not rule["key"].endswith("/memory"):
            raise Blocked("T14 expected rules must address persisted memory partitions")
    return manifest, journals, quits, rules, consumed


def run_scenario(scenario, context, subject_state, *, expected, inputs, evidence, seconds=600, cleanup_seconds=30, menu_plan=None):
    if scenario not in SCENARIOS or context not in {"sp", "mp"}:
        raise ValueError("scenario must be T01, T14, or T18 with context sp or mp")
    if not 0 < seconds <= 86000 or not 0 < cleanup_seconds <= 300 or seconds + cleanup_seconds > 86400:
        raise ValueError("scenario and cleanup budgets must be positive and total at most 86400 seconds")
    state = PROBE.private_path(subject_state)
    manifest = driver.load(state)
    evidence = PROBE.private_path(evidence)
    if PROBE.verification_root(evidence) != manifest.get("verification_root"):
        raise ValueError("scenario state and evidence must share one verification root")
    if evidence.exists() and any(evidence.iterdir()):
        raise ValueError("scenario evidence must be fresh and empty")
    evidence.mkdir(parents=True, exist_ok=True, mode=0o700)
    evidence.chmod(0o700)
    deadline = Deadline(seconds, cleanup_seconds)
    run = Run(state, evidence, deadline)
    previous = {signum: signal.getsignal(signum) for signum in (signal.SIGINT, signal.SIGHUP, signal.SIGTERM)}
    def cancel(signum, frame):
        if deadline.cancelled is None:
            deadline.cancelled = signum
    receipt = {"schema": 1, "context": context, "scenario": scenario, "recordedAt": datetime.now(timezone.utc).isoformat(),
               "runtimeFingerprint": COMPLETION.runtime_fingerprint(), "packageSha256": None,
               "sourceHashes": {name: PROBE.digest(ROOT / name) for name in SOURCES if (ROOT / name).is_file()},
               "status": "blocked", "qualification": {"complete": False, "gaps": list(SCENARIOS[scenario][1])},
               "requirements": {}, "settings": {}, "artifacts": [], "environment": {"tags": []}, "execution": {}}
    receipt["menuReadiness"] = {"requested": menu_plan is not None, "status": "pending" if menu_plan is not None else "not_requested",
                                "scope": "Declared menu regions only; geometry admission alone does not establish menu readiness.",
                                "reports": run.menu_reports}
    try:
        for signum in previous:
            signal.signal(signum, cancel)
        manifest, actions, quits, rules, consumed = preflight(scenario, context, state, Path(inputs), Path(expected), manifest)
        if menu_plan is not None:
            data, run.menu_gates = menu_readiness.plan(menu_plan, {name: consumed[name + ".jsonl"]
                for name in actions if name in {"enter", "reopen-enter"}})
            run.menu_plan = run.copy_bytes(data, "input-menu-readiness.json")
            receipt["menuReadiness"].update({"status": "validated", "planSha256": PROBE.digest(run.menu_plan),
                                            "policy": menu_readiness.POLICY, "stabilitySeconds": menu_readiness.STABILITY_SECONDS})
        deadline.check()
        receipt["runtimeFingerprint"] = COMPLETION.runtime_fingerprint()
        receipt["packageSha256"] = COMPLETION.package_identity(Path(manifest["archive"]))
        receipt["sourceHashes"] = {name: PROBE.digest(ROOT / name) for name in SOURCES}
        for name, data in consumed.items():
            run.copy_bytes(data, name if name == "expected.json" else "input-" + name)
        before = readback.capture_state(state, "scenario-before-" + str(time.time_ns()))
        baseline_path = run.copy(Path(before["artifact"]), "baseline.readback.json")
        baseline = read_json(baseline_path)
        if scenario == "T14":
            observed = run.leg("inspection", SCENARIOS[scenario][0], actions, quits, rules, baseline, scenario)
        else:
            first = SCENARIOS[scenario][0][0]
            observed = run.leg("first", (first,), actions, quits, rules, baseline, scenario)
        findings = readback.compare_state(baseline, observed, rules)
        run.artifact(write_once(evidence / "first.comparison.json", {"findings": findings}))
        if any(item["result"] != "equal" for item in findings):
            raise ValueError("first closed private-state comparison differs")
        if scenario != "T14":
            retained = run.leg("reopen", ("reopen",), actions, quits, rules, observed, scenario)
            if run.legs[0]["storageScope"] != run.legs[1]["storageScope"]:
                raise ValueError("reopened subject scope differs from the first observed subject")
            findings = readback.compare_state(observed, retained, rules)
            run.artifact(write_once(evidence / "reopen.comparison.json", {"findings": findings}))
            if any(item["result"] != "equal" for item in findings):
                raise ValueError("reopened closed private-state comparison differs")
        receipt["status"] = "partial"
        if run.menu_plan is not None:
            if run.menu_executed != set(run.menu_gates):
                raise ValueError("declared menu readiness gates were not all executed")
            receipt["menuReadiness"]["status"] = "matched_declared_plan"
        if (COMPLETION.runtime_fingerprint() != receipt["runtimeFingerprint"]
                or any(PROBE.digest(ROOT / name) != sha for name, sha in receipt["sourceHashes"].items())):
            raise ValueError("runtime or verification source changed during the scenario")
        validate_observer(manifest, state)
        receipt["qualification"]["gaps"].append("These finite phases do not cover the complete catalogue scenario or every fixed requirement check.")
        receipt["observations"] = run.legs
        native = run.legs[0]["native"]
        version = native.get("gameVersion")
        if version != "42.22.2 3d39148846":
            raise Blocked("actual native gameVersion does not establish 42.22.2 Stable")
        configuration = {"selected": (PROBE.cache_path(manifest, "client", state) / "mods/default.txt").read_text(),
                         "installed": manifest["installed_files"]}
        receipt["environment"] = {"build": "42.22.2 Stable", "platform": sys.platform,
                                  "modFingerprint": readback.digest(configuration), "engineJarSha256": manifest["game_jar_sha256"],
                                  "tags": ["game:licensed-client", "build:42.22.2-stable", "diagnostic:observer"]}
        receipt["context"] = run.legs[0]["observations"][0]["subject"]["mode"]
        receipt["qualification"]["gaps"].append("Native role and privilege facts remain partial. No normal-player subject qualification is claimed.")
        configuration["nativeActiveMods"] = [observation["subject"].get("activeMods") for leg in run.legs for observation in leg["observations"]]
        if any(not isinstance(mods, dict) or mods.get("complete") is not True for mods in configuration["nativeActiveMods"]):
            receipt["qualification"]["gaps"].append("At least one native active-mod observation is incomplete.")
        receipt["environment"]["modFingerprint"] = readback.digest(configuration)
        receipt["durationSeconds"] = time.monotonic() - deadline.monotonic
        run.artifact(write_once(evidence / "execution.json", {"context": receipt["context"], **receipt["environment"],
                     "packageSha256": receipt["packageSha256"], "durationSeconds": receipt["durationSeconds"],
                     "configuration": configuration, "legs": run.legs}))
        receipt["execution"] = {key: {"path": "execution.json", "pointer": "/" + key} for key in
                                ("context", "build", "platform", "modFingerprint", "engineJarSha256", "packageSha256", "durationSeconds", "tags")}
        if scenario == "T01":
            observation = run.legs[0]["observations"][0]
            receipt["requirements"]["DEP-01"] = {"status": "pass", "assertions": [{"name": "Observed local Atlas activation in the instrumented client",
                "scenario": scenario, "tags": ["lifecycle:activation"], "expected": True, "actual": True, "passed": True,
                "expectedSource": "PRD.md section 18 T01", "actualReference": {"path": observation["path"], "pointer": "/initialized"},
                "evidence": [observation["path"], "first.native-facts.json", "first.finish.json"]}]}
        if scenario in {"T01", "T18"}:
            assertions = []
            for index, item in enumerate(findings):
                if rules[index].get("retain"):
                    continue
                assertions.append({"name": "Observed restored application value and closed private value in the same reopened scope", "scenario": scenario,
                    "tags": ["storage:native-filesystem", "lifecycle:world-reopen"], "expected": item["expected"], "actual": item["observed"], "passed": True,
                    "expectedSource": f"independent:expected.json#/{index}/value", "actualReference": {"path": "execution.json", "pointer": f"/legs/1/observations/0/applicationFindings/{index}/observed"},
                    "evidence": ["expected.json", "reopen.comparison.json", "first.closed.readback.json", "reopen.closed.readback.json", run.legs[1]["observations"][0]["path"], "execution.json"]})
            if assertions:
                receipt["requirements"]["DEP-05"] = {"status": "pass", "assertions": assertions}
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as error:
        receipt["status"] = "blocked" if isinstance(error, (Blocked, FileNotFoundError)) else "failed"
        receipt["requirements"] = {}
        receipt["qualification"]["gaps"].append(str(error))
        if hasattr(error, "capture_failure"):
            receipt["captureFailure"] = error.capture_failure
            run.copy(error.capture_failure_path, "capture.failure.json")
    finally:
        if menu_plan is not None and receipt["menuReadiness"]["status"] != "matched_declared_plan":
            receipt["menuReadiness"]["status"] = "incomplete"
        cleanup_errors = run.cleanup()
        if cleanup_errors:
            receipt["status"] = "failed"
            receipt["requirements"] = {}
            receipt["qualification"]["gaps"].extend(cleanup_errors)
        for signum, handler in previous.items():
            signal.signal(signum, handler)
        receipt["durationSeconds"] = receipt.get("durationSeconds", max(0, time.monotonic() - deadline.monotonic))
        receipt["resources"] = {"runnerPeakRssKiB": resource.getrusage(resource.RUSAGE_SELF).ru_maxrss}
        if run.peak_rss:
            receipt["resources"]["observedClientPeakRssBytes"] = run.peak_rss
        receipt["deadlines"] = {"startedEpoch": deadline.epoch, "startedMonotonic": deadline.monotonic,
                                 "workSeconds": seconds, "cleanupSeconds": cleanup_seconds,
                                 "workEpoch": deadline.epoch + seconds, "cleanupEpoch": deadline.epoch + deadline.cleanup}
        receipt["artifacts"] = [{"path": name, "sha256": PROBE.digest(evidence / name)} for name in sorted(run.artifacts) if (evidence / name).is_file()]
        write_once(evidence / "receipt.json", receipt)
    return receipt


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--scenario", required=True, choices=SCENARIOS)
    parser.add_argument("--context", required=True, choices=["sp", "mp"])
    parser.add_argument("--subject-state", required=True)
    parser.add_argument("--inputs", required=True, type=Path)
    parser.add_argument("--expected", required=True, type=Path)
    parser.add_argument("--evidence", required=True)
    parser.add_argument("--seconds", type=float, default=600)
    parser.add_argument("--cleanup-seconds", type=float, default=30)
    parser.add_argument("--menu-readiness", type=Path, help="require a SHA-bound Load and saved-game Play plan for every initial journal")
    args = parser.parse_args()
    if sys.platform != "linux" or ctypes.CDLL(None, use_errno=True).prctl(36, 1, 0, 0, 0) != 0:
        parser.exit(2, "scenarios: Linux child-subreaper ownership is required\n")
    try:
        result = run_scenario(args.scenario, args.context, args.subject_state, expected=args.expected, inputs=args.inputs,
                              evidence=args.evidence, seconds=args.seconds, cleanup_seconds=args.cleanup_seconds, menu_plan=args.menu_readiness)
        print(json.dumps({"receipt": str(Path(args.evidence) / "receipt.json"), "status": result["status"], "qualificationComplete": False}))
        return 0 if result["status"] == "partial" else 2 if result["status"] == "blocked" else 1
    except (OSError, ValueError, KeyError, TypeError) as failure:
        parser.exit(1, "scenarios: " + str(failure) + "\n")


if __name__ == "__main__":
    sys.exit(main())
