#!/usr/bin/env python3
"""Compile only KnoxAtlas's fixed bundled vanilla facts into literal client Lua."""

import argparse
import copy
import hashlib
import json
from pathlib import Path
import re
import zlib

ROOT = Path(__file__).resolve().parents[1]
PROVIDER = "pz_base_42_21"
MOD = "KnoxAtlas"
PARTS = 5
MAX_CONSTANTS = 100000
TOKEN = re.compile(r'\s*(?:("(?:[^"\\]|\\["\\bfnrt])*"|-?[0-9]+(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?)|([A-Za-z_][A-Za-z_0-9]*)|([{}\[\]=,]))')


def checksum(data):
    return f"{zlib.adler32(data) & 0xffffffff:08x}"


def canonical(value):
    return json.dumps(value, ensure_ascii=True, sort_keys=True, separators=(",", ":")).encode("ascii")


def literal(value, arrays, path=()):
    if isinstance(value, list):
        arrays.append(list(path))
        return "{" + ",".join(literal(v, arrays, path + (i + 1,)) for i, v in enumerate(value)) + "}"
    if isinstance(value, dict):
        return "{" + ",".join("[" + json.dumps(k) + "]=" + literal(v, arrays, path + (k,)) for k, v in sorted(value.items())) + "}"
    if isinstance(value, str):
        if not value.isascii() or any(ord(c) < 32 and c not in "\b\f\n\r\t" for c in value):
            raise ValueError("Bundled literal facts require exact ASCII strings")
        return json.dumps(value)
    if type(value) is bool:
        return str(value).lower()
    if type(value) in (int, float):
        return json.dumps(value, allow_nan=False)
    raise ValueError("Bundled literal facts require non-null JSON values")


def validate_literal(source):
    position, look, count = 0, None, 0
    constants = set()

    def token():
        nonlocal position
        match = TOKEN.match(source, position)
        if not match:
            if source[position:].strip():
                raise ValueError("Executable token in generated literal")
            return "eof", ""
        position = match.end()
        return ("literal", match[1]) if match[1] else ("name", match[2]) if match[2] else ("punct", match[3])

    def take(expected=None):
        nonlocal look
        result, look = look or token(), None
        if expected is not None and result[1] != expected:
            raise ValueError("Generated literal grammar mismatch")
        return result

    def peek():
        nonlocal look
        if look is None:
            look = token()
        return look

    def value(depth=0):
        nonlocal count
        count += 1
        if depth > 32 or count > 2000000:
            raise ValueError("Generated literal exceeds structural bounds")
        kind, text = take()
        if kind == "literal":
            constants.add((type(json.loads(text)).__name__, json.loads(text)))
            return
        if text in ("true", "false"):
            return
        if text != "{":
            raise ValueError("Generated Lua may contain only literal constructors")
        if peek()[1] == "}":
            take("}")
            return
        while True:
            if peek()[1] == "[":
                take("[")
                key = take()
                if key[0] != "literal":
                    raise ValueError("Generated keys must be literals")
                constants.add((type(json.loads(key[1])).__name__, json.loads(key[1])))
                take("]")
                take("=")
                value(depth + 1)
            elif peek()[0] == "name" and peek()[1] in ("data", "arrays"):
                constants.add(("str", take()[1]))
                take("=")
                value(depth + 1)
            else:
                value(depth + 1)
            if peek()[1] == "}":
                take("}")
                return
            take(",")

    take("return")
    value()
    take("")
    if len(constants) > MAX_CONSTANTS:
        raise ValueError("Generated literal exceeds the native constant safety bound")
    return {"nodes": count, "literalConstants": len(constants)}


def wrapped(data):
    arrays = []
    body = literal(data, arrays)
    source = "return {data=" + body + ",arrays=" + literal(arrays, []) + "}\n"
    return source, validate_literal(source)


def string_column(values):
    offsets, size = [], 0
    for value in values:
        offsets.append(CompactData.ordinal(size))
        size += len(value)
    offsets.append(CompactData.ordinal(size))
    return {"data": "".join(values), "offsets": "".join(offsets)}


class CompactData:
    alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

    def __init__(self):
        self.scalars, self.schemas, self.array_schemas, self.nodes, self.roots = [], [], [], [], []
        self.scalar_ids, self.schema_ids, self.node_ids = {}, {}, {}
        self.count = 0
        self.from_ids, self.to_ids, self.domains, self.by_from = [], [], [], {}

    @classmethod
    def ordinal(cls, value):
        if not 0 <= value < 16777216:
            raise ValueError("Compact owned snapshot exceeds the ordinal bound")
        return "".join(cls.alphabet[(value // (64 ** shift)) % 64] for shift in (3, 2, 1, 0))

    def encode(self, value):
        if not isinstance(value, (dict, list)):
            key = (type(value).__name__, json.dumps(value, ensure_ascii=True, sort_keys=True))
            if key not in self.scalar_ids:
                self.scalars.append(value)
                self.scalar_ids[key] = len(self.scalars)
            return self.scalar_ids[key] * 2
        array = isinstance(value, list)
        keys = list(range(1, len(value) + 1)) if array else sorted(value)
        signature = (array, tuple(self.encode(key) for key in keys))
        if signature not in self.schema_ids:
            self.schemas.append(keys)
            self.array_schemas.append(array)
            self.schema_ids[signature] = len(self.schemas)
        parts = [self.ordinal(self.schema_ids[signature])]
        parts.extend(self.ordinal(self.encode(value[key - 1] if array else value[key])) for key in keys)
        packed = "".join(parts)
        if packed not in self.node_ids:
            self.nodes.append(packed)
            self.node_ids[packed] = len(self.nodes)
        return self.node_ids[packed] * 2 + 1

    def add(self, value):
        reference = self.ordinal(self.encode(value))
        if self.count % 64 == 0:
            self.roots.append(reference)
        else:
            self.roots[-1] += reference
        self.count += 1
        for target, field in ((self.from_ids, "from"), (self.to_ids, "to"), (self.domains, "domain")):
            encoded = self.ordinal(self.encode(value[field]))
            if (self.count - 1) % 64 == 0:
                target.append(encoded)
            else:
                target[-1] += encoded
        bucket = self.by_from.setdefault(value["from"], [])
        if not bucket or len(bucket[-1]) == 256:
            bucket.append(self.ordinal(self.count))
        else:
            bucket[-1] += self.ordinal(self.count)


def generate(root):
    data_root = root / "Contents/mods/KnoxAtlas/42/media/knoxatlas"
    registry = json.loads((data_root / "manifest.json").read_text())
    manifests = [m for m in registry["providers"] if m["providerId"] == PROVIDER]
    if len(manifests) != 1:
        raise ValueError("Exactly one fixed vanilla manifest is required")
    manifest = copy.deepcopy(manifests[0])
    if (manifest["adapter"] != "canonical" or manifest["accessStatus"] != "approved"
            or manifest["cache"]["retentionAllowed"] is not True
            or manifest["compatibility"] != {"builds": ["42.22.2"], "maps": [], "verified": False}
            or manifest["domains"] != ["distributions", "locations"] or len(manifest["segments"]) != PARTS * 2):
        raise ValueError("Bundled vanilla manifest changed its reviewed normalization contract")
    manifest.update(modId=MOD, sourceId=PROVIDER)
    manifest_hash = checksum(canonical(manifest))
    manifest["manifestChecksum"] = manifest_hash
    records, relations, hashes, groups = [], [], [], [{"records": [], "relations": []} for _ in range(PARTS)]
    input_digest = hashlib.sha256()
    for segment_index, segment in enumerate(manifest["segments"]):
        expected = f"media/knoxatlas/vanilla-sources-{segment_index + 1:03d}.json"
        if segment != expected:
            raise ValueError("Only fixed bundled vanilla JSON paths may be compiled")
        raw = (data_root / Path(segment).name).read_bytes()
        input_digest.update(raw)
        hashes.append(checksum(raw))
        values = json.loads(raw)
        if set(values) != {"records", "relations"}:
            raise ValueError("Bundled vanilla data changed its reviewed schema")
        group = groups[segment_index // 2]
        for raw_record in values["records"]:
            if set(raw_record) != {"id", "kind", "name", "domain", "properties"} or raw_record["domain"] not in manifest["domains"]:
                raise ValueError("Bundled record requires a new reviewed normalization rule")
            record = copy.deepcopy(raw_record)
            index = len(records) + 1
            record.update(aliases=[], claims=[{"id": f"provider:{PROVIDER}:{index}", "sourceId": PROVIDER,
                "lineageId": manifest["lineageId"], "evidence": "annotation", "applicability": "unknown",
                "certainty": "provider_snapshot", "effectiveDate": manifest["effectiveDate"],
                "conditions": {"datasetVersion": manifest["datasetVersion"]}}], sourceId=PROVIDER,
                lineageId=manifest["lineageId"], definitionSignature=manifest_hash, domains=[record["domain"]])
            records.append(record)
            group["records"].append(record)
        for relation_index, raw_relation in enumerate(values["relations"], 1):
            relation = copy.deepcopy(raw_relation)
            claim = relation["claim"]
            if set(claim) != {"certainty", "evidence"}:
                raise ValueError("Bundled relation claim requires a new reviewed normalization rule")
            claim.update(id=f"provider:{PROVIDER}:relation:{relation_index}:1", sourceId=PROVIDER,
                lineageId=manifest["lineageId"], evidence="annotation", applicability="unknown",
                conditions={"reportedEvidence": claim["evidence"]})
            relation.update(sourceId=PROVIDER, lineageId=manifest["lineageId"])
            relations.append(relation)
            group["relations"].append(relation)
    signature = manifest_hash + ":" + manifest["datasetVersion"] + ":" + ":".join(hashes)
    domains = list(dict.fromkeys(d for record in records for d in record["domains"]))
    cache = {"sourceId": PROVIDER, "signature": signature, "manifest": manifest, "records": [], "relations": [], "roads": [],
        "domains": domains, "coverage": {"state": "snapshot", "effectiveDate": manifest["effectiveDate"], "domains": domains,
            "complete": False, "unclassifiedRecords": 0}, "checkedAtMs": 0, "lastAttemptAtMs": 0, "validated": True}
    identity = {"modId": MOD, "providerId": PROVIDER, "datasetVersion": manifest["datasetVersion"],
        "manifestChecksum": manifest_hash, "signature": signature, "contentSha256": input_digest.hexdigest(),
        "recordCount": len(records), "relationCount": len(relations)}
    packed = CompactData()
    for group in groups:
        scalar_start, node_start = len(packed.scalars), len(packed.nodes)
        for relation in group.pop("relations"):
            packed.add(relation)
        group["scalars"] = packed.scalars[scalar_start:]
        group["nodeColumn"] = string_column(packed.nodes[node_start:])
        group["rootEnd"] = packed.count
    cache.pop("relations")
    cache["relationData"] = {"version": 1, "scalars": [], "schemas": packed.schemas,
        "arraySchemas": packed.array_schemas, "nodes": [], "roots": packed.roots, "count": packed.count,
        "from": packed.from_ids, "to": packed.to_ids, "domains": packed.domains, "byFrom": packed.by_from}
    outputs = {"Metadata.lua": wrapped({"identity": identity, "cache": cache})}
    for index, group in enumerate(groups, 1):
        outputs[f"Part{index:02d}.lua"] = wrapped(group)
    return outputs


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=ROOT)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    root = args.root.resolve()
    output = args.output or root / "Contents/mods/KnoxAtlas/42/media/lua/client/KnoxAtlas/BuiltinSnapshotsData"
    generated = generate(root)
    if args.check:
        for name, (source, _) in generated.items():
            if not (output / name).is_file() or (output / name).read_text() != source:
                raise ValueError("Bundled Lua cache is stale; run python3 tools/build_builtin_snapshots.py")
        if {p.name for p in output.glob("*.lua")} != set(generated):
            raise ValueError("Unexpected generated Lua cache module")
    else:
        output.mkdir(parents=True, exist_ok=True)
        for name, (source, _) in generated.items():
            (output / name).write_text(source)
    print(json.dumps({name: {"bytes": len(source), **bounds} for name, (source, bounds) in generated.items()}, sort_keys=True))


if __name__ == "__main__":
    main()
