#!/usr/bin/env python3
"""Build KnoxAtlas and run portable checks, plus optional installed-engine contracts."""

import argparse
import ast
from datetime import datetime, timezone
import hashlib
import json
import re
from pathlib import Path
import shutil
import subprocess
import sys
import zipfile


ROOT = Path(__file__).resolve().parents[1]
RUNTIME = ROOT / "Contents"


def input_hashes():
    paths = {path for path in RUNTIME.rglob("*") if path.is_file()}
    for directory in (ROOT / "tools", ROOT / "tests"):
        paths.update(path for path in directory.rglob("*") if path.suffix in {".py", ".lua", ".java", ".json", ".c", ".h", ".sh"})
    paths.update((ROOT / "docs").glob("*.md"))
    paths.update(ROOT / name for name in ("README.md", "CHANGELOG.md", "PRD.md", "preview.png", "LICENSE", "workshop.txt", "NOTICE.md", ".audit/decisions.tsv") if (ROOT / name).is_file())
    return {path.relative_to(ROOT).as_posix(): hashlib.sha256(path.read_bytes()).hexdigest()
            for path in sorted(paths)}


def check_package(archive):
    modules = list(RUNTIME.rglob("*.lua"))
    if not modules:
        raise ValueError("The release contains no Lua runtime")
    for path in modules:
        relative = path.relative_to(ROOT).as_posix()
        if "/media/lua/client/" not in relative:
            raise ValueError(f"Executable Lua outside the client runtime: {relative}")
        if not path.read_bytes().isascii():
            raise ValueError(f"Native Kahlua requires ASCII Lua source: {relative}")
    for directory in (ROOT / "tools", ROOT / "tests"):
        for path in directory.rglob("*.py"):
            ast.parse(path.read_text(encoding="utf-8"), filename=str(path), feature_version=(3, 10))
    with zipfile.ZipFile(archive) as package:
        bad = package.testzip()
        if bad:
            raise ValueError(f"Archive checksum failure: {bad}")
        names = package.namelist()
        expected = {"KnoxAtlas/" + path.relative_to(ROOT).as_posix()
                    for path in RUNTIME.rglob("*") if path.is_file()}
        if not expected.issubset(names):
            raise ValueError("The archive omits runtime files")
        for name in names:
            if not name.startswith("KnoxAtlas/") or ".." in Path(name).parts:
                raise ValueError(f"Unexpected archive member: {name}")
            if any(part in {"tests", "tools", ".local", ".git", "AtlasVerify", "KnoxAtlasProbe"}
                   for part in Path(name).parts):
                raise ValueError(f"Developer artifact in release: {name}")
        manifest = json.loads(archive.with_suffix(".manifest.json").read_text())
        if manifest["archiveSha256"] != hashlib.sha256(archive.read_bytes()).hexdigest():
            raise ValueError("The release manifest does not match the archive")
        for name, expected_hash in manifest["files"].items():
            if hashlib.sha256(package.read("KnoxAtlas/" + name)).hexdigest() != expected_hash:
                raise ValueError(f"The release manifest does not match {name}")
    return {"clientLuaModules": len(modules), "archiveSha256": manifest["archiveSha256"],
            "files": len(names)}


def version(command):
    result = subprocess.run(command, capture_output=True, text=True, timeout=15, check=False)
    return {"exitCode": result.returncode, "text": (result.stdout + result.stderr).strip()[:4096]}


def runtime_identity(lua, game):
    identity = {"python": sys.version, "lua": version([lua, "-v"])}
    if game:
        digest = hashlib.sha256()
        with (game / "projectzomboid.jar").open("rb") as archive:
            for block in iter(lambda: archive.read(1048576), b""):
                digest.update(block)
        native = {"jarSha256": digest.hexdigest(), "java": version([str(game / "jre64/bin/java"), "--version"]),
                  "javac": version([shutil.which("javac"), "--version"])}
        manifest = game.parents[2] / "appmanifest_108600.acf" if len(game.parents) > 2 else None
        if manifest and manifest.is_file():
            text = manifest.read_text(encoding="utf-8")
            match = re.search(r'"buildid"\s+"(\d+)"', text)
            if match:
                native["steamAppId"] = "108600"
                native["steamBuildId"] = match.group(1)
        identity["native"] = native
    return identity


def run_check(name, command, evidence, timeout):
    log = evidence / f"{name}.txt"
    print(f"RUN {name}", flush=True)
    with log.open("w", encoding="utf-8") as output:
        try:
            result = subprocess.run(command, cwd=ROOT, stdout=output,
                                    stderr=subprocess.STDOUT, timeout=timeout, check=False)
            status = "pass" if result.returncode == 0 else "fail"
            code = result.returncode
        except subprocess.TimeoutExpired:
            status, code = "timeout", None
        except OSError as failure:
            output.write(str(failure) + "\n")
            status, code = "fail", None
    print(f"{status.upper()} {name} ({log})", flush=True)
    for line in log.read_text(encoding="utf-8", errors="replace").splitlines()[-3:]:
        print("  " + line, flush=True)
    return {"name": name, "status": status, "exitCode": code, "log": str(log)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", type=Path,
                        help="installed game directory containing projectzomboid.jar and jre64/bin/java")
    parser.add_argument("--evidence", type=Path,
                        help="fresh output directory; default is an ignored .local/evidence/verify-* directory")
    parser.add_argument("--expected-jar-sha256", help="require one reviewed installed-engine identity")
    args = parser.parse_args()
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S%fZ")
    evidence = (args.evidence or ROOT / ".local/evidence" / f"verify-{stamp}").expanduser().resolve()
    if evidence.exists() and (not evidence.is_dir() or any(evidence.iterdir())):
        parser.error("--evidence must be a fresh or empty directory")
    lua = shutil.which("lua5.1")
    if not lua or not shutil.which("luac5.1"):
        parser.error("lua5.1 and luac5.1 are required; install Lua 5.1 before running verification")
    game = args.game.expanduser().resolve() if args.game else None
    if args.expected_jar_sha256 and (not game or not re.fullmatch(r"[0-9a-f]{64}", args.expected_jar_sha256)):
        parser.error("--expected-jar-sha256 requires --game and a lowercase SHA-256 digest")
    if game and (not (game / "projectzomboid.jar").is_file()
                 or not (game / "jre64/bin/java").is_file() or not shutil.which("javac")):
        parser.error("--game requires the installed game JAR, its Java runtime, and javac 25 or later")
    evidence.mkdir(parents=True, exist_ok=True)
    domain_checks = sorted((ROOT / "tests/domain").glob("*.lua"))
    native_checks = sorted((ROOT / "tests/native").glob("*-contract.lua"))
    report = {"schema": 1, "startedUtc": stamp, "checks": [],
              "nativeEngine": "requested" if game else "not_run",
              "liveGame": "not_run", "evidence": str(evidence), "inputs": input_hashes(),
              "runtime": runtime_identity(lua, game)}
    if args.expected_jar_sha256 and report["runtime"]["native"]["jarSha256"] != args.expected_jar_sha256:
        parser.error("Installed engine identity does not match --expected-jar-sha256")
    report_path = evidence / "report.json"
    archive = evidence / "KnoxAtlas.zip"
    report["checks"].append(run_check("build", [sys.executable, str(ROOT / "tools/build.py"),
                                                "--output", str(archive)], evidence, 60))
    if report["checks"][-1]["status"] == "pass":
        try:
            report["package"] = check_package(archive)
            report["checks"].append({"name": "package-contract", "status": "pass"})
            print("PASS package-contract", flush=True)
        except (OSError, ValueError, KeyError, zipfile.BadZipFile, SyntaxError) as failure:
            report["checks"].append({"name": "package-contract", "status": "fail", "error": str(failure)})
            print(f"FAIL package-contract: {failure}", flush=True)
    if all(check["status"] == "pass" for check in report["checks"]):
        checks = [("launcher-safety", [sys.executable, str(ROOT / "tests/check.py")], 120),
                  ("external-root-ownership", [sys.executable, str(ROOT / "tests/external_roots.py")], 120),
                  ("finite-scenario-controls", [sys.executable, str(ROOT / "tests/live/check_scenarios.py")], 180),
                  ("completion-register", [sys.executable, str(ROOT / "tools/completion.py"),
                    "--package", str(archive), "--output", str(evidence / "completion.json")], 30),
                  ("completion-guard", [sys.executable, str(ROOT / "tests/completion.py")], 120)]
        checks.append(("native-global-guard", [sys.executable, str(ROOT / "tests/native_compatibility.py")], 30))
        checks.append(("controller-overlay-guards", [sys.executable, "-B", str(ROOT / "tests/live/check_vm_overlay.py")], 30))
        checks.append(("community-source-adapter", [sys.executable, str(ROOT / "tests/domain/community_sources.py")], 120))
        settings_command = [sys.executable, str(ROOT / "tests/acceptance/settings.py"),
                            "--evidence", str(evidence / "settings-facets")]
        if game:
            settings_command.extend(["--game", str(game), "--expected-jar-sha256",
                                     report["runtime"]["native"]["jarSha256"]])
        checks.append(("settings-facets", settings_command, 600 if game else 180))
        checks.extend(("domain-" + path.stem, [lua, str(path)], 120)
                      for path in domain_checks)
        checks.append(("regex-oracle", [sys.executable, str(ROOT / "tests/domain/regex_oracle.py")], 180))
        checks.append(("exploration-oracle", [sys.executable, str(ROOT / "tests/domain/exploration_oracle.py")], 90))
        checks.append(("vanilla-exporter", [sys.executable, str(ROOT / "tests/domain/vanilla_sources.py")]
                       + (["--game", str(game)] if game else []), 120))
        for name, command, timeout in checks:
            report["checks"].append(run_check(name, command, evidence, timeout))
        if game:
            for name in ("native-distance", "native-map-motion", "native-ui-sound", "native-guidance-wheel"):
                report["checks"].append(run_check(name, [sys.executable,
                    str(ROOT / "tests/native" / (name + ".py")), "--game", str(game),
                    "--evidence", str(evidence / name)], evidence, 240))
            native = list(native_checks)
            native.extend(domain_checks)
            native = [path for path in native if path.name != "catalog_relations.lua"]
            command = [sys.executable, str(ROOT / "tests/native/run.py"), "--game", str(game),
                       "--evidence", str(evidence / "native"), "--timeout", "600", "--heap", "1g", *map(str, native)]
            command[2:2] = ["--expected-jar-sha256", report["runtime"]["native"]["jarSha256"]]
            report["checks"].append(run_check("native-engine", command, evidence, 3600))
            report["nativeEngine"] = report["checks"][-1]["status"]
            report["checks"].append(run_check("builtin-compiler-bounds", [sys.executable,
                str(ROOT / "tests/native/builtin-snapshots.py"), "--game", str(game),
                "--evidence", str(evidence / "builtin-compiler-bounds"), "--bounds-only"], evidence, 300))
            report["checks"].append(run_check("native-workshop-package", [sys.executable,
                str(ROOT / "tests/native/workshop-package.py"), "--game", str(game), "--archive", str(archive),
                "--evidence", str(evidence / "native-workshop-package")], evidence, 180))
            report["checks"].append(run_check("native-road-zones", [sys.executable,
                str(ROOT / "tests/native/native-zones.py"), "--game", str(game),
                "--expected-jar-sha256", report["runtime"]["native"]["jarSha256"],
                "--evidence", str(evidence / "native-road-zones")], evidence, 180))
            report["checks"].append(run_check("native-route-association", [sys.executable,
                str(ROOT / "tests/native/native-zones.py"), "--game", str(game),
                "--expected-jar-sha256", report["runtime"]["native"]["jarSha256"],
                "--check", str(ROOT / "tests/native/native-route-association.lua"),
                "--evidence", str(evidence / "native-route-association")], evidence, 180))
            report["checks"].append(run_check("native-road-exploration", [sys.executable,
                str(ROOT / "tests/native/native-exploration.py"), "--game", str(game),
                "--evidence", str(evidence / "native-road-exploration")], evidence, 120))
            report["checks"].append(run_check("native-exploration-oracle", [sys.executable,
                str(ROOT / "tests/domain/exploration_oracle.py"), "--game", str(game),
                "--evidence", str(evidence / "native-exploration-oracle")], evidence, 300))
            report["checks"].append(run_check("native-private-storage", [sys.executable,
                str(ROOT / "tests/native/storage-physical.py"), "--game", str(game),
                "--expected-jar-sha256", report["runtime"]["native"]["jarSha256"],
                "--evidence", str(evidence / "native-private-storage")], evidence, 180))
            report["checks"].append(run_check("native-vehicle-observation", [sys.executable,
                str(ROOT / "tests/native/native-vehicle.py"), "--game", str(game),
                "--expected-jar-sha256", report["runtime"]["native"]["jarSha256"],
                "--evidence", str(evidence / "native-vehicle-observation")], evidence, 180))
            report["checks"].append(run_check("native-container-continuity", [sys.executable,
                str(ROOT / "tests/native/native-containers.py"), "--game", str(game),
                "--expected-jar-sha256", report["runtime"]["native"]["jarSha256"],
                "--evidence", str(evidence / "native-container-continuity")], evidence, 180))
            for name in ("native-revisit-lineage", "native-mobile", "native-lifecycle"):
                report["checks"].append(run_check(name, [sys.executable,
                    str(ROOT / "tests/native" / (name + ".py")), "--game", str(game),
                    "--expected-jar-sha256", report["runtime"]["native"]["jarSha256"],
                    "--evidence", str(evidence / name)], evidence, 180))
            report["checks"].append(run_check("native-cache-lifecycle", [sys.executable,
                str(ROOT / "tests/native/native-lifecycle.py"), "--game", str(game),
                "--expected-jar-sha256", report["runtime"]["native"]["jarSha256"],
                "--consumer", str(ROOT / "tests/native/native-cache-lifecycle-consumer.lua"),
                "--evidence", str(evidence / "native-cache-lifecycle")], evidence, 180))
            report["checks"].append(run_check("native-road-derivation", [sys.executable,
                str(ROOT / "tests/native/native-road-derivation.py"), "--runtime", str(game),
                "--output", str(evidence / "native-road-derivation.log"),
                "--repetitions", "1"], evidence, 660))
            stable = runtime_identity(lua, game)["native"] == report["runtime"]["native"]
            report["checks"].append({"name": "native-runtime-stability", "status": "pass" if stable else "fail"})
    current_inputs = input_hashes()
    changed = sorted(name for name in report["inputs"].keys() | current_inputs.keys()
                     if report["inputs"].get(name) != current_inputs.get(name))
    report["checks"].append({"name": "source-stability", "status": "fail" if changed else "pass",
                             "changedFiles": changed})
    print("FAIL source-stability: " + ", ".join(changed) if changed else "PASS source-stability")
    report["status"] = "pass" if all(check["status"] == "pass" for check in report["checks"]) else "fail"
    report_path.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    print(f"{report['status'].upper()} verification report: {report_path}")
    print("Native engine contracts do not launch the game or prove live gameplay and release qualification.")
    return 0 if report["status"] == "pass" else 1


if __name__ == "__main__":
    raise SystemExit(main())
