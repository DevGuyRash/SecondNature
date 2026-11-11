#!/usr/bin/env python3
"""Run the passive-road proof against native metadata and an immutable V4 oracle."""

import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]
JAR_HASH = "3c4a7c5f149d784758c6fb5f8fa85f3a21d572e38bc081400e89035f8120d287"
V4_ORACLES = {"RoadZones.lua": "a5fdbaa9d094d02c54ad3980cbd96c23d8b80730e419bf713160d89b17d0d744", "Routing.lua": "89188dde4db0ebcb741384de32ab18821e099109b08a5c8297430c5b408b2b3b"}
CODEC_HASH = "e86592a3352c070ec134fb210c0b9dae53d80596c11636de609355d84ea9d67a"
ORACLES = ROOT / "tests/fixtures/native-road-oracles"
DEFAULT_SCRIPTS = [ROOT / "tests/native" / name for name in (
    "native-road-derivation.lua", "native-road-source-events.lua", "native-road-refresh-consumer.lua",
    "native-road-modified-derivation.lua", "native-road-codec-boundaries.lua")]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runtime", type=Path, required=True)
    parser.add_argument("--reference-root", type=Path, default=ORACLES,
                        help="directory containing the three frozen first-party Lua oracles")
    parser.add_argument("--reference-manifest", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--script", type=Path, action="append")
    parser.add_argument("--codec-baseline", type=Path,
                        help="optional replacement path with the same frozen codec hash")
    parser.add_argument("--repetitions", type=int, choices=(1, 5), default=5)
    args = parser.parse_args()
    scripts = args.script or DEFAULT_SCRIPTS
    runtime = args.runtime.resolve()
    jar = runtime / "projectzomboid.jar"
    required = (jar, runtime / "jre64/bin/java", runtime / "natives/libPZClipper64.so",
                runtime / "media/maps/Muldraugh, KY/streets.xml")
    missing = [str(path) for path in required if not path.is_file()]
    if missing or not shutil.which("javac"):
        parser.error("Native road proof requires a Linux 42.22.2 installation and JDK 25 or later. "
                     + ("Missing files: " + ", ".join(missing) if missing else "javac is unavailable"))
    if hashlib.sha256(jar.read_bytes()).hexdigest() != JAR_HASH:
        parser.error("Native road verification requires the reviewed 42.22.2 JAR " + JAR_HASH)
    reference = args.reference_root.resolve()
    manifest_path = args.reference_manifest or reference / "manifest.json"
    codec = (args.codec_baseline or reference / "NativeRoadCodec.lua").resolve()
    if not manifest_path.is_file() or any(not path.is_file() for path in [codec, *scripts]):
        parser.error("Native road proof requires the committed oracle manifest, codec, and selected Lua scripts")
    manifest = json.loads(manifest_path.read_text())
    files = manifest.get("files", {})
    for name, expected in {**V4_ORACLES, "NativeRoadCodec.lua": CODEC_HASH}.items():
        path = codec if name == "NativeRoadCodec.lua" else reference / name
        if not path.is_file() or files.get(name) != expected or hashlib.sha256(path.read_bytes()).hexdigest() != expected:
            parser.error(f"Frozen first-party oracle is missing or changed: {name}")
    output = args.output.resolve()
    if output.exists() or output.with_suffix(output.suffix + ".json").exists():
        parser.error("--output and its JSON sidecar must be fresh paths")
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="knoxatlas-road-proof-") as directory:
        temporary = Path(directory)
        subprocess.run(["javac", "--release", "25", "-cp", str(jar), "-d", str(temporary), str(ROOT / "tests/native/NativeRoadVerifierProbe.java")], check=True, timeout=30)
        script = scripts[0].resolve()
        if len(scripts) > 1 or args.repetitions != 5:
            script = temporary / "suite.lua"
            script.write_text("probeRepetitions=" + str(args.repetitions) + ";\n" + ";\n".join("(function()\n" + path.read_text() + "\nend)()" for path in scripts))
        command = [str(runtime / "jre64/bin/java"), "--enable-native-access=ALL-UNNAMED", "-Xmx768m", f"-Duser.home={temporary / 'home'}", "-cp", f"{temporary}:{jar}", "NativeRoadVerifierProbe", str(ROOT / "Contents/mods/KnoxAtlas/42/media/lua/client"), str(script), str(runtime), str(reference / "RoadZones.lua"), str(reference / "Routing.lua"), str(codec)]
        runtime_files = {path.relative_to(ROOT).as_posix(): hashlib.sha256(path.read_bytes()).hexdigest() for path in sorted((ROOT / "Contents").rglob("*")) if path.is_file()}
        script_hashes = {path.name: hashlib.sha256(path.read_bytes()).hexdigest() for path in scripts}
        probe_hash = hashlib.sha256((ROOT / "tests/native/NativeRoadVerifierProbe.java").read_bytes()).hexdigest()
        started = time.monotonic()
        try:
            result = subprocess.run(command, cwd=runtime, capture_output=True, text=True, timeout=600)
        except subprocess.TimeoutExpired as failure:
            partial = failure.stdout or b""
            if isinstance(partial, bytes):
                partial = partial.decode("utf-8", errors="replace")
            output.write_text(partial + "\nNative road proof exceeded its 600-second bound.\n")
            raise
        text = result.stdout + result.stderr
        output.write_text(text)
        runtime_stable = hashlib.sha256(jar.read_bytes()).hexdigest() == JAR_HASH
        evidence = {"scope": "isolated native metadata replay; admission and actual game qualification remain disabled", "runtimeJarSha256": JAR_HASH, "runtimeStable": runtime_stable, "referenceSha256": {**V4_ORACLES, "NativeRoadCodec.lua": CODEC_HASH}, "referenceManifestSha256": hashlib.sha256(manifest_path.read_bytes()).hexdigest(), "scripts": script_hashes, "probeSha256": probe_hash, "javaRelease": 25, "maximumHeapMiB": 768, "repetitions": args.repetitions, "exitStatus": result.returncode, "processDurationSeconds": time.monotonic() - started, "runtimeFiles": runtime_files}
        output.with_suffix(output.suffix + ".json").write_text(json.dumps(evidence, indent=2, sort_keys=True) + "\n")
        print(text, end="")
        if result.returncode:
            raise SystemExit(result.returncode)
        if not runtime_stable:
            raise SystemExit("Installed engine changed during native road verification")


if __name__ == "__main__":
    main()
