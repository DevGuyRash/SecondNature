#!/usr/bin/env python3
"""Export bounded declarative loot facts from a developer's installed game.

No Lua, callback, game generator, or other mod is executed. The generated files
contain normalized facts and hashes, never source text or local paths.
"""

import argparse
from dataclasses import dataclass
from decimal import Decimal
import hashlib
import json
from pathlib import Path
import re


ROOT = Path(__file__).resolve().parents[1]
DEST = ROOT / "Contents/mods/KnoxAtlas/42/media/knoxatlas"
PROVIDER = "pz_base_42_21"
BUILD = "42.22.2"
EXPECTED_JAR_SHA256 = "3c4a7c5f149d784758c6fb5f8fa85f3a21d572e38bc081400e89035f8120d287"
TERMS = "https://projectzomboid.com/blog/support/terms-conditions/"
SOURCE_FILES = (
    "media/lua/server/Items/Distributions.lua",
    "media/lua/server/Items/ProceduralDistributions.lua",
    "media/lua/server/Items/SuburbsDistributions.lua",
)
MAX_FILE = 16 * 1024 * 1024
MAX_TOKENS = 2_000_000
MAX_DEPTH = 24
MAX_STRING = 16_384
SEGMENT_BYTES = 2 * 1024 * 1024
CONDITIONS = {
    "min", "max", "forceForItems", "forceForRooms", "forceForZones", "forceForTiles",
    "weightChance", "zoneRequires", "zoneDisallows", "roomTypes", "specificId",
    "containerChance", "fillRand", "ignoreZombieDensity", "isShop", "isTrash",
    "dontSpawnAmmo", "dontSpawnAmmoWithMagazines", "maxMap", "noAutoAge",
    "defaultInventoryLoot", "vehicleChance", "professionChanceInt", "outfit", "outfitMale",
    "outfitChance", "vehicle", "vehicleDistribution", "bagType", "femaleOdds", "outfitFemale",
    "cookFood", "onlyOne", "isWorn", "canBurn", "gunStorage", "stashChance", "isRotten",
}
NAME = re.compile(r"[A-Za-z_][A-Za-z_0-9]*")
ITEM = re.compile(r"[A-Za-z_0-9]+(?:\.[A-Za-z_0-9]+)?")


@dataclass(frozen=True)
class Token:
    kind: str
    value: object
    line: int


@dataclass(frozen=True)
class Unknown:
    reason: str
    line: int


@dataclass
class LuaTable:
    fields: dict

    def get(self, key, default=None):
        return self.fields.get(key, default)

    def sequence(self):
        keys = sorted(key for key in self.fields if type(key) is int and key >= 1)
        if keys != list(range(1, len(keys) + 1)):
            raise ValueError("Sparse literal array cannot establish native iteration order")
        return [self.fields[key] for key in keys]


def digest(data):
    return hashlib.sha256(data).hexdigest()


def json_bytes(value):
    return (json.dumps(value, ensure_ascii=False, allow_nan=False, sort_keys=True,
                       separators=(",", ":")) + "\n").encode("utf-8")


def read_bounded(path):
    with path.open("rb") as stream:
        value = stream.read(MAX_FILE + 1)
    if len(value) > MAX_FILE:
        raise ValueError("Source file exceeds the bounded parser limit")
    return value


def tokens(text):
    out, index, line = [], 0, 1
    while index < len(text):
        char = text[index]
        if char.isspace():
            line += char == "\n"
            index += 1
            continue
        if text.startswith("--", index):
            long = re.match(r"--\[(=*)\[", text[index:])
            if long:
                end = text.find("]" + long[1] + "]", index + len(long[0]))
                if end < 0:
                    raise ValueError("Unterminated Lua comment")
                end += len(long[1]) + 2
            else:
                end = text.find("\n", index)
                if end < 0:
                    end = len(text)
            line += text[index:end].count("\n")
            index = end
            continue
        start_line = line
        if char in "\"'":
            quote, value = char, []
            index += 1
            while index < len(text) and text[index] != quote:
                char = text[index]
                if char == "\\":
                    index += 1
                    if index >= len(text):
                        raise ValueError("Unterminated Lua string escape")
                    char = text[index]
                    escapes = {"n": "\n", "r": "\r", "t": "\t", "b": "\b", "f": "\f",
                               "v": "\v", "a": "\a", "\\": "\\", "\"": "\"", "'": "'"}
                    if char.isdigit():
                        match = re.match(r"[0-9]{1,3}", text[index:])
                        code = int(match[0])
                        if code > 255:
                            raise ValueError("Invalid Lua byte escape")
                        value.append(chr(code))
                        index += len(match[0])
                        continue
                    if char not in escapes:
                        raise ValueError("Unsupported Lua string escape")
                    value.append(escapes[char])
                else:
                    if char in "\r\n":
                        raise ValueError("Unescaped newline in Lua string")
                    value.append(char)
                index += 1
                if len(value) > MAX_STRING:
                    raise ValueError("Lua string exceeds snapshot string limit")
            if index >= len(text):
                raise ValueError("Unterminated Lua string")
            out.append(Token("string", "".join(value), start_line))
            index += 1
        else:
            long = re.match(r"\[(=*)\[", text[index:])
            number = re.match(r"(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?", text[index:])
            name = NAME.match(text, index)
            if long:
                end = text.find("]" + long[1] + "]", index + len(long[0]))
                if end < 0:
                    raise ValueError("Unterminated Lua long string")
                value = text[index + len(long[0]):end]
                if value.startswith("\n"):
                    value = value[1:]
                if len(value) > MAX_STRING:
                    raise ValueError("Lua long string exceeds snapshot limit")
                out.append(Token("string", value, start_line))
                end += len(long[1]) + 2
                line += text[index:end].count("\n")
                index = end
            elif number:
                value = Decimal(number[0])
                if not value.is_finite() or abs(value) > Decimal("1e100"):
                    raise ValueError("Literal number exceeds limit")
                out.append(Token("number", value, start_line))
                index = number.end() + index
            elif name:
                out.append(Token("name", name[0], start_line))
                index = name.end()
            else:
                out.append(Token("symbol", char, start_line))
                index += 1
        if len(out) > MAX_TOKENS:
            raise ValueError("Lua token limit exceeded")
    out.append(Token("eof", None, line))
    return out


class LiteralParser:
    def __init__(self, text):
        self.tokens = tokens(text)
        self.index = 0
        self.gaps = []

    def value(self, offset=0):
        return self.tokens[min(self.index + offset, len(self.tokens) - 1)].value

    def expect(self, value):
        if self.value() != value:
            raise ValueError("Unexpected literal table syntax at line " + str(self.tokens[self.index].line))
        self.index += 1

    def block(self):
        depth = 0
        while self.tokens[self.index].kind != "eof":
            value = self.value()
            if value in {"function", "if", "do", "repeat"}:
                depth += 1
            elif value in {"end", "until"}:
                depth -= 1
                if depth == 0:
                    self.index += 1
                    return
            self.index += 1
        raise ValueError("Unterminated unsupported Lua block")

    def unknown(self, reason):
        line = self.tokens[self.index].line
        stack = []
        while self.tokens[self.index].kind != "eof":
            value = self.value()
            if not stack and value in {",", ";", "}"}:
                break
            if value == "function":
                self.block()
                continue
            if value in {"(", "[", "{"}:
                stack.append({"(": ")", "[": "]", "{": "}"}[value])
            elif value in {")", "]", "}"}:
                if not stack or stack.pop() != value:
                    raise ValueError("Unbalanced unsupported expression")
            self.index += 1
        if stack:
            raise ValueError("Unterminated unsupported expression")
        return Unknown(reason, line)

    def literal(self, depth=0):
        if depth > MAX_DEPTH:
            raise ValueError("Lua table depth exceeds limit")
        token = self.tokens[self.index]
        if token.value == "{":
            self.index += 1
            fields, array_index = {}, 1
            while self.value() != "}":
                if self.tokens[self.index].kind == "eof":
                    raise ValueError("Unterminated literal table")
                if self.value() == "[":
                    self.index += 1
                    key = self.literal(depth + 1)
                    if isinstance(key, Decimal) and key == key.to_integral_value():
                        key = int(key)
                    if type(key) not in {str, int}:
                        raise ValueError("Unsupported table key")
                    self.expect("]")
                    self.expect("=")
                elif self.tokens[self.index].kind == "name" and self.value(1) == "=":
                    key = self.value()
                    self.index += 2
                else:
                    key = array_index
                    array_index += 1
                value = self.literal(depth + 1)
                if value is None:
                    fields.pop(key, None)
                else:
                    fields[key] = value
                if self.value() in {",", ";"}:
                    self.index += 1
                elif self.value() != "}":
                    raise ValueError("Missing literal table separator")
            self.index += 1
            value = LuaTable(fields)
        elif token.kind in {"number", "string"}:
            value = token.value
            self.index += 1
        elif token.value == "-" and self.tokens[self.index + 1].kind == "number":
            self.index += 2
            value = -self.tokens[self.index - 1].value
        elif token.value in {"true", "false", "nil"}:
            value = {"true": True, "false": False, "nil": None}[token.value]
            self.index += 1
        else:
            if token.kind == "name":
                end, path = self.index + 1, str(token.value)
                while self.tokens[end].value == "." and self.tokens[end + 1].kind == "name":
                    path += "." + str(self.tokens[end + 1].value)
                    end += 2
                if self.tokens[end].value in {",", ";", "}", "]", None}:
                    self.index = end
                    return Unknown("unresolved_table_reference:" + path, token.line)
            return self.unknown("nonliteral_expression")
        if depth > 0 and self.value() not in {",", ";", "}", "]", None}:
            return self.unknown("computed_expression")
        return value

    def declaration(self, target):
        pattern = []
        for part in target.split("."):
            if pattern:
                pattern.append(".")
            pattern.append(part)
        pattern.append("=")
        result = None
        while self.tokens[self.index].kind != "eof":
            value = self.value()
            if value in {"function", "if", "do", "repeat"}:
                self.gaps.append({"line": self.tokens[self.index].line, "reason": "unsupported_runtime_block"})
                self.block()
                continue
            actual = [self.value(offset) for offset in range(len(pattern))]
            if actual == pattern:
                self.index += len(pattern)
                if self.value() != "{":
                    raise ValueError("Required distribution initializer is not a literal table")
                result = self.literal()
            elif value in {"{", "(", "["}:
                self.unknown("unsupported_top_level_expression")
                if self.value() in {",", ";", "}"}:
                    self.index += 1
            else:
                self.index += 1
        if not isinstance(result, LuaTable):
            raise ValueError("Missing literal distribution initializer " + target)
        return result


def primitive(value):
    if isinstance(value, Decimal):
        return int(value) if value == value.to_integral_value() else float(value)
    if type(value) in {str, bool, int, float}:
        return value
    return None


def script_items(text):
    clean = re.sub(r"/\*.*?\*/|//[^\n]*", "", text, flags=re.S)
    lex = re.findall(r'"(?:\\.|[^"\\])*"|[A-Za-z_0-9]+|[{}]', clean)
    depth, module, current, items = 0, None, None, {}
    for index, token in enumerate(lex):
        if token == "module" and depth == 0 and index + 2 < len(lex) and lex[index + 2] == "{":
            module = lex[index + 1]
        elif token == "item" and depth == 1 and module and index + 2 < len(lex) and lex[index + 2] == "{":
            name = lex[index + 1]
            if ITEM.fullmatch(name) and "." not in name:
                current = module + "." + name
                items[current] = False
        elif token.lower() == "obsolete" and depth == 2 and current and index + 1 < len(lex):
            items[current] = lex[index + 1].lower() == "true"
        if token == "{":
            depth += 1
        elif token == "}":
            depth -= 1
            if depth == 1:
                current = None
            if depth == 0:
                module = None
            if depth < 0:
                raise ValueError("Unbalanced native script declaration")
    if depth:
        raise ValueError("Unterminated native script declaration")
    return items


def item_index(game):
    items, files = set(), []
    for path in sorted((game / "media/scripts").rglob("*.txt")):
        content = read_bounded(path)
        if not re.search(rb"\bitem\s+[A-Za-z_0-9]", content):
            continue
        found = script_items(content.decode("utf-8-sig"))
        if found:
            items.update(name for name, obsolete in found.items() if not obsolete)
            files.append({"path": path.relative_to(game).as_posix(), "sha256": digest(content),
                          "items": len(found), "obsoleteItems": sum(found.values())})
    names = {}
    for full in sorted(items):
        names.setdefault(full.rsplit(".", 1)[-1], []).append(full)
    return items, names, files


def identifier(kind, *parts):
    value = kind + ":" + PROVIDER + ":" + ":".join(parts)
    if len(value) > 256:
        raise ValueError("Canonical ID exceeds runtime limit")
    return value


def normalize(distributions, procedural, items, names):
    records, relations, gaps = {}, [], []
    stats = {"unresolvedItems": 0, "unresolvedProcedural": 0, "nonpositiveEntries": 0,
             "duplicateItemEntries": 0, "allFallbackContainers": 0}

    def gap(path, reason, line=None):
        entry = {"sourcePath": path, "reason": reason}
        if line is not None:
            entry["line"] = line
        gaps.append(entry)

    def inspect(value, path):
        if isinstance(value, Unknown):
            gap(path, value.reason, value.line)
        elif isinstance(value, LuaTable):
            for key, child in value.fields.items():
                inspect(child, path + "." + str(key))

    inspect(distributions, "Distributions[1]")
    inspect(procedural, "ProceduralDistributions.list")

    def conditions(value):
        return {key: primitive(value.get(key)) for key in sorted(CONDITIONS)
                if primitive(value.get(key)) is not None}

    def edge(source, target, attrs, slot):
        key = json_bytes([source, target, attrs, slot])
        relations.append({"id": identifier("relation", digest(key)[:24]), "from": source, "to": target,
                          "kind": "possible_source", "domain": "distributions", "conditions": attrs,
                          "claim": {"evidence": "possible_source", "certainty": "candidate_requires_conditions"}})

    def canonical(raw, path):
        if not isinstance(raw, str) or not ITEM.fullmatch(raw):
            stats["unresolvedItems"] += 1
            gap(path, "invalid_item_identifier")
            return None
        if "." in raw:
            resolved = raw if raw in items else None
        else:
            matches = names.get(raw, [])
            resolved = "Base." + raw if matches == ["Base." + raw] else None
        if resolved is None:
            stats["unresolvedItems"] += 1
            gap(path, "unresolved_or_ambiguous_item:" + raw)
        return resolved

    def distribution(record_id, label, table, path, attrs=None):
        records[record_id] = {"id": record_id, "kind": "distribution", "name": label,
                              "domain": "distributions", "properties": {
                                  "category": "loot_distribution", "declarative": True,
                                  "sourcePath": path, **conditions(table), **(attrs or {})}}
        for part in ("", "junk", "bags"):
            value = table if not part else table.get(part)
            if not isinstance(value, LuaTable):
                continue
            item_table = value.get("items")
            if not isinstance(item_table, LuaTable):
                continue
            item_path = path + ("." + part if part else "") + ".items"
            try:
                entries = item_table.sequence()
            except ValueError:
                gap(item_path, "sparse_item_array")
                continue
            if len(entries) % 2:
                gap(item_path, "unpaired_item_weight")
                continue
            seen_items = set()
            rolls = value.get("rolls")
            if not isinstance(rolls, Decimal):
                gap(item_path, "unknown_rolls")
            for index in range(0, len(entries), 2):
                raw, weight = entries[index:index + 2]
                if not isinstance(weight, Decimal):
                    gap(item_path + "." + str(index + 2), "nonliteral_item_weight")
                    continue
                if weight <= 0 or isinstance(rolls, Decimal) and rolls <= 0:
                    stats["nonpositiveEntries"] += 1
                    continue
                full = canonical(raw, item_path + "." + str(index + 1))
                if full:
                    if full in seen_items:
                        stats["duplicateItemEntries"] += 1
                    seen_items.add(full)
                    detail = {"nativeWeight": primitive(weight), "weightIsProbability": False,
                              "nativeEntryIndex": index + 1, "sourcePath": item_path,
                              "eligibility": "unverified", **conditions(value)}
                    if isinstance(rolls, Decimal):
                        detail["nativeRolls"] = primitive(rolls)
                    edge("item:" + full, record_id, detail, part + ":" + str(index + 1))

    for name, table in sorted(procedural.fields.items()):
        if isinstance(name, str) and isinstance(table, LuaTable):
            distribution(identifier("distribution", "procedural", name), name, table,
                         "ProceduralDistributions.list." + name)
    for room, containers in sorted(distributions.fields.items()):
        if not isinstance(room, str) or not isinstance(containers, LuaTable):
            continue
        for container, table in sorted(containers.fields.items(), key=lambda entry: str(entry[0])):
            if not isinstance(container, str) or not isinstance(table, LuaTable):
                continue
            if not any(key in table.fields for key in ("items", "procList", "junk", "bags")):
                continue
            path = "Distributions[1]." + room + "." + container
            room_id = identifier("location_class", "room", room)
            if room != "all":
                records[room_id] = {"id": room_id, "kind": "location_class", "name": room,
                                    "domain": "locations", "properties": {
                                        "targetKind": "room", "roomType": room, "selector": "room_type"}}
            else:
                stats["allFallbackContainers"] += 1
            detail = {"roomType": room, "containerType": container, "containerPresence": "unverified",
                      "eligibility": "unverified", "sourcePath": path, **conditions(containers), **conditions(table)}
            if table.get("procedural") is True:
                entries = table.get("procList")
                if not isinstance(entries, LuaTable):
                    gap(path, "unknown_procedural_list")
                    continue
                try:
                    values = entries.sequence()
                except ValueError:
                    gap(path, "sparse_procedural_list")
                    continue
                for index, entry in enumerate(values, 1):
                    if not isinstance(entry, LuaTable) or not isinstance(entry.get("name"), str):
                        gap(path, "unknown_procedural_entry")
                        continue
                    proc = entry.get("name")
                    proc_id = identifier("distribution", "procedural", proc)
                    if proc_id not in records:
                        stats["unresolvedProcedural"] += 1
                        gap(path, "unresolved_procedural:" + proc)
                        continue
                    maximum = entry.get("max")
                    if isinstance(maximum, Decimal) and maximum <= 0:
                        stats["nonpositiveEntries"] += 1
                        continue
                    if room != "all":
                        edge(proc_id, room_id, {**detail, **conditions(entry)}, index)
            else:
                record_id = identifier("distribution", "room", room, container)
                distribution(record_id, room + " / " + container, table, path,
                             {"containerType": container, "roomType": room,
                              "locationState": "unlocated" if room == "all" else "class_only"})
                if room != "all":
                    edge(record_id, room_id, detail, 0)
    stats.update({"state": "partial", "records": len(records), "relations": len(relations),
                  "distributionEntities": sum(value["kind"] == "distribution" for value in records.values()),
                  "roomClasses": sum(value["kind"] == "location_class" for value in records.values()),
                  "unsupportedFacts": len(gaps), "conditionalEligibility": "unknown",
                  "serverOverrides": "unknown", "worldPlacements": "unavailable",
                  "reason": "Literal base-game facts only. References, dynamic code, callbacks, server overrides, conditional eligibility and world placement are not evaluated."})
    return {"records": sorted(records.values(), key=lambda value: value["id"]),
            "relations": sorted(relations, key=lambda value: value["id"])}, stats, gaps


def split_segments(data):
    segments, current, size = [], {"records": [], "relations": []}, 0
    for kind in ("records", "relations"):
        for value in data[kind]:
            item_size = len(json_bytes(value))
            if size + item_size > SEGMENT_BYTES and size:
                segments.append(current)
                current, size = {"records": [], "relations": []}, 0
            current[kind].append(value)
            size += item_size
    if size:
        segments.append(current)
    if len(segments) > 128:
        raise ValueError("Snapshot exceeds runtime segment limit")
    if sum(len(json_bytes(value)) for value in segments) > 28 * 1024 * 1024:
        raise ValueError("Snapshot exceeds reserved runtime read budget")
    return segments


def export(game, output, steam_build, effective_date, expected_jar_sha256=EXPECTED_JAR_SHA256):
    jar_hash = hashlib.sha256()
    with (game / "projectzomboid.jar").open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            jar_hash.update(block)
    if jar_hash.hexdigest() != expected_jar_sha256:
        raise ValueError("Installed game JAR does not match the reviewed build identity")
    source_meta, parsed, parse_gaps = [], {}, []
    for source in SOURCE_FILES:
        content = read_bounded(game / source)
        source_meta.append({"path": source, "sha256": digest(content), "bytes": len(content)})
        if source.endswith("/SuburbsDistributions.lua"):
            continue
        parser = LiteralParser(content.decode("utf-8-sig"))
        target = "ProceduralDistributions.list" if "Procedural" in source else "distributionTable"
        parsed[target] = parser.declaration(target)
        parse_gaps.extend({"path": source, **entry} for entry in parser.gaps)
    items, names, item_files = item_index(game)
    if not items:
        raise ValueError("No native item declarations found")
    data, coverage, gaps = normalize(parsed["distributionTable"], parsed["ProceduralDistributions.list"], items, names)
    facts_hash = digest(json_bytes(data))
    generation = digest(json_bytes({"sources": source_meta, "scripts": item_files,
                                    "build": BUILD, "factsSha256": facts_hash}))[:16]
    segments = {"vanilla-sources-" + str(index).zfill(3) + ".json": json_bytes(segment)
                for index, segment in enumerate(split_segments(data), 1)}
    provider = {
        "schema": 1, "providerId": PROVIDER, "name": "Project Zomboid " + BUILD + " base distribution facts",
        "lineageId": "theindiestone:projectzomboid:" + BUILD, "datasetVersion": BUILD + "-" + generation,
        "effectiveDate": effective_date, "adapter": "canonical", "domains": ["distributions", "locations"],
        "accessStatus": "approved", "cache": {"retentionAllowed": True}, "sourceClass": "game_snapshot",
        "attribution": "Project Zomboid base-game facts, The Indie Stone. Normalized by KnoxAtlas for noncommercial modding. " + TERMS,
        "license": "Project Zomboid terms section 2.1, base-content modification and distribution for noncommercial modding. " + TERMS,
        "coordinateSpec": {"frame": "pz-world-tiles", "mapId": "unknown"},
        "compatibility": {"builds": [BUILD], "maps": [], "verified": False},
        "containsCoordinates": False, "runtimeNetwork": False,
        "segments": ["media/knoxatlas/" + name for name in segments],
    }
    provenance = {
        "schema": 1, "providerId": PROVIDER, "lineageId": provider["lineageId"],
        "build": BUILD, "steamBuild": steam_build, "effectiveDate": effective_date,
        "runtimeClasspaths": [{"path": "projectzomboid.jar", "sha256": jar_hash.hexdigest()}],
        "sources": source_meta, "itemDefinitionSources": item_files,
        "normalization": {"tool": "tools/export_vanilla_sources.py", "method": "bounded_literal_tables_no_execution",
                          "factsSha256": facts_hash, "version": 1,
                          "unqualifiedItems": "Base-prefixed only when the native script declarations have one matching full ID in Base",
                          "duplicates": "Repeated entries remain separate with native entry indices. ItemPickerJava.ExtractContainersFromLua appends an ItemPickerItem per pair. No weights are summed. Main, junk and bag arrays remain separate.",
                          "weights": "Native weights and rolls are facts, not probabilities.",
                          "locations": "One class per declared room type. No coordinates, fixture observations, container observations or all-room fallback placement."},
        "coverage": coverage, "unsupportedFacts": gaps, "unsupportedRuntimeBlocks": parse_gaps,
        "lifecycleContext": "SuburbsDistributions.lua is hashed as runtime merge context. Its functions, events, callbacks and merge behavior are not executed or reproduced.",
        "permission": {"termsUrl": TERMS, "section": "2.1", "purpose": "noncommercial Project Zomboid modding", "reviewDate": effective_date},
        "segments": [{"path": name, "sha256": digest(content), "bytes": len(content)} for name, content in segments.items()],
    }
    output.mkdir(parents=True, exist_ok=True)
    manifest_path = output / "manifest.json"
    manifest = json.loads(manifest_path.read_text()) if manifest_path.exists() else {"schema": 1, "providers": []}
    providers = [value for value in manifest["providers"] if value.get("providerId") != PROVIDER]
    manifest["providers"] = [provider, *providers]
    for name, content in segments.items():
        (output / name).write_bytes(content)
    for old in output.glob("vanilla-sources-*.json"):
        if old.name not in segments:
            old.unlink()
    (output / "vanilla-provenance.json").write_bytes(json_bytes(provenance))
    (output / "vanilla-NOTICE.txt").write_text(
        "Project Zomboid " + BUILD + " base distribution facts\n\n"
        "The provider ID pz_base_42_21 is a stable opaque identifier retained for saved source preferences. The dataset version, compatibility and provenance identify this snapshot's actual build.\n\n"
        "Project Zomboid and its base-game data belong to The Indie Stone. KnoxAtlas normalizes declarative item IDs, room types, distribution links, native weights, rolls and literal conditions for noncommercial modding.\n\n"
        "The permission basis is section 2.1 of the Project Zomboid terms, which permits changing and distributing base contents subject to the terms and normal modding restrictions.\n"
        + TERMS + "\n\n"
        "These JSON files contain normalized facts. They contain no vanilla Lua source, functions, artwork, images, map tiles, game text or third-party mod data. The developer exporter does not execute the installed game files.\n\n"
        "This snapshot is derived from the installed base game. It is not an independent external source. It describes possible distribution membership, not loot probabilities or observations. Server changes, world placement, container presence, references and dynamic conditions remain unknown. Provenance and exact input hashes are in vanilla-provenance.json.\n",
        encoding="utf-8")
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, sort_keys=True, indent=2) + "\n", encoding="utf-8")
    return {"providerId": PROVIDER, "datasetVersion": provider["datasetVersion"], "coverage": coverage,
            "segments": len(segments), "bytes": sum(map(len, segments.values())), "jarSha256": jar_hash.hexdigest()}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", type=Path, required=True, help="Installed Project Zomboid directory containing media and projectzomboid.jar")
    parser.add_argument("--output", type=Path, default=DEST)
    parser.add_argument("--steam-build", required=True)
    parser.add_argument("--effective-date", required=True)
    parser.add_argument("--expected-jar-sha256", default=EXPECTED_JAR_SHA256,
                        help="Reviewed build JAR identity; default is the verified " + BUILD + " JAR")
    args = parser.parse_args()
    if not re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", args.effective_date):
        parser.error("--effective-date must use YYYY-MM-DD")
    if not re.fullmatch(r"[0-9]{1,16}", args.steam_build):
        parser.error("--steam-build must be a Steam build identity")
    if not re.fullmatch(r"[0-9a-f]{64}", args.expected_jar_sha256):
        parser.error("--expected-jar-sha256 must be a lowercase SHA-256 digest")
    print(json.dumps(export(args.game, args.output, args.steam_build, args.effective_date,
                            args.expected_jar_sha256), sort_keys=True, indent=2))


if __name__ == "__main__":
    main()
