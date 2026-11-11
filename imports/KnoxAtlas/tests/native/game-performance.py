#!/usr/bin/env python3
"""Build, calibrate, and summarize a bounded, test-only native game-loop observer."""

import argparse
import csv
import hashlib
import json
import math
import os
from pathlib import Path
import re
import secrets
import statistics
import subprocess
import time
import zipfile

ROOT = Path(__file__).resolve().parents[2]
SOURCE = Path(__file__).resolve().parent
STATE = Path.home() / ".local/state/app-verification/KnoxAtlas"
JAR_SHA = "3c4a7c5f149d784758c6fb5f8fa85f3a21d572e38bc081400e89035f8120d287"
MAIN = "zombie.gameStates.MainScreenState"
BINDING_KEYS = ["subject", "runtime", "cache", "agentSha256", "frames", "seconds", "workload"]


def digest(path):
    value = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            value.update(block)
    return value.hexdigest()


def write_json(path, value):
    with path.open("x", encoding="utf-8") as stream:
        json.dump(value, stream, indent=2)
        stream.write("\n")


def run_binding(run):
    value = {key: run[key] for key in BINDING_KEYS}
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode()).hexdigest()


def owned_path(path):
    result = path.expanduser().resolve()
    if result == STATE.resolve() or not result.is_relative_to(STATE.resolve()):
        raise ValueError("Evidence and caches must be disposable children of " + str(STATE))
    return result


def fresh(path):
    result = owned_path(path)
    result.mkdir(parents=True, exist_ok=True)
    if any(result.iterdir()):
        raise ValueError("A fresh empty evidence directory is required")
    result.chmod(0o700)
    return result


def runtime_path(path):
    runtime = path.expanduser().resolve()
    if digest(runtime / "projectzomboid.jar") != JAR_SHA:
        raise ValueError("Only the reviewed Linux 42.22.2 game JAR is accepted")
    if not (runtime / "jre64/bin/java").is_file():
        raise ValueError("The runtime's own Java executable is required")
    return runtime


def execute(command, output, cwd=None):
    environment = {key: value for key, value in os.environ.items() if key not in {
        "JAVA_TOOL_OPTIONS", "JDK_JAVA_OPTIONS", "_JAVA_OPTIONS", "JAVA_OPTS", "CLASSPATH", "LD_PRELOAD"
    }}
    with output.open("x", encoding="utf-8") as stream:
        result = subprocess.run(command, cwd=cwd, env=environment, stdout=stream,
                                stderr=subprocess.STDOUT, timeout=120, check=False)
    if result.returncode:
        raise ValueError("Command failed; inspect " + str(output))


def build(args):
    runtime = runtime_path(args.runtime)
    output = fresh(args.output)
    classes = output / "classes"
    classes.mkdir()
    sources = [SOURCE / "GamePerformanceObserver.java", SOURCE / "GamePerformanceObserverFixture.java"]
    source_hashes = {str(path.relative_to(ROOT)): digest(path) for path in [*sources, Path(__file__).resolve()]}
    execute(["javac", "--release", "25", "-d", str(classes), *map(str, sources)], output / "compile.log")
    agent = output / "game-performance-observer.jar"
    with zipfile.ZipFile(agent, "x", compression=zipfile.ZIP_DEFLATED) as archive:
        archive.writestr("META-INF/MANIFEST.MF", "Manifest-Version: 1.0\nPremain-Class: GamePerformanceObserver\n\n")
        for path in sorted(classes.glob("GamePerformanceObserver*.class")):
            if path.name != "GamePerformanceObserverFixture.class":
                archive.write(path, path.name)
    java = str(runtime / "jre64/bin/java")
    execute([java, "-cp", str(classes) + os.pathsep + str(runtime / "projectzomboid.jar"),
             "GamePerformanceObserver", "verify-native", str(runtime / "projectzomboid.jar")], output / "native-transform.log")
    runs = []
    for index in range(5):
        log = output / f"calibration-{index}.log"
        capture = output / f"calibration-{index}-capture"
        capture.mkdir()
        execute([java, "-cp", str(classes), "GamePerformanceObserver", "calibrate",
                 str(classes / "GamePerformanceObserverFixture.class"), str(capture)], log)
        records = [json.loads(line) for line in log.read_text().splitlines() if line.startswith("{")]
        if len(records) != 1 or not records[0]["syntheticChecksPassed"]:
            raise ValueError("Calibration did not complete")
        runs.append(records[0])
    if any(digest(ROOT / path) != value for path, value in source_hashes.items()):
        raise ValueError("Observer sources changed during build")
    result = {"schemaVersion": 1, "agent": str(agent), "agentSha256": digest(agent), "sourceHashes": source_hashes,
              "runtime": str(runtime), "gameJarSha256": JAR_SHA, "cpuCount": os.cpu_count(), "loadAverage": os.getloadavg(),
              "nativeTransform": json.loads((output / "native-transform.log").read_text().splitlines()[-1]),
              "calibrationRuns": runs, "qualifiesGamePerformance": False,
              "limitations": ["Synthetic clock calibration is not native gameplay", "CPU clock precision does not establish accuracy",
                              "Game-loop intervals are not GPU presentation intervals", "Individual Atlas jobs are not measured"]}
    write_json(output / "build.json", result)
    print(json.dumps({"build": str(output / "build.json"), "calibrationRuns": len(runs), "qualifiesGamePerformance": False}))


def prepare(args):
    runtime = runtime_path(args.runtime)
    cache = owned_path(args.cache)
    if not cache.is_dir():
        raise ValueError("The owned cache must already exist")
    build_manifest = json.loads(args.build.read_text())
    agent = owned_path(Path(build_manifest["agent"]))
    if digest(agent) != build_manifest["agentSha256"] or runtime != Path(build_manifest["runtime"]):
        raise ValueError("Agent or runtime changed after calibration")
    if not 1 <= args.frames <= 180_000 or not 1 <= args.seconds <= 3600:
        raise ValueError("Bounds exceed 180000 frames or 3600 seconds")
    default = cache / "mods/default.txt"
    mods = re.findall(r"\bmod\s*=\s*([^,\n}]+)", default.read_text() if default.exists() else "")
    mods = [mod.strip() for mod in mods]
    if mods != (["KnoxAtlas"] if args.subject == "atlas" else []):
        raise ValueError("Expected only KnoxAtlas or an empty baseline mod selection")
    output = fresh(args.output)
    capture = output / "capture"
    capture.mkdir()
    run_id = secrets.token_hex(16)
    workload = json.loads(args.workload.read_text()) if args.workload else None
    binding = run_binding({"subject": args.subject, "runtime": str(runtime), "cache": str(cache), "agentSha256": digest(agent),
                           "frames": args.frames, "seconds": args.seconds, "workload": workload})
    properties = {"runtime": str(runtime), "cache": str(cache), "output": str(capture), "agentSha256": digest(agent),
                  "runId": run_id, "subject": args.subject, "runBindingSha256": binding,
                  "frames": str(args.frames), "seconds": str(args.seconds)}
    config = output / "observer.properties"
    for value in properties.values():
        if not value.isascii() or any(character in value for character in "\n\r\\"):
            raise ValueError("Observer properties require ASCII paths without escapes")
    config.write_text("".join(key + "=" + value + "\n" for key, value in properties.items()), encoding="ascii")
    manifest = {"schemaVersion": 1, "subject": args.subject, "runtime": str(runtime), "cache": str(cache), "runId": run_id,
                "configuration": str(config), "configurationSha256": digest(config),
                "runBindingSha256": binding,
                "gameJarSha256": JAR_SHA, "agentSha256": digest(agent), "buildManifest": str(args.build.resolve()),
                "frames": args.frames, "seconds": args.seconds, "defaultModIds": mods,
                "capture": str(capture), "javaArgument": "-javaagent:" + str(agent) + "=" + str(config),
                "preparationOnly": True, "gameStarted": False,
                "workload": workload}
    write_json(output / "run.json", manifest)
    print(json.dumps(manifest))


def quantiles(values):
    ordered = sorted(values)
    return {name: ordered[max(0, math.ceil(fraction * len(ordered)) - 1)] for name, fraction in
            [("p50", .5), ("p95", .95), ("p99", .99), ("p99.9", .999)]} if ordered else None


def monitor(args):
    runtime = runtime_path(args.runtime)
    cache = owned_path(args.cache)
    output = owned_path(args.output)
    if output.exists() or not 1 <= args.seconds <= 3600 or args.pid <= 0:
        raise ValueError("Resource output must be fresh and duration bounded to 3600 seconds")
    process = Path("/proc") / str(args.pid)
    arguments = [value.decode() for value in (process / "cmdline").read_bytes().split(b"\0") if value]
    if (Path(os.readlink(process / "cwd")).resolve() != runtime
            or Path(os.readlink(process / "exe")).resolve() != (runtime / "jre64/bin/java").resolve()
            or MAIN not in arguments or "-cachedir=" + str(cache) not in arguments
            or sum(value.startswith("-cachedir=") for value in arguments) != 1):
        raise ValueError("Resource monitor refuses a process outside the exact owned client")
    first_stat = (process / "stat").read_text().rsplit(")", 1)[1].split()
    start_ticks = first_stat[19]
    start = time.monotonic()
    rows = []
    reason = "deadline"
    for _ in range(args.seconds):
        try:
            fields = (process / "stat").read_text().rsplit(")", 1)[1].split()
            if fields[19] != start_ticks:
                raise ValueError("Resource PID identity changed")
            if fields[0] == "Z":
                reason = "process-exited"
                break
            status = (process / "status").read_text()
            memory = {key: int(value) * 1024 for key, value in re.findall(r"^(VmRSS|VmHWM|VmSwap):\s+(\d+) kB$", status, re.M)}
            io = {key: int(value) for key, value in re.findall(r"^(read_bytes|write_bytes):\s+(\d+)$", (process / "io").read_text(), re.M)}
            rows.append({"elapsedSeconds": time.monotonic() - start, "processCpuTicks": int(fields[11]) + int(fields[12]),
                         "threads": int(fields[17]), **memory, **io})
        except FileNotFoundError:
            reason = "process-exited"
            break
        time.sleep(1)
    result = {"schemaVersion": 1, "pid": args.pid, "startTicks": start_ticks, "cache": str(cache), "runtime": str(runtime),
              "gameJarSha256": JAR_SHA, "osTicksPerSecond": os.sysconf("SC_CLK_TCK"), "stopReason": reason,
              "observedSeconds": time.monotonic() - start, "samples": rows,
              "peakResidentBytes": max((row.get("VmHWM", 0) for row in rows), default=None),
              "peakScope": "Kernel process-lifetime RSS high-water mark, not Atlas-only retained memory",
              "gpuMemoryMeasured": False, "diskFootprintMeasured": False}
    write_json(output, result)
    print(json.dumps({"resources": str(output), "samples": len(rows), "stopReason": reason}))


def summarize(args):
    run = json.loads(args.run.read_text())
    capture = owned_path(Path(run["capture"]))
    result = json.loads((capture / "summary.json").read_text())
    if (any(result[key] != run[key] for key in ["runId", "subject", "agentSha256", "configurationSha256", "runBindingSha256"])
            or run_binding(run) != run["runBindingSha256"]
            or digest(owned_path(Path(run["configuration"]))) != run["configurationSha256"]
            or digest(capture / "frames.csv") != result["framesSha256"]):
        raise ValueError("Capture does not match this prepared run, subject, agent, configuration, or frame data")
    limit = run["frames"]
    if not isinstance(limit, int) or not 1 <= limit <= 180_000:
        raise ValueError("Invalid capture bound")
    with (capture / "frames.csv").open(newline="") as stream:
        reader = csv.DictReader(stream)
        if reader.fieldnames != ["start_ns", "interval_ns", "wall_ns", "cpu_ns", "allocated_bytes", "escaped_exception"]:
            raise ValueError("Unknown observer CSV format")
        rows = []
        count = 0
        previous = -1
        exceptions = 0
        first_start = None
        final_end = None
        for row in reader:
            values = {key: int(value) for key, value in row.items()}
            if (values["start_ns"] <= previous or any(values[key] < 0 for key in ["wall_ns", "cpu_ns", "allocated_bytes"])
                    or values["escaped_exception"] not in (0, 1) or values["interval_ns"] < (-1 if count == 0 else 0)):
                raise ValueError("Invalid observer sample")
            previous = values["start_ns"]
            if first_start is None:
                first_start = values["start_ns"]
            final_end = values["start_ns"] + values["wall_ns"]
            count += 1
            if count > limit:
                raise ValueError("Capture exceeds its declared bound")
            exceptions += values["escaped_exception"]
            if args.after <= values["start_ns"] / 1e9 < args.before and final_end <= args.before * 1e9:
                rows.append(values)
    if (count != result["frames"] or count > run["frames"] or result["observerFailures"] or result["incompleteFrame"]
            or not result["transformed"] or result["gameJarSha256"] != JAR_SHA or exceptions):
        raise ValueError("Observer failure, incomplete capture, or escaped game-loop exception")
    if not rows:
        raise ValueError("No frames in the declared workload window")
    if math.isfinite(args.before) and (first_start > args.after * 1e9 or final_end < args.before * 1e9):
        raise ValueError("Requested workload window is not completely covered by captured frames")
    intervals = [row["interval_ns"] / 1e6 for row in rows
                 if row["interval_ns"] >= 0 and row["start_ns"] - row["interval_ns"] >= args.after * 1e9]
    report = {"schemaVersion": 1, "run": str(args.run.resolve()), "subject": run["subject"],
              "agentSha256": run["agentSha256"], "gameJarSha256": JAR_SHA, "workload": run["workload"], "runId": run["runId"],
              "originEpochMillis": result["originEpochMillis"],
              "windowSeconds": [args.after, args.before if math.isfinite(args.before) else None],
              "sampleCount": len(rows), "totalCapturedFrames": count, "errors": exceptions + result["observerFailures"],
              "capturedBoundsSeconds": [first_start / 1e9, final_end / 1e9],
              "gameLoopIntervalMs": quantiles(intervals), "intervalSampleCount": len(intervals),
              "gameLoopWorkWallMs": quantiles([row["wall_ns"] / 1e6 for row in rows]),
              "gameLoopThreadCpuMs": quantiles([row["cpu_ns"] / 1e6 for row in rows]),
              "gameLoopAllocatedBytes": quantiles([row["allocated_bytes"] for row in rows]),
              "totalWindowAllocatedBytes": sum(row["allocated_bytes"] for row in rows),
              "maxGameLoopThreadCpuMs": max(row["cpu_ns"] for row in rows) / 1e6,
              "shutdownResources": result, "individualAtlasJobsMeasured": False,
              "errorScope": "Observer errors and exceptions escaping frameStep only; retained game logs and independent work counts are required",
              "gpuPresentationMeasured": False, "qualifiesEntirePrdPerformance": False}
    write_json(args.output, report)
    print(json.dumps({"report": str(args.output.resolve()), "samples": len(rows), "qualifiesEntirePrdPerformance": False}))


def compare(args):
    pairs = json.loads(args.pairs.read_text())
    if len(pairs) < 5:
        raise ValueError("At least five interleaved baseline/Atlas pairs are required")
    deltas = []
    identity = None
    seen_runs = set()
    last_pair_origin = -1
    for pair in pairs:
        baseline, atlas = [json.loads(Path(pair[key]).read_text()) for key in ["baseline", "atlas"]]
        if baseline["subject"] != "baseline" or atlas["subject"] != "atlas":
            raise ValueError("Pair subjects are reversed")
        origins = []
        for run in [baseline, atlas]:
            if run["runId"] in seen_runs:
                raise ValueError("Each comparison run must have a distinct prepared capture")
            seen_runs.add(run["runId"])
            origins.append(run["originEpochMillis"])
            after, before = run["windowSeconds"]
            if before is None or not 0 <= after < before:
                raise ValueError("Comparison requires an explicit finite workload window")
            current = [run[key] for key in ["agentSha256", "gameJarSha256", "workload"]] + [before - after]
            if run["workload"] is None or run["errors"] or run["sampleCount"] < 1000:
                raise ValueError("Missing declared workload, errors, or insufficient tail samples")
            if identity is None:
                identity = current
            if current != identity:
                raise ValueError("Observer, runtime, workload, or window differs between runs")
        if min(origins) <= last_pair_origin or origins[0] == origins[1]:
            raise ValueError("Comparison pairs must be distinct and ordered chronologically")
        last_pair_origin = max(origins)
        deltas.append({stat: atlas["gameLoopThreadCpuMs"][stat] - baseline["gameLoopThreadCpuMs"][stat]
                       for stat in ["p50", "p95", "p99", "p99.9"]})
    result = {"schemaVersion": 1, "pairCount": len(pairs), "pairedCpuQuantileDifferenceMs": {
        stat: {"median": statistics.median(row[stat] for row in deltas),
               "minimum": min(row[stat] for row in deltas), "maximum": max(row[stat] for row in deltas)}
        for stat in deltas[0]}, "rawPairCpuQuantileDifferencesMs": deltas,
        "interpretation": "Differences of matched run quantiles, not per-frame Atlas hook durations or causal attribution",
        "qualifiesEntirePrdPerformance": False,
        "remainingEvidence": ["Verify real workload equivalence and interleaving from action logs",
                              "Profile a separate run to identify the limiting resource", "Measure worst indivisible Atlas jobs",
                              "Measure GPU presentation separately if claimed", "Resource peaks and soak require their own evidence"]}
    write_json(args.output, result)
    print(json.dumps(result))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    build_parser = commands.add_parser("build")
    build_parser.add_argument("--runtime", type=Path, required=True)
    build_parser.add_argument("--output", type=Path, required=True)
    prepare_parser = commands.add_parser("prepare")
    prepare_parser.add_argument("--runtime", type=Path, required=True)
    prepare_parser.add_argument("--cache", type=Path, required=True)
    prepare_parser.add_argument("--build", type=Path, required=True)
    prepare_parser.add_argument("--output", type=Path, required=True)
    prepare_parser.add_argument("--subject", choices=["baseline", "atlas"], required=True)
    prepare_parser.add_argument("--workload", type=Path)
    prepare_parser.add_argument("--frames", type=int, default=120_000)
    prepare_parser.add_argument("--seconds", type=int, default=1800)
    summary_parser = commands.add_parser("summarize")
    summary_parser.add_argument("--run", type=Path, required=True)
    summary_parser.add_argument("--after", type=float, default=0)
    summary_parser.add_argument("--before", type=float, default=math.inf)
    summary_parser.add_argument("--output", type=Path, required=True)
    comparison_parser = commands.add_parser("compare")
    comparison_parser.add_argument("--pairs", type=Path, required=True)
    comparison_parser.add_argument("--output", type=Path, required=True)
    monitor_parser = commands.add_parser("monitor")
    monitor_parser.add_argument("--runtime", type=Path, required=True)
    monitor_parser.add_argument("--cache", type=Path, required=True)
    monitor_parser.add_argument("--pid", type=int, required=True)
    monitor_parser.add_argument("--seconds", type=int, default=1800)
    monitor_parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    try:
        {"build": build, "prepare": prepare, "summarize": summarize, "compare": compare, "monitor": monitor}[args.command](args)
    except (ValueError, OSError, subprocess.SubprocessError) as failure:
        parser.exit(1, str(failure) + "\n")


if __name__ == "__main__":
    main()
