#!/usr/bin/env python3
"""Check fixed PRD scenario evidence separately from build and compatibility checks."""

import argparse
from datetime import datetime, timezone
import hashlib
import json
import math
from pathlib import Path
import re
import shutil
import subprocess
import zipfile


ROOT = Path(__file__).resolve().parents[1]
REGISTER = ROOT / "tests/acceptance/coverage.json"
CONTRACT = ROOT / "tests/acceptance/requirements-contract.json"
STATES = {"unverified", "verified", "blocked"}
CONTEXTS = {"domain", "native", "sp", "mp"}
SETTING_FACETS = {"default", "change", "invalid", "persist", "reset", "unsupported"}
ENVIRONMENT_KEYS = {"layer", "game", "build", "server", "subject", "clients", "activation"}


def requirements():
    rows = {}
    for line in (ROOT / "PRD.md").read_text(encoding="utf-8").splitlines():
        match = re.match(r"\| \*\*([A-Z]+-\d+)\*\* \| (.*?) \| (.*?) \| (.*?) \|", line)
        if match:
            identifier, name, condition, suites = match.groups()
            if identifier in rows:
                raise ValueError("Duplicate PRD requirement " + identifier)
            rows[identifier] = {"name": name, "condition": condition, "suites": suites}
    if not rows:
        raise ValueError("The PRD contains no normative requirement register")
    return rows


def settings():
    lua = shutil.which("lua5.1")
    if not lua:
        raise ValueError("lua5.1 is required to read the shipped settings schema")
    source = "local s=dofile(arg[1]); for _,v in ipairs(s.schema) do print(v.key) end"
    result = subprocess.run([lua, "-",
                             str(ROOT / "Contents/mods/KnoxAtlas/42/media/lua/client/KnoxAtlas/Settings.lua")],
                            input=source, cwd=ROOT, text=True, capture_output=True, timeout=15, check=True)
    keys = result.stdout.splitlines()
    if not keys or len(keys) != len(set(keys)) or any(not re.fullmatch(r"[a-zA-Z]+\.[a-zA-Z]+", key) for key in keys):
        raise ValueError("Invalid or duplicate shipped setting keys")
    return keys


def runtime_fingerprint():
    digest = hashlib.sha256()
    for path in sorted((ROOT / "Contents").rglob("*")):
        if path.is_file():
            digest.update(path.relative_to(ROOT).as_posix().encode("utf-8") + b"\0")
            digest.update(hashlib.sha256(path.read_bytes()).digest())
    return digest.hexdigest()


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def package_identity(path):
    if path is None:
        return None
    expected = {"KnoxAtlas/" + file.relative_to(ROOT).as_posix(): digest(file)
                for file in (ROOT / "Contents").rglob("*") if file.is_file()}
    with zipfile.ZipFile(path) as archive:
        names = archive.namelist()
        contents = {name for name in names if name.startswith("KnoxAtlas/Contents/") and not name.endswith("/")}
        if len(names) != len(set(names)) or contents != set(expected):
            raise ValueError("The bound package does not contain the current runtime files")
        for name, expected_hash in expected.items():
            if hashlib.sha256(archive.read(name)).hexdigest() != expected_hash:
                raise ValueError("The bound package contains different runtime files: " + name)
        for filename in ("workshop.txt", "preview.png"):
            name = "KnoxAtlas/" + filename
            if name not in names or archive.read(name) != (ROOT / filename).read_bytes():
                raise ValueError("The bound package must contain the current Workshop " + filename)
    return digest(path)


def strings(value):
    return isinstance(value, list) and all(isinstance(item, str) and item for item in value)


def check_contract(value, ids, keys):
    if value.get("schema") != 1 or set(value.get("requirements", {})) != set(ids):
        raise ValueError("Fixed requirement contract ID drift")
    for name in ("PRD.md", "docs/approved-scope.md"):
        if value.get("sources", {}).get(name) != digest(ROOT / name):
            raise ValueError("Requirement contract source changed: " + name)
    scope = (ROOT / "docs/approved-scope.md").read_text()
    if any("“" + change["quote"] + "”" not in scope for change in value["scopeChanges"]):
        raise ValueError("Scope change quote is not the user's exact approved answer")
    scenarios = set(re.findall(r"^### (T\d{2}) ·", (ROOT / "PRD.md").read_text(), re.MULTILINE))
    if set(value.get("scenarios", {})) != scenarios:
        raise ValueError("Fixed scenario contract drift")
    lanes = value.get("lanes", {})
    for name, lane in lanes.items():
        if lane.get("context") not in CONTEXTS or not strings(lane.get("tags")) or not lane.get("rationale"):
            raise ValueError("Invalid evidence lane " + name)
    for identifier, row in value["requirements"].items():
        suites = re.findall(r"T\d{2}", ids[identifier]["suites"])
        checks = row.get("checks", [])
        if row.get("originalCondition") != ids[identifier]["condition"] or row.get("scenarios") != suites:
            raise ValueError("Fixed PRD mapping drift: " + identifier)
        if not checks or {item.get("scenario") for item in checks} != set(suites):
            raise ValueError("Contract misses a mapped scenario: " + identifier)
        for item in checks:
            if (not strings(item.get("lanes")) or not item["lanes"] or not set(item["lanes"]) <= set(lanes)
                    or not strings(item.get("tags")) or not item.get("rationale")):
                raise ValueError("Invalid scenario check: " + identifier)
    settings_contract = json.loads((ROOT / value["settings"]["source"]).read_text())
    if {row["key"] for row in settings_contract["settings"]} != set(keys):
        raise ValueError("Fixed settings contract key drift")
    if set(value["settings"].get("facets", [])) != SETTING_FACETS:
        raise ValueError("Fixed settings contract facet drift")
    setting_checks = value["settings"]["checks"]
    if not setting_checks or {facet for item in setting_checks for facet in item.get("facets", [])} != SETTING_FACETS:
        raise ValueError("Settings contract misses required facets")
    for item in setting_checks:
        if (not strings(item.get("lanes")) or not item["lanes"] or not set(item["lanes"]) <= set(lanes)
                or not strings(item.get("tags")) or not item.get("facets") or not set(item["facets"]) <= SETTING_FACETS):
            raise ValueError("Invalid settings evidence check")
    environment_ids = set()
    for item in value["releaseEnvironments"]:
        if item.get("perDeclaredPlatform") and (item.get("contexts") != ["sp", "mp"] or item.get("lane") or item.get("context")):
            raise ValueError("Declared platforms require actual client contexts")
        if (not item.get("id") or item["id"] in environment_ids or not strings(item.get("tags"))
                or item.get("scenario") not in scenarios
                or (item.get("lane") not in lanes and item.get("context") not in CONTEXTS
                    and not (item.get("perDeclaredPlatform") is True and item.get("contexts") == ["sp", "mp"]))):
            raise ValueError("Invalid release environment condition")
        environment_ids.add(item["id"])
    return value


def initialize(path, ids, keys):
    if path.exists():
        raise ValueError("Refusing to overwrite an existing coverage register")
    value = {"schema": 1, "requirements": {key: {"state": "unverified", "contexts": {}, "evidence": []} for key in ids},
             "settings": {key: {"state": "unverified", "contexts": {}, "evidence": []} for key in keys}}
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, indent=2) + "\n", encoding="utf-8")


def evidence_file(reference, root):
    if not isinstance(reference, dict) or not isinstance(reference.get("path"), str):
        raise ValueError("Evidence needs a relative path and SHA-256")
    relative = Path(reference["path"])
    path = (root / relative).resolve()
    if relative.is_absolute() or not path.is_relative_to(root):
        raise ValueError("Evidence escapes its root")
    data = path.read_bytes()
    if hashlib.sha256(data).hexdigest() != reference.get("sha256"):
        raise ValueError("Evidence changed after review: " + reference["path"])
    return data


def timestamp(value):
    date = datetime.fromisoformat(value.replace("Z", "+00:00"))
    if date.tzinfo is None:
        raise ValueError("Evidence timestamp needs a timezone")
    return date


def resolve_reference(receipt, reference):
    if (not isinstance(reference, dict) or set(reference) != {"path", "pointer"}
            or not isinstance(reference["path"], str) or not isinstance(reference["pointer"], str)):
        raise ValueError("Observation needs an artifact path and JSON pointer")
    value = receipt["_jsonArtifacts"][reference["path"]]
    artifact = receipt["_artifactIdentities"][reference["path"]]
    pointer = reference["pointer"]
    if not pointer.startswith("/") or re.search(r"~(?:[^01]|$)", pointer):
        raise ValueError("Observation needs a specific JSON pointer")
    tokens = tuple(part.replace("~1", "/").replace("~0", "~") for part in pointer[1:].split("/"))
    for key in tokens:
        if isinstance(value, list):
            if not re.fullmatch(r"0|[1-9]\d*", key):
                raise ValueError("Invalid JSON array pointer")
            value = value[int(key)]
        else:
            value = value[key]
    return value, (artifact["path"], artifact["contentSha256"], tokens)


def reference_value(receipt, reference):
    return resolve_reference(receipt, reference)[0]


def same_artifact(left, right):
    return left[0] == right[0] or left[1] == right[1]


def same_value(left, right):
    return json.dumps(left, sort_keys=True, allow_nan=False) == json.dumps(right, sort_keys=True, allow_nan=False)


def validate_identity(context, tags):
    identity = {}
    for tag in tags:
        key, _, value = tag.partition(":")
        if key in ENVIRONMENT_KEYS:
            if not value or key in identity and identity[key] != value:
                raise ValueError("Contradictory environment identity: " + key)
            identity[key] = value
    if "server" in identity and context != "mp":
        raise ValueError("Server identity contradicts receipt context")
    if identity.get("layer") == "pure-domain" and context != "domain":
        raise ValueError("Pure-domain identity contradicts receipt context")
    if identity.get("layer") == "installed-engine" and context != "native":
        raise ValueError("Installed-engine identity contradicts receipt context")
    if "game" in identity and context not in {"sp", "mp"}:
        raise ValueError("Game-client identity contradicts receipt context")
    roles = {"dedicated": "non-admin-client", "hosted": "non-host-client"}
    if identity.get("server") in roles and identity.get("subject") != roles[identity["server"]]:
        raise ValueError("Server and subject identities contradict")
    return identity


def read_receipt(proof, root, fingerprint, package, contract):
    receipt = json.loads(evidence_file(proof, root))
    if not isinstance(receipt, dict) or receipt.get("schema") != 1:
        raise ValueError("Unsupported evidence receipt schema")
    if receipt.get("runtimeFingerprint") != fingerprint:
        raise ValueError("Evidence describes different runtime files")
    if receipt.get("context") not in CONTEXTS:
        raise ValueError("Evidence needs its actual verification context")
    if receipt.get("expiresAt") and timestamp(receipt["expiresAt"]) <= datetime.now(timezone.utc):
        raise ValueError("Evidence has expired")
    source_hashes = receipt.get("sourceHashes", {})
    if not isinstance(source_hashes, dict):
        raise ValueError("Evidence sourceHashes must be an object")
    missing = []
    for name, expected_hash in source_hashes.items():
        relative = Path(name)
        path = (ROOT / relative).resolve()
        if relative.is_absolute() or not path.is_relative_to(ROOT):
            raise ValueError("Evidence source path escapes the repository: " + name)
        if not path.is_file() or digest(path) != expected_hash:
            missing.append("Verification source changed: " + name)
    artifacts = receipt.get("artifacts", [])
    if not isinstance(artifacts, list):
        raise ValueError("Evidence artifacts must be a list")
    receipt["_jsonArtifacts"] = {}
    receipt["_artifactIdentities"] = {}
    for artifact in artifacts:
        data = evidence_file(artifact, root)
        try:
            value = json.loads(data)
            content_hash = hashlib.sha256(json.dumps(value, sort_keys=True, ensure_ascii=True, allow_nan=False).encode("utf-8")).hexdigest()
            receipt["_jsonArtifacts"][artifact["path"]] = value
            receipt["_artifactIdentities"][artifact["path"]] = {
                "path": str((root / artifact["path"]).resolve()), "contentSha256": content_hash}
        except (ValueError, UnicodeDecodeError):
            pass
    if package is None:
        missing.append("Bind the current Workshop archive with --package")
    elif receipt.get("packageSha256") != package:
        raise ValueError("Evidence describes a different package")
    if any(source_hashes.get(name) != expected_hash for name, expected_hash in contract["sources"].items()):
        missing.append("Current PRD and approved scope source hashes")
    if not receipt.get("recordedAt"):
        missing.append("Actual observation timestamp")
    elif timestamp(receipt["recordedAt"]) > datetime.now(timezone.utc):
        raise ValueError("Evidence observation timestamp is in the future")
    environment = receipt.get("environment", {})
    if not isinstance(environment, dict):
        raise ValueError("Evidence environment must be an object")
    if any(not isinstance(environment.get(name), str) or not environment[name] for name in contract["evidencePolicy"]["requiredEnvironmentFields"]):
        missing.append("Actual build, platform, and mod fingerprint")
    if not re.fullmatch(r"[0-9a-f]{64}", str(environment.get("modFingerprint", ""))):
        missing.append("Actual mod configuration SHA-256")
    engine_hash = environment.get("engineJarSha256", receipt.get("engineJarSha256", ""))
    if receipt["context"] != "domain" and not re.fullmatch(r"[0-9a-f]{64}", str(engine_hash)):
        missing.append("Actual installed engine SHA-256")
    if not strings(environment.get("tags")):
        missing.append("Actual environment tags")
    else:
        identity = validate_identity(receipt["context"], environment["tags"])
        if identity.get("build") == "42.22.2-stable" and environment.get("build") != "42.22.2 Stable":
            raise ValueError("Stable identity contradicts actual build")
        if identity.get("build") == "pre-release" and environment.get("build") == "42.22.2 Stable":
            raise ValueError("Pre-release identity contradicts actual stable build")
    duration = receipt.get("durationSeconds")
    if isinstance(duration, bool) or not isinstance(duration, (int, float)) or not math.isfinite(duration) or duration < 0:
        missing.append("Observed durationSeconds")
    resources = receipt.get("resources")
    if (not isinstance(resources, dict) or not resources
            or any(not isinstance(name, str) or not re.search(r"(?:Bytes|KiB|MiB|Seconds|Ms|Count|Frames|Fps|Percent)$", name) or isinstance(number, bool)
                   or not isinstance(number, (int, float)) or not math.isfinite(number) or number < 0
                   for name, number in resources.items())):
        missing.append("Observed resource measurements with units")
    if not artifacts:
        missing.append("Hashed underlying observation artifacts")
    if isinstance(receipt.get("qualification"), dict) and receipt["qualification"].get("complete") is False:
        missing.append("Receipt explicitly declares incomplete qualification")
    if receipt["context"] in {"sp", "mp"}:
        execution = receipt.get("execution", {})
        expected = {"context": receipt["context"], "build": environment.get("build"),
                    "platform": environment.get("platform"), "modFingerprint": environment.get("modFingerprint"),
                    "engineJarSha256": engine_hash, "packageSha256": receipt.get("packageSha256"),
                    "durationSeconds": duration, "tags": environment.get("tags")}
        try:
            if any(not same_value(reference_value(receipt, execution[key]), actual) for key, actual in expected.items()):
                raise ValueError("Execution metadata differs")
        except (ValueError, KeyError, TypeError, IndexError):
            missing.append("Hashed actual-client execution fields matching the receipt")
        if isinstance(duration, bool) or not isinstance(duration, (int, float)) or duration <= 0:
            missing.append("Positive actual-client execution duration")
    return receipt, missing


def assertions_for(receipt, group, identifier):
    results = receipt.get(group)
    result = results.get(identifier) if isinstance(results, dict) else None
    assertions = result.get("assertions") if isinstance(result, dict) else None
    if not isinstance(assertions, list) or not assertions or result.get("status") != "pass":
        raise ValueError("Evidence does not pass this condition: " + identifier)
    for assertion in assertions:
        if (not isinstance(assertion, dict) or not assertion.get("name") or "expected" not in assertion
                or "actual" not in assertion or assertion.get("passed") is not True
                or json.dumps(assertion["actual"], sort_keys=True, allow_nan=False) != json.dumps(assertion["expected"], sort_keys=True, allow_nan=False)):
            raise ValueError("Failed or incomplete observed assertion: " + identifier)
        if not strings(assertion.get("tags", [])) or any(tag.partition(":")[0] in ENVIRONMENT_KEYS for tag in assertion.get("tags", [])):
            raise ValueError("Assertion cannot declare environment identity: " + identifier)
    return assertions


def meaningful_source(receipt, assertion, need, contract):
    source = assertion.get("expectedSource", "")
    if not isinstance(source, str):
        return False
    match = re.match(r"PRD\.md (?:section |§\s*)(\d+)\b", source)
    if match:
        return 1 <= int(match[1]) <= 22
    if source.startswith("docs/approved-scope.md#"):
        return source.split("#", 1)[1] in {change["id"] for change in contract["scopeChanges"]}
    if source.startswith("tests/acceptance/settings-contract.json#"):
        return source.split("#", 1)[1] == need.get("identifier", "") + "/" + need.get("facet", "")
    for prefix in ("independent:", "native:"):
        if source.startswith(prefix):
            path, separator, pointer = source[len(prefix):].partition("#")
            try:
                return bool(path and separator) and same_value(reference_value(receipt, {"path": path, "pointer": pointer}), assertion["expected"])
            except (ValueError, KeyError, TypeError, IndexError):
                return False
    return False


def performance_matches(receipt, assertion, contract):
    measurements = assertion.get("measurements", {})
    try:
        if not contract["evidencePolicy"]["performanceMetrics"]:
            return False
        for name, unit in contract["evidencePolicy"]["performanceMetrics"].items():
            metric = measurements[name]
            if metric["unit"] != unit:
                return False
            references = {key: resolve_reference(receipt, metric[key]) for key in ("baseline", "actual", "maximum", "samples")}
            values = {key: item[0] for key, item in references.items()}
            baseline, actual, maximum = (references[key][1] for key in ("baseline", "actual", "maximum"))
            if same_artifact(baseline, actual) and baseline[2] == actual[2]:
                return False
            if any(isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value) or value < 0 for value in values.values()):
                return False
            if not isinstance(values["samples"], int) or values["samples"] <= 0 or values["actual"] > values["maximum"]:
                return False
            if same_artifact(maximum, actual) or same_artifact(maximum, baseline):
                return False
        return assertion["expected"] is True and assertion["actual"] is True
    except (ValueError, KeyError, TypeError, IndexError):
        return False


def observation_matches(receipt, assertion, need, contract):
    if assertion.get("scenario") != need["scenario"]:
        return False
    lane = contract["lanes"].get(need.get("lane"), {})
    if receipt["context"] not in need.get("contexts", [lane.get("context", need.get("context"))]):
        return False
    environment = receipt.get("environment", {})
    tags = environment.get("tags", [])
    assertion_tags = assertion.get("tags", [])
    if not strings(tags) or not strings(assertion_tags):
        return False
    if any(tag.partition(":")[0] in ENVIRONMENT_KEYS for tag in assertion_tags):
        return False
    try:
        validate_identity(receipt["context"], tags)
    except ValueError:
        return False
    required_identity = lane.get("tags", []) + [tag for tag in need.get("tags", []) if tag.partition(":")[0] in ENVIRONMENT_KEYS]
    if not set(required_identity) <= set(tags) or not set(need.get("tags", [])) <= set(tags + assertion_tags):
        return False
    if need.get("platform") and environment.get("platform") != need["platform"]:
        return False
    if "build:pre-release" in required_identity and environment.get("build") == "42.22.2 Stable":
        return False
    if "build:42.22.2-stable" in required_identity and environment.get("build") != "42.22.2 Stable":
        return False
    if not meaningful_source(receipt, assertion, need, contract):
        return False
    try:
        if not same_value(reference_value(receipt, assertion["actualReference"]), assertion["actual"]):
            return False
    except (ValueError, KeyError, TypeError, IndexError):
        return False
    if assertion["actual"] is None and not need.get("allowsUnknown"):
        return False
    if need.get("measurement") == "performance-budget" and not performance_matches(receipt, assertion, contract):
        return False
    artifacts = {item["path"] for item in receipt.get("artifacts", [])}
    if not strings(assertion.get("evidence")) or not assertion["evidence"] or not set(assertion["evidence"]) <= artifacts:
        return False
    return need.get("facet", assertion.get("facet")) == assertion.get("facet")


def required_checks(group, identifier, contract):
    if group == "requirements":
        return [{"identifier": identifier, "scenario": item["scenario"], "lane": lane, "tags": item["tags"],
                 "allowsUnknown": contract[group][identifier].get("allowsUnknown", False),
                 **({"measurement": item["measurement"]} if item.get("measurement") else {})}
                for item in contract[group][identifier]["checks"] for lane in item["lanes"]]
    return [{"identifier": identifier, "scenario": contract["settings"]["scenario"], "lane": lane, "tags": item["tags"], "facet": facet}
            for item in contract["settings"]["checks"] for lane in item["lanes"] for facet in item["facets"]]


def check_register(value, ids, keys, evidence_root, fingerprint, contract=None, package=None):
    contract = check_contract(contract or json.loads(CONTRACT.read_text()), ids, keys)
    if value.get("schema") != 1:
        raise ValueError("Unsupported coverage register schema")
    counts, pending, details = {}, {}, {}
    cache = {}
    observations = []
    for group, expected in (("requirements", ids), ("settings", keys)):
        entries = value.get(group)
        if not isinstance(entries, dict) or set(entries) != set(expected):
            missing = sorted(set(expected) - set(entries or {}))
            extra = sorted(set(entries or {}) - set(expected))
            raise ValueError(f"{group} register drift: missing={missing}, extra={extra}")
        counts[group] = dict.fromkeys(sorted(STATES), 0)
        pending[group], details[group] = [], {}
        for identifier, row in entries.items():
            state = row.get("state") if isinstance(row, dict) else None
            if state not in STATES:
                raise ValueError(f"Invalid completion state for {identifier}")
            proofs = row.get("evidence")
            if not isinstance(proofs, list):
                raise ValueError(f"Missing evidence list for {identifier}")
            if state == "blocked" and not row.get("reason"):
                raise ValueError(f"Blocked requirement needs a concrete reason: {identifier}")
            accepted, rejected, qualified = [], [], []
            for proof in proofs:
                try:
                    if evidence_root is None:
                        raise ValueError("Evidence requires --evidence-root")
                    key = json.dumps(proof, sort_keys=True)
                    if key not in cache:
                        cache[key] = read_receipt(proof, evidence_root, fingerprint, package, contract)
                    receipt, limitations = cache[key]
                    assertions = assertions_for(receipt, group, identifier)
                    accepted.append({"path": proof["path"], "context": receipt["context"], "assertions": len(assertions),
                                     "facets": sorted({item["facet"] for item in assertions if item.get("facet") in SETTING_FACETS}),
                                     "qualificationGaps": limitations})
                    if group == "settings":
                        result = receipt[group][identifier]
                        accepted[-1]["consumerQualification"] = result.get("consumerQualification")
                        accepted[-1]["consumerAssertions"] = result.get("consumerAssertions", 0)
                    if not limitations:
                        qualified.extend((receipt, item) for item in assertions)
                except (OSError, ValueError, KeyError, TypeError) as failure:
                    if state == "verified":
                        raise ValueError(f"Invalid verified evidence for {identifier}: {failure}") from failure
                    rejected.append({"proof": proof, "reason": str(failure)})
            checks = required_checks(group, identifier, contract)
            missing_checks = [need for need in checks if not any(observation_matches(receipt, assertion, need, contract) for receipt, assertion in qualified)]
            if state == "verified":
                contexts = row.get("contexts")
                observed = {item["context"] for item in accepted}
                if (not isinstance(contexts, dict) or not contexts or not set(contexts) <= CONTEXTS
                        or not all(isinstance(reason, str) and reason for reason in contexts.values())
                        or not set(contexts) <= observed):
                    raise ValueError(f"Verified condition needs observed justified contexts: {identifier}")
                if missing_checks:
                    first = missing_checks[0]
                    raise ValueError(f"Verified condition misses fixed PRD evidence: {identifier} {first}")
            else:
                pending[group].append(identifier)
            counts[group][state] += 1
            details[group][identifier] = {"state": state, "assessment": "verified" if state == "verified" else "partial" if accepted else state,
                                           "acceptedEvidence": accepted, "rejectedEvidence": rejected,
                                           "requiredChecks": len(checks), "satisfiedChecks": len(checks) - len(missing_checks),
                                           "missingChecks": missing_checks}
            if row.get("reason"):
                details[group][identifier]["reason"] = row["reason"]
            if group == "requirements":
                expectation = contract[group][identifier]
                details[group][identifier]["condition"] = expectation.get("effectiveCondition", expectation["originalCondition"])
                details[group][identifier]["scenarios"] = expectation["scenarios"]
            observations.extend(qualified)
    declared_platforms = value.get("declaredPlatforms", [])
    if not strings(declared_platforms) or len(declared_platforms) != len(set(declared_platforms)):
        raise ValueError("Declared platforms must be distinct nonempty platform names")
    environment_gaps = []
    for need in contract["releaseEnvironments"]:
        cases = [dict(need, platform=platform) for platform in declared_platforms] if need.get("perDeclaredPlatform") and declared_platforms else [need]
        for case in cases:
            if (need.get("perDeclaredPlatform") and not declared_platforms) or not any(observation_matches(receipt, assertion, case, contract) for receipt, assertion in observations):
                environment_gaps.append(case)
    return {"schema": 2, "complete": not any(pending.values()) and not environment_gaps,
            "counts": counts, "pending": pending, "details": details,
            "runtimeFingerprint": fingerprint, "packageSha256": package, "contractSha256": digest(CONTRACT),
            "missingReleaseEnvironments": environment_gaps, "scopeChanges": contract["scopeChanges"],
            "declaredPlatforms": declared_platforms,
            "settingConsumerLimitations": json.loads((ROOT / contract["settings"]["source"]).read_text())["unsupportedConsumers"],
            "scope": "Original PRD with explicit approved changes. Partial and historical evidence does not complete a requirement. No missing context is an exclusion."}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--register", type=Path, default=REGISTER)
    parser.add_argument("--initialize", action="store_true")
    parser.add_argument("--evidence-root", type=Path)
    parser.add_argument("--package", type=Path, help="exact tested Workshop archive matching current runtime, metadata, and preview")
    parser.add_argument("--output", type=Path)
    parser.add_argument("--release", action="store_true", help="fail unless every fixed scenario, environment, requirement, and setting has current passing evidence")
    args = parser.parse_args()
    try:
        ids, keys = requirements(), settings()
        if args.initialize:
            initialize(args.register, ids, keys)
        evidence_root = args.evidence_root.expanduser().resolve() if args.evidence_root else None
        report = check_register(json.loads(args.register.read_text(encoding="utf-8")), ids, keys,
                                evidence_root, runtime_fingerprint(), package=package_identity(args.package))
        if args.output:
            args.output.parent.mkdir(parents=True, exist_ok=True)
            args.output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
        print(json.dumps({"complete": report["complete"], "counts": report["counts"],
                          "partial": {group: sum(row["assessment"] == "partial" for row in entries.values()) for group, entries in report["details"].items()},
                          "missingReleaseEnvironments": len(report["missingReleaseEnvironments"])}, indent=2))
        return 0 if not args.release or report["complete"] else 1
    except (OSError, ValueError, KeyError, TypeError, AttributeError, zipfile.BadZipFile, subprocess.SubprocessError) as failure:
        parser.exit(2, str(failure) + "\n")


if __name__ == "__main__":
    raise SystemExit(main())
