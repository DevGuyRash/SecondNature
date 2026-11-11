#!/usr/bin/env python3
"""Independently decode private Atlas storage and compare explicit semantic values."""

import argparse
import hashlib
import importlib.util
import json
import math
from pathlib import Path
import re
import zlib

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("atlas_readback_probe", ROOT / "tools/probe.py")
PROBE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PROBE)
LIMITS = {"payload_bytes": 67108864, "segment_bytes": 65536, "segments": 1024, "manifest_bytes": 1048576}
NAME = re.compile(r"([a-z][a-z0-9_-]{0,47})\.([ab])\.json\Z")


def digest(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False, allow_nan=False).encode()).hexdigest()


def bounded_read(path, maximum):
    if any(item.is_symlink() for item in (path, *path.parents)):
        raise ValueError("storage path traverses a symbolic link")
    with path.open("rb") as stream:
        data = stream.read(maximum + 1)
    if len(data) > maximum:
        raise ValueError("storage file exceeds its format byte limit")
    return data


def decode(data):
    def constant(value):
        raise ValueError("non-finite JSON number: " + value)
    def number(value):
        parsed = float(value)
        if not math.isfinite(parsed):
            raise ValueError("non-finite JSON number")
        return parsed
    def pairs(items):
        result = {}
        for key, value in items:
            if key in result:
                raise ValueError("duplicate JSON key")
            result[key] = value
        return result
    return json.loads(data, parse_constant=constant, parse_float=number, object_pairs_hook=pairs)


def integer(value, minimum, maximum):
    return type(value) is int and minimum <= value <= maximum


def read_store(cache, strict=False):
    lua = Path(cache) / "Lua"
    result = {"checksumAlgorithm": "Adler-32", "formatLimits": LIMITS, "manifests": [], "latest": {}, "errors": []}
    selected = {}
    for path in sorted((lua / "KnoxAtlas/private").glob("*/*.json")):
        match = NAME.fullmatch(path.name)
        if not match:
            result["errors"].append({"path": str(path), "error": "invalid private manifest filename"})
            continue
        kind, slot = match.groups()
        try:
            before = bounded_read(path, LIMITS["manifest_bytes"])
            envelope = decode(before)
            if not isinstance(envelope, dict) or envelope.get("format") != "knoxatlas-store" or not integer(envelope.get("formatVersion"), 1, 1) or envelope.get("kind") != kind or not integer(envelope.get("generation"), 1, 9007199254740000):
                raise ValueError("unsupported storage envelope identity or version")
            scope = envelope["scope"]
            if not isinstance(scope, str) or not isinstance(decode(scope), dict):
                raise ValueError("scope must be its encoded identity object")
            scope_bytes = scope.encode()
            if path.parent.name != f"{zlib.adler32(scope_bytes):08x}-{len(scope_bytes)}":
                raise ValueError("manifest scope does not match its directory")
            record = {"path": str(path), "scopeSha256": digest(scope), "kind": kind, "slot": slot, "generation": envelope["generation"],
                      "manifestSha256": hashlib.sha256(before).hexdigest(), "deleted": envelope.get("deleted") is True, "segments": []}
            payload = None
            if not record["deleted"]:
                if "encoding" in envelope:
                    raise ValueError("unsupported private storage encoding")
                if not integer(envelope.get("bytes"), 1, LIMITS["payload_bytes"]) or not isinstance(envelope.get("segments"), list) or not 1 <= len(envelope["segments"]) <= LIMITS["segments"]:
                    raise ValueError("invalid bounded storage segment manifest")
                chunks, total = [], 0
                for index, segment in enumerate(envelope["segments"], 1):
                    expected = str((path.parent / f"{kind}.{slot}.{index:03d}.part.txt").relative_to(lua))
                    if not isinstance(segment, dict) or segment.get("path") != expected or not integer(segment.get("bytes"), 1, LIMITS["segment_bytes"]):
                        raise ValueError("segment path or byte count does not match its manifest slot")
                    target = lua / expected
                    chunk = bounded_read(target, LIMITS["segment_bytes"])
                    if len(chunk) != segment["bytes"] or f"{zlib.adler32(chunk):08x}" != segment.get("checksum"):
                        raise ValueError("segment length or Adler-32 mismatch")
                    total += len(chunk)
                    if total > envelope["bytes"]:
                        raise ValueError("segment bytes exceed the manifest payload length")
                    chunks.append(chunk)
                    record["segments"].append({"path": str(target), "bytes": len(chunk), "sha256": hashlib.sha256(chunk).hexdigest()})
                data = b"".join(chunks)
                if total != envelope["bytes"] or f"{zlib.adler32(data):08x}" != envelope.get("checksum"):
                    raise ValueError("payload length or Adler-32 mismatch")
                payload = decode(data)
                if not isinstance(payload, (dict, list)):
                    raise ValueError("stored payload must be a JSON object or array")
                record.update({"bytes": total, "payloadSha256": hashlib.sha256(data).hexdigest(), "checksumVerified": True})
            if bounded_read(path, LIMITS["manifest_bytes"]) != before:
                raise ValueError("manifest changed during readback")
            result["manifests"].append(record)
            key = record["scopeSha256"] + "/" + kind
            if key not in selected or record["generation"] > selected[key][0]["generation"]:
                selected[key] = (record, payload)
        except (OSError, ValueError, KeyError, TypeError, RecursionError) as failure:
            result["errors"].append({"path": str(path), "error": str(failure)})
    for key, (record, payload) in sorted(selected.items()):
        summary = {"manifest": record, "contentSha256": digest(payload), "payload": payload}
        if record["kind"] == "memory" and isinstance(payload, dict):
            containers = payload.get("state", {}).get("containers", {})
            if isinstance(containers, dict):
                summary["memoryRecords"] = {name: digest(row) for name, row in sorted(containers.items())}
        result["latest"][key] = summary
    if strict and result["errors"]:
        raise ValueError("private storage readback found errors: " + json.dumps(result["errors"]))
    return result


def capture_state(state, label):
    state = PROBE.private_path(state)
    if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_-]{0,95}", label):
        raise ValueError("readback label must be a bounded filename component")
    manifest = json.loads((state / "probe.json").read_text())
    if manifest["state"] != str(state):
        raise ValueError("state manifest belongs to another directory")
    PROBE.validate_artifacts(manifest)
    cache = PROBE.cache_path(manifest, "client", state)
    live_before = PROBE.active_cache(cache)
    store = read_store(cache, strict=not live_before)
    live_after = PROBE.active_cache(cache)
    if live_before != live_after:
        raise ValueError("process closure changed during readback; capture again after closure")
    phase = "live_nonatomic" if live_before else "closed_offline" if (state / "result.json").exists() else "before_launch"
    report = {"phase": phase, "cache": str(cache), "archive_sha256": manifest.get("archive_sha256"),
              "manifest_sha256": PROBE.digest(state / "probe.json"), "privateStore": store,
              "claims": "Persisted private files only. Live reads are not a transaction or evidence of native UI behavior."}
    target = Path(manifest["evidence"]) / (label + ".readback.json")
    with target.open("x", encoding="utf-8") as stream:
        json.dump(report, stream, indent=2, ensure_ascii=False, allow_nan=False)
        stream.write("\n")
    target.chmod(0o600)
    return {"artifact": str(target), "sha256": PROBE.digest(target), "phase": phase, "partitions": len(store["latest"]), "errors": store["errors"]}


def compare_state(baseline, observed, expected):
    baseline_store = baseline["privateStore"]["latest"]
    observed_store = observed["privateStore"]["latest"]
    findings = []
    if baseline["phase"] == "live_nonatomic" or observed["phase"] == "live_nonatomic":
        raise ValueError("semantic persistence comparisons require closed or before-launch readbacks")
    if baseline["privateStore"]["errors"] or observed["privateStore"]["errors"]:
        raise ValueError("cannot compare a corrupt readback")
    for rule in expected:
        if not isinstance(rule, dict) or not isinstance(rule.get("source"), str) or not rule["source"].strip() or not isinstance(rule.get("path"), list) or ("value" in rule) == (rule.get("retain") is True):
            raise ValueError("each comparison needs key, path, independent source, and either value or retain=true")
        key, path = rule["key"], rule["path"]
        def select(store):
            value = store[key]["payload"]
            for part in path:
                value = value[part]
            return value
        try:
            wanted = select(baseline_store) if rule.get("retain") else rule["value"]
            actual = select(observed_store)
            equal = digest(actual) == digest(wanted)
            findings.append({"key": key, "path": path, "source": rule["source"], "result": "equal" if equal else "different",
                             "expected": wanted, "observed": actual, "baselineContentSha256": baseline_store.get(key, {}).get("contentSha256"),
                             "observedContentSha256": observed_store[key]["contentSha256"]})
        except (KeyError, IndexError, TypeError) as failure:
            findings.append({"key": key, "path": path, "source": rule["source"], "result": "missing", "error": str(failure)})
    if not findings:
        raise ValueError("comparison requires at least one independently sourced semantic assertion")
    return findings


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["capture", "compare"])
    parser.add_argument("--state")
    parser.add_argument("--label")
    parser.add_argument("--baseline", type=Path)
    parser.add_argument("--observed", type=Path)
    parser.add_argument("--expected", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    try:
        if args.command == "capture":
            result = capture_state(args.state, args.label)
        else:
            consumed = {name: getattr(args, name).read_bytes() for name in ("baseline", "observed", "expected")}
            inputs = {name: {"path": str(getattr(args, name).resolve()), "sha256": hashlib.sha256(data).hexdigest()} for name, data in consumed.items()}
            findings = compare_state(*(decode(consumed[name]) for name in ("baseline", "observed", "expected")))
            result = {"inputs": inputs, "findings": findings, "claims": "Semantic persisted-state comparison only. No scenario or requirement qualification."}
            output = PROBE.private_path(args.output)
            with output.open("x", encoding="utf-8") as stream:
                json.dump(result, stream, indent=2, ensure_ascii=False, allow_nan=False)
                stream.write("\n")
            output.chmod(0o600)
            print(json.dumps({"artifact": str(output), "sha256": PROBE.digest(output), "comparisons": len(findings)}))
            if any(row["result"] != "equal" for row in findings):
                parser.exit(1, "readback: semantic comparison differs\n")
            return
        print(json.dumps(result, indent=2))
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as failure:
        parser.exit(1, f"readback: {failure}\n")


if __name__ == "__main__":
    main()
