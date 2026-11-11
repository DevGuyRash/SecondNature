#!/usr/bin/env python3
"""Build the optional PKSZ community reference pack from reviewed, pinned inputs.

Without --source-dir, read only the three allowlisted public HTTPS files. With
--source-dir, reproduce offline from README.md, the original coordinate path,
and CC-BY-NC-SA-4.0.txt. --check never writes or makes network requests.
"""

import argparse
import csv
import hashlib
import json
import os
from pathlib import Path
import re
import tempfile
import urllib.error
import urllib.request


ROOT = Path(__file__).resolve().parents[1]
DEST = ROOT / "Contents/mods/KnoxAtlas/42/media/knoxatlas"
PROVIDER = "pkszth"
COMMIT = "447ad503968d05c4ba0c3b8c7e86509aa495c355"
SOURCE_PATH = "sumpleEvent/vanilla/vanilla_cordinates.txt"
REPOSITORY = "https://github.com/pkszZomboid/pkszTH"
REVISION_URL = REPOSITORY + "/blob/" + COMMIT + "/" + SOURCE_PATH
LICENSE_URL = "https://creativecommons.org/licenses/by-nc-sa/4.0/"
USER_AGENT = "KnoxAtlas-community-snapshot-refresh/1.0 (noncommercial offline reference annotations; read-only)"
MAX_RESPONSE = 1024 * 1024
MAX_TOTAL = 2 * 1024 * 1024
INPUTS = {
    "README.md": ("https://raw.githubusercontent.com/pkszZomboid/pkszTH/" + COMMIT + "/README.md",
                  "1e9f9e5e737ddd0431fcc6a4482608db1e7f3655ed54fd5381391f00ce98c8bd"),
    SOURCE_PATH: ("https://raw.githubusercontent.com/pkszZomboid/pkszTH/" + COMMIT + "/" + SOURCE_PATH,
                  "f0e08210e1e6469369081d702038f13c12e4eb8a58fef7d1856bea31c95b6bd8"),
    "CC-BY-NC-SA-4.0.txt": (LICENSE_URL + "legalcode.txt",
                            "e66c269d4819aaab34b49ef5220c4ddab6756f21bb5180761a4eb8561f2b7bbd"),
}
CHANGES = ("Converted published CSV to reference-only JSON. Grouped exact x/y/z duplicates within this publisher, "
           "retaining all categories, hints, event parameters, and source lines. Excluded the error sentinel. "
           "Missing floors remain unknown. Published coordinates are reference properties, not current-map points.")
NOTICE = ("pkszth.json community reference annotations\n\n"
          "Treasure hunt event c 2024 by tanpOpO. Published by pkszZomboid/PKSZ.\n"
          + REPOSITORY + "\nRevision " + COMMIT + "\n" + REVISION_URL + "\n\n"
          "The publisher's README licenses this work under CC BY-NC-SA 4.0.\n"
          "The adapted reference dataset and its adaptation remain under CC BY-NC-SA 4.0.\n"
          + LICENSE_URL + " . See licenses/CC-BY-NC-SA-4.0.txt.\n"
          "Noncommercial reuse only. Preserve attribution, license, and change notices.\n"
          "The license supplies no warranties. No endorsement is implied.\n\n"
          "Changes: " + CHANGES + "\n\n"
          "This is a historical 2024 hand-authored hint compilation, not a live event.\n"
          "Current build, map, floor accuracy, loot, zombies, and inventory are unknown.\n"
          "No mod code, quests, event execution, assets, or server dependency is included.\n"
          "All records share the publisher's lineage, not independent per-row corroboration.\n"
          "Original KnoxAtlas code is separate and receives no software license here.\n")


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def json_bytes(value):
    return (json.dumps(value, ensure_ascii=False, allow_nan=False, sort_keys=True, indent=2) + "\n").encode("utf-8")


def record_json_bytes(records):
    lines = []
    for record in records:
        line = json.dumps(record, ensure_ascii=False, allow_nan=False, sort_keys=True, separators=(",", ":"))
        if len(line.encode("utf-8")) > 8192:
            line = json_bytes(record).decode("utf-8").rstrip("\n")
        lines.append(line)
    return ('{"records":[\n' + ",\n".join(lines) + "\n]}\n").encode("utf-8")


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        raise ValueError("Redirect refused for " + req.full_url)


def read_inputs(source_dir):
    opener = urllib.request.build_opener(NoRedirect())
    result, total = {}, 0
    for name, (url, expected) in INPUTS.items():
        if source_dir is not None:
            with (source_dir / name).open("rb") as source:
                data = source.read(MAX_RESPONSE + 1)
        else:
            request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT, "Accept": "text/plain"})
            with opener.open(request, timeout=30) as response:
                data = response.read(MAX_RESPONSE + 1)
        total += len(data)
        if len(data) > MAX_RESPONSE or total > MAX_TOTAL:
            raise ValueError("Community snapshot input byte budget exceeded")
        if sha256(data) != expected:
            raise ValueError("Pinned input changed and requires content and rights review: " + name)
        data.decode("utf-8", errors="strict")
        result[name] = data
    return result


def parse_coordinates(data):
    if len(data) > MAX_RESPONSE:
        raise ValueError("Coordinate input exceeds byte limit")
    groups, category, rows, excluded, unknown = {}, None, 0, [], 0
    for line_number, original in enumerate(data.decode("utf-8", errors="strict").splitlines(), 1):
        line = original.strip()
        if len(line) > 4096 or any(ord(char) < 32 for char in line):
            raise ValueError("Invalid coordinate text at line " + str(line_number))
        if not line or line.startswith("--"):
            continue
        header = re.fullmatch(r"cordListCD\s*=\s*([A-Za-z][A-Za-z0-9_]{0,63})", line)
        if header:
            category = header[1]
            continue
        if category is None:
            raise ValueError("Coordinate row precedes its category at line " + str(line_number))
        fields = next(csv.reader([line], strict=True))
        if len(fields) != 6:
            raise ValueError("Expected six coordinate fields at line " + str(line_number))
        x, y, z, radius, outfit, hint = (value.strip() for value in fields)
        if not all(re.fullmatch(r"-?[0-9]{1,8}", value) for value in (x, y, radius)):
            raise ValueError("Expected integer coordinates and radius at line " + str(line_number))
        if z and not re.fullmatch(r"-?[0-9]{1,2}", z):
            raise ValueError("Expected integer or missing floor at line " + str(line_number))
        x, y, radius, z = int(x), int(y), int(radius), int(z) if z else None
        if abs(x) > 10000000 or abs(y) > 10000000 or not 0 <= radius <= 1024 or z is not None and not -32 <= z <= 64:
            raise ValueError("Coordinate bounds exceeded at line " + str(line_number))
        if not re.fullmatch(r"[A-Za-z][A-Za-z0-9_]{0,127}", outfit) or not hint or len(hint) > 1024:
            raise ValueError("Invalid event parameter or hint at line " + str(line_number))
        if category == "error":
            if (x, y, z, radius, outfit, hint) != (9000, 9000, 0, 3, "None", "get coordinate failed"):
                raise ValueError("Unreviewed error-category row at line " + str(line_number))
            excluded.append({"line": line_number, "reason": "Publisher's coordinate-failure sentinel"})
            continue
        rows += 1
        unknown += int(z is None)
        if rows > 10000:
            raise ValueError("Coordinate row limit exceeded")
        groups.setdefault((x, y, z), []).append({"line": line_number, "category": category,
            "spawnRadius": radius, "zombioOutfit": outfit, "hint": hint})
    if not groups:
        raise ValueError("The community coordinate file contains no usable records")
    records = []
    for (x, y, z), published_rows in groups.items():
        hints = list(dict.fromkeys(row["hint"] for row in published_rows))
        categories = list(dict.fromkeys(row["category"] for row in published_rows))
        record_id = f"reference:pkszth.{x}.{y}.z{z if z is not None else 'unknown'}"
        coordinate = {"x": x, "y": y, "z": z, "floorStatus": "unknown" if z is None else "published",
                      "mapId": "publisher_reference_unvalidated"}
        records.append({"id": record_id, "kind": "reference", "domain": "references",
            "name": "PKSZ reference: " + hints[0], "aliases": list(dict.fromkeys(hints + categories)),
            "properties": {"description": " ".join(hints), "referenceType": "community_location_hint",
                "publishedCoordinate": coordinate, "publishedRows": published_rows, "categories": categories,
                "sourceLines": [row["line"] for row in published_rows], "sourceCommit": COMMIT,
                "sourcePath": SOURCE_PATH, "url": REVISION_URL, "sourceSha256": sha256(data),
                "attribution": "Treasure hunt event c 2024 by tanpOpO, published by pkszZomboid/PKSZ",
                "license": "CC BY-NC-SA 4.0", "licenseUrl": LICENSE_URL, "changes": CHANGES,
                "applicability": "unknown", "currentWorldState": "unknown",
                "coordinateUse": "Historical reference only. Current build and map layout are unverified. No navigable point is supplied."},
            "claims": [{"evidence": "annotation", "certainty": "published_reference",
                "conditions": {"sourceCommit": COMMIT, "referenceOnly": True, "currentBuildApplicability": "unknown",
                               "currentMapApplicability": "unknown", "eventConditions": "Not evaluated. Source parameters describe the historical event, not current world contents."}}]})
    return records, {"publishedRows": rows, "records": len(records), "mergedCoordinateRows": rows - len(records),
                     "unknownFloorRows": unknown, "excludedRows": excluded,
                     "categories": sorted({row["category"] for rows in groups.values() for row in rows})}


def generate(inputs, destination):
    grant = inputs["README.md"].decode("utf-8")
    if "Treasure hunt event c 2024 by tanpOpO is licensed under CC BY-NC-SA 4.0" not in grant:
        raise ValueError("Publisher's content reuse grant requires another review")
    records, counts = parse_coordinates(inputs[SOURCE_PATH])
    if (counts["publishedRows"], counts["records"], counts["unknownFloorRows"], len(counts["excludedRows"])) != (810, 794, 9, 1):
        raise ValueError("Pinned coordinate coverage changed")
    manifest = {"schema": 1, "providerId": PROVIDER, "name": "PKSZ historical community hints",
        "lineageId": "tanpopo:pkszth:hand-authored", "upstreamLineageIds": ["tanpopo:pkszth:hand-authored"],
        "datasetVersion": "2024-03-21-" + COMMIT[:12], "effectiveDate": "2024-03-21",
        "attribution": "Treasure hunt event c 2024 by tanpOpO. Published by pkszZomboid/PKSZ. " + REPOSITORY,
        "license": "CC BY-NC-SA 4.0, " + LICENSE_URL, "accessStatus": "approved",
        "cache": {"retentionAllowed": True}, "compatibility": {"builds": [], "maps": [], "verified": False},
        "coordinateSpec": {"frame": "pz-world-tiles", "floorField": "z", "mapId": "publisher_reference_unvalidated"},
        "containsCoordinates": True, "adapter": "canonical", "sourceClass": "annotation", "runtimeNetwork": False,
        "domains": ["references", "labels"], "segments": ["media/knoxatlas/pkszth.json"]}
    registry = json.loads((destination / "manifest.json").read_text(encoding="utf-8"))
    if registry.get("schema") != 1 or not isinstance(registry.get("providers"), list):
        raise ValueError("Existing registry has an unsupported shape")
    providers = registry["providers"]
    if any(not isinstance(provider, dict) or not isinstance(provider.get("providerId"), str) for provider in providers):
        raise ValueError("Existing registry contains an invalid provider")
    identifiers = [provider["providerId"] for provider in providers]
    if len(set(identifiers)) != len(identifiers):
        raise ValueError("Existing registry repeats a provider identity")
    registry["providers"] = [provider for provider in providers if provider["providerId"] != PROVIDER] + [manifest]
    files = {"pkszth.json": record_json_bytes(records), "manifest.json": json_bytes(registry),
        "licenses/CC-BY-NC-SA-4.0.txt": b"\n".join(line.rstrip() for line in inputs["CC-BY-NC-SA-4.0.txt"].splitlines()).rstrip() + b"\n",
        "pkszth-NOTICE.txt": NOTICE.encode("utf-8"),
        "licenses/PKSZ-publisher-README.txt": b"\n".join(line.rstrip() for line in inputs["README.md"].splitlines()).rstrip() + b"\n"}
    files["pkszth-provenance.json"] = json_bytes({"schema": 1, "providerId": PROVIDER,
        "sourceRepository": REPOSITORY, "sourceCommit": COMMIT, "sourceCommitTimestamp": "2024-03-21T05:08:22Z",
        "sourcePath": SOURCE_PATH, "revisionUrl": REVISION_URL, "rightsCheckedOn": "2026-11-09", "userAgent": USER_AGENT,
        "inputs": [{"path": name, "url": url, "sha256": sha256(inputs[name]), "bytes": len(inputs[name])}
                   for name, (url, _) in INPUTS.items()], "coverage": counts, "transformation": CHANGES,
        "lineage": "One independent hand-authored community compilation by tanpOpO/PKSZ. Duplicate rows and different categories do not add independent corroboration.",
        "applicability": "unknown", "runtimeNetwork": False, "retentionAllowed": True,
        "limits": "Historical reference hints only. Current build, active map, floor accuracy, event conditions, current loot, zombies, and inventory are unverified. No source mod code or assets are included.",
        "files": {name: {"sha256": sha256(body), "bytes": len(body)} for name, body in files.items() if name != "manifest.json"}})
    old_hashes = json.loads((destination / "hashes.json").read_text(encoding="utf-8"))
    if old_hashes.get("schema") != 1 or old_hashes.get("algorithm") != "sha256" or not isinstance(old_hashes.get("files"), dict):
        raise ValueError("Existing file hash registry has an unsupported shape")
    hashes = {}
    for name in old_hashes["files"]:
        if not re.fullmatch(r"[A-Za-z0-9_./-]+", name) or ".." in Path(name).parts or Path(name).is_absolute():
            raise ValueError("Unsafe retained hash path")
        body = files.get(name)
        if body is None:
            body = (destination / name).read_bytes()
        hashes[name] = {"sha256": sha256(body), "bytes": len(body)}
    hashes.update({name: {"sha256": sha256(body), "bytes": len(body)} for name, body in files.items()})
    files["hashes.json"] = json_bytes({"schema": 1, "algorithm": "sha256", "files": hashes})
    for name, body in files.items():
        if len(body) > (65536 if name == "manifest.json" else 8388608):
            raise ValueError("Pack file exceeds runtime limit: " + name)
        if name.endswith(".json"):
            json.loads(body)
    return files, counts


def publish(files, destination, check):
    if check:
        for name, body in files.items():
            if not (destination / name).is_file() or (destination / name).read_bytes() != body:
                raise ValueError("Community snapshot is stale: " + name)
        return
    original = {name: (destination / name).read_bytes() if (destination / name).is_file() else None for name in files}
    with tempfile.TemporaryDirectory(prefix="community-snapshot-", dir=destination.parent) as directory:
        staging = Path(directory)
        for name, body in files.items():
            path = staging / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(body)
        installed = []
        try:
            for name in [name for name in files if name not in {"manifest.json", "hashes.json"}] + ["manifest.json", "hashes.json"]:
                path = destination / name
                path.parent.mkdir(parents=True, exist_ok=True)
                os.replace(staging / name, path)
                installed.append(name)
        except OSError:
            for name in reversed(installed):
                if original[name] is None:
                    (destination / name).unlink()
                else:
                    (destination / name).write_bytes(original[name])
            raise


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-dir", type=Path, help="read the three reviewed inputs offline")
    parser.add_argument("--output", type=Path, default=DEST, help="existing installed snapshot directory")
    parser.add_argument("--check", action="store_true", help="compare deterministic outputs without writes or network")
    args = parser.parse_args()
    if args.check and args.source_dir is None:
        parser.error("--check requires --source-dir and never uses the network")
    files, counts = generate(read_inputs(args.source_dir), args.output)
    publish(files, args.output, args.check)
    print(json.dumps({"providerId": PROVIDER, "mode": "check" if args.check else "refresh", **counts,
                      "files": {name: {"bytes": len(body), "sha256": sha256(body)} for name, body in files.items()}}, sort_keys=True))


if __name__ == "__main__":
    try:
        main()
    except (OSError, UnicodeError, ValueError, csv.Error, urllib.error.URLError) as error:
        raise SystemExit("Community snapshot refresh refused: " + str(error)) from error
