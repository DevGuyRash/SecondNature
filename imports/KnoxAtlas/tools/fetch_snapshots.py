#!/usr/bin/env python3
"""Refresh the reviewed Toolkit and PZwiki offline packs. No runtime network access.

Run from any directory with Python 3. The wiki revisions and paragraph selectors
are reviewed inputs. Changing them requires another content and rights review.
"""

import hashlib
from datetime import datetime, timezone
from html import unescape
from html.parser import HTMLParser
import json
from pathlib import Path
import re
import urllib.error
import urllib.parse
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
DEST = ROOT / "Contents/mods/KnoxAtlas/42/media/knoxatlas"
USER_AGENT = "KnoxAtlas-snapshot-refresh/1.0 (noncommercial offline Workshop annotations; read-only)"
MAX_RESPONSE = 2 * 1024 * 1024
MAX_TOTAL = 8 * 1024 * 1024
TOOLKIT_POLICY = "https://knoxtoolkit.com/sources/"
WIKI_POLICY = "https://pzwiki.net/wiki/PZwiki:Copyrights"
CC_LICENSE = "https://creativecommons.org/licenses/by-nc-sa/3.0/"
CC_TEXT = CC_LICENSE + "legalcode.txt"
TOOLKIT_NOTICE = """Knox Toolkit attributed JSON reuse grant

Credit: Knox Toolkit, https://knoxtoolkit.com
Source notice: https://knoxtoolkit.com/sources/
JSON license field: facts; credit knoxtoolkit.com

The JSON tables in /data/traits.json, /data/occupations.json, /data/skills.json
and /data/meta.json are free to download and reuse, as long as you credit
Knox Toolkit with a link to knoxtoolkit.com.

These terms cover Knox Toolkit's compilation and original effect descriptions.
Project Zomboid and its game data belong to The Indie Stone. Some facts derive
from PZwiki. Shared facts do not provide independent corroboration.

KnoxAtlas converts the named tables to plaintext reference annotations and
retains facts, descriptions, source-build metadata, attribution, and hashes.
No artwork, map tiles, source code, or other website datasets are included.
The published notice contains no numerical retention expiry or request quota.
This is a notice of the publisher's grant, not a general software license.
"""
TOOLKIT_URLS = {name: "https://knoxtoolkit.com/data/" + name + ".json"
                for name in ("meta", "traits", "occupations", "skills")}
WIKI_PAGES = (
    (106, "Claw Hammer", 1536499, ("A '''hammer'''",)),
    (2838, "Carpentry", 1638547, ("'''Carpentry'''", "The carpentry experience is obtained")),
    (3362, "Muldraugh", 1640083, ("'''Muldraugh'''",)),
    (7989, "Fuel", 1639203, ("'''Fuel'''",)),
    (10501, "Mechanics", 1687041, ("'''Mechanics'''", "The mechanics skill allows")),
    (10651, "Vehicle", 2020265, ("'''Vehicles'''", "A vehicle can be refueled")),
    (11343, "Rosewood", 1640553, ("'''Rosewood'''",)),
    (11401, "Louisville", 1549701, ("Louisville has many districts", "Note that intra-city")),
)
WIKI_URL = "https://pzwiki.net/w/api.php?" + urllib.parse.urlencode({
    "action": "query", "prop": "revisions", "rvprop": "ids|timestamp|content",
    "rvslots": "main", "revids": "|".join(str(row[2]) for row in WIKI_PAGES),
    "format": "json", "formatversion": "2",
})
ALLOWED_URLS = frozenset([TOOLKIT_POLICY, WIKI_POLICY, CC_TEXT, WIKI_URL, *TOOLKIT_URLS.values()])
TOOLKIT_KEYS = {
    "traits": {"cost", "kind", "exclusive", "xp_boosts", "free_with"},
    "occupations": {"points", "xp_boosts", "free_traits"},
    "skills": {"category", "xp_per_level", "xp_total_10", "book_multipliers"},
}


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        raise ValueError("Redirect refused for " + req.full_url)


class TextOnly(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.parts = []
        self.hidden = 0

    def handle_starttag(self, tag, attrs):
        if tag in {"script", "style"}:
            self.hidden += 1

    def handle_endtag(self, tag):
        if tag in {"script", "style"}:
            self.hidden = max(0, self.hidden - 1)

    def handle_data(self, data):
        if not self.hidden:
            self.parts.append(data)


def plaintext(value):
    parser = TextOnly()
    parser.feed(value)
    return re.sub(r"\s+", " ", " ".join(parser.parts)).strip()


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def validate_json(value, depth=0):
    if depth > 24:
        raise ValueError("Source JSON exceeds nesting limit")
    if isinstance(value, str):
        if len(value) > 600000 or any(ord(c) < 32 and c not in "\r\n\t" for c in value):
            raise ValueError("Source JSON contains an oversized or control-bearing string")
    elif isinstance(value, list):
        if len(value) > 10000:
            raise ValueError("Source JSON array exceeds limit")
        for item in value:
            validate_json(item, depth + 1)
    elif isinstance(value, dict):
        for key, item in value.items():
            validate_json(key, depth + 1)
            validate_json(item, depth + 1)


def json_bytes(value):
    return (json.dumps(value, ensure_ascii=False, allow_nan=False, sort_keys=True, indent=2) + "\n").encode()


def wiki_plaintext(value):
    value = re.sub(r"<!--.*?-->", "", value, flags=re.S)
    value = re.sub(r"<[^>]*>", "", value)
    value = re.sub(r"\[\[(?:File|Image):.*?\]\]", "", value, flags=re.S | re.I)
    value = re.sub(r"\{\{ll\|([^{}]*)\}\}", lambda m: m[1].split("|")[-1], value)
    value = value.replace("{{Key|mouse|right}}", "").replace("{{Key|E}}", "E")
    value = re.sub(r"\[\[([^\[\]]+)\]\]", lambda m: m[1].split("|")[-1], value)
    value = unescape(re.sub(r"'{2,5}", "", value))
    value = re.sub(r"\s+", " ", value).strip()
    value = re.sub(r"\s+([.,;:!?])", r"\1", value)
    if any(token in value for token in ("{{", "}}", "[[", "]]", "<", ">", "{|", "|}")):
        raise ValueError("Unreviewed markup in selected wiki paragraph")
    if not value or len(value) > 4096:
        raise ValueError("Invalid selected wiki paragraph")
    return value


def wiki_records(response):
    pages = response.get("query", {}).get("pages", [])
    if len(pages) != len(WIKI_PAGES):
        raise ValueError("Wiki response differs from the eight reviewed pages")
    by_id = {page["pageid"]: page for page in pages}
    records = []
    for pageid, title, revid, selectors in WIKI_PAGES:
        page = by_id[pageid]
        revision = page["revisions"][0]
        if page["title"] != title or revision["revid"] != revid:
            raise ValueError("Wiki identity differs from the reviewed revision")
        slot = revision["slots"]["main"]
        if slot["contentmodel"] != "wikitext":
            raise ValueError("Wiki content model changed")
        content = slot["content"]
        cleaned = re.sub(r"<!--.*?-->\r?\n?", "", content, flags=re.S)
        cleaned = re.sub(r"</?translate[^>]*>", "", cleaned)
        paragraphs = []
        for selector in selectors:
            if cleaned.count(selector) != 1:
                raise ValueError("Wiki selector is missing or ambiguous for " + title)
            selected = cleaned.split(selector, 1)[1].split("\n\n", 1)[0]
            text = wiki_plaintext(selector + selected)
            if title == "Muldraugh":
                text = text.split(". ", 1)[0] + "."
            paragraphs.append(text)
        build = re.search(r"\{\{Page version\|([^}|]+)", content)
        records.append({
            "pageid": pageid, "title": title, "revid": revid,
            "aliases": {"Claw Hammer": ["Hammer"], "Vehicle": ["Vehicles", "Refueling"]}.get(title, []),
            "description": " ".join(paragraphs),
            "url": "https://pzwiki.net/w/index.php?oldid=" + str(revid),
            "historyUrl": "https://pzwiki.net/w/index.php?title=" + urllib.parse.quote(title) + "&action=history",
            "revisionTimestamp": revision["timestamp"],
            "upstreamBuild": build[1] if build else "unknown",
            "applicability": "unknown", "contentSha256": sha256(content.encode()),
            "attribution": "PZwiki contributors, " + title,
            "license": "CC BY-NC-SA 3.0", "licenseUrl": CC_LICENSE,
            "changes": "Selected gameplay paragraphs. Removed markup, templates, images, and links. Muldraugh shortened to its first sentence.",
        })
    return records


def manifest(provider_id, name, lineage, version, attribution, license_name, adapter, segment, date):
    return {
        "schema": 1, "providerId": provider_id, "name": name, "lineageId": lineage,
        "datasetVersion": version, "effectiveDate": date,
        "attribution": attribution, "license": license_name, "accessStatus": "approved",
        "cache": {"retentionAllowed": True},
        "coordinateSpec": {"frame": "pz-world-tiles", "floorField": "z", "mapId": "active_world"},
        "compatibility": {"builds": [], "verified": False, "maps": []},
        "adapter": adapter, "segments": ["media/knoxatlas/" + segment],
        "containsCoordinates": False, "sourceClass": "annotation", "runtimeNetwork": False,
    }


def refresh():
    opener = urllib.request.build_opener(NoRedirect())
    provenance = []
    total = 0

    def fetch(url, is_json=False):
        nonlocal total
        if url not in ALLOWED_URLS:
            raise ValueError("URL is outside the fixed snapshot allowlist")
        request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT, "Accept": "application/json" if is_json else "text/plain, text/html"})
        with opener.open(request, timeout=30) as response:
            raw = response.read(MAX_RESPONSE + 1)
        total += len(raw)
        if len(raw) > MAX_RESPONSE or total > MAX_TOTAL:
            raise ValueError("Snapshot fetch byte budget exceeded")
        provenance.append({"url": url, "bytes": len(raw), "sha256": sha256(raw)})
        if is_json:
            value = json.loads(raw, parse_constant=lambda value: (_ for _ in ()).throw(ValueError("Non-finite JSON")))
            validate_json(value)
            return value
        return raw.decode("utf-8")

    toolkit_policy = plaintext(fetch(TOOLKIT_POLICY))
    wiki_policy_html = fetch(WIKI_POLICY)
    wiki_policy = plaintext(wiki_policy_html)
    if not all(fragment in toolkit_policy for fragment in (
        "free to download and reuse", "credit Knox Toolkit with a link", "our compilation and the effect descriptions")):
        raise ValueError("KnoxToolkit reuse notice requires another review")
    if not all(fragment in wiki_policy for fragment in (
        "except for developer-owned images, art, and lore", "CC BY-NC-SA 3.0", "unless otherwise stated")):
        raise ValueError("PZwiki copyright policy requires another review")
    policy_revision = re.search(r'"wgRevisionId":(\d+)', wiki_policy_html)
    if not policy_revision or int(policy_revision[1]) != 1156861:
        raise ValueError("PZwiki copyright revision requires another review")
    legalcode = fetch(CC_TEXT)
    if "Attribution-NonCommercial-ShareAlike 3.0 Unported" not in legalcode:
        raise ValueError("Unexpected Creative Commons license text")
    metadata = fetch(TOOLKIT_URLS["meta"], True)
    records = []
    counts = {}
    for family in ("traits", "occupations", "skills"):
        table = fetch(TOOLKIT_URLS[family], True)
        if table["license"] != "facts; credit knoxtoolkit.com":
            raise ValueError("Toolkit JSON license changed")
        rows = table["data"]
        if not isinstance(rows, list) or not 1 <= len(rows) <= 1000:
            raise ValueError("Toolkit table record limit exceeded")
        counts[family] = len(rows)
        for row in rows:
            name = plaintext(row["name"])
            key = row.get("slug", row.get("id"))
            if not isinstance(key, str) or not re.fullmatch(r"[\w-]{1,128}", key):
                raise ValueError("Invalid Toolkit record identity")
            description = row.get("effect_our_words")
            if description:
                description = plaintext(description)
            elif family == "occupations":
                description = "Occupation reference. Starting points: " + str(row["points"]) + "."
            else:
                description = "Skill reference. Category: " + plaintext(row["category"]) + "."
            properties = {key: row[key] for key in TOOLKIT_KEYS[family] if key in row and row[key] is not None}
            properties.update({"description": description, "referenceType": family,
                               "sourceBuildDate": metadata["built"],
                               "sourceScriptBuild": metadata["game_scripts_version"],
                               "sourceCodeBuild": metadata["game_code_version"],
                               "url": TOOLKIT_URLS[family],
                               "factLineage": "Project Zomboid game data and some PZwiki facts. Not independent corroboration.",
                               "applicability": "unknown"})
            aliases = row.get("ids", [row["id"]] if "id" in row else [])
            records.append({"id": "reference:knoxtoolkit." + family + "." + key,
                            "kind": "reference", "name": name, "aliases": aliases,
                            "properties": properties})
    if len({record["id"] for record in records}) != len(records):
        raise ValueError("Duplicate Toolkit record identity")
    wiki = wiki_records(fetch(WIKI_URL, True))
    toolkit_version = metadata["built"] + "-" + sha256(json_bytes(records))[:12]
    wiki_version = "reviewed-" + sha256(json_bytes(wiki))[:16]
    toolkit_manifest = manifest("knoxtoolkit", "KnoxToolkit references", "pz-game-and-pzwiki", toolkit_version,
                                "Knox Toolkit, https://knoxtoolkit.com . Compilation and original effect descriptions. Game facts belong to The Indie Stone; some facts derive from PZwiki.",
                                "KnoxToolkit attributed JSON reuse grant, https://knoxtoolkit.com/sources/", "canonical", "toolkit.json", metadata["built"])
    toolkit_manifest["upstreamBuilds"] = [metadata["game_scripts_version"], metadata["game_code_version"]]
    toolkit_manifest["upstreamLineageIds"] = ["pz-game", "pzwiki"]
    wiki_manifest = manifest("pzwiki", "PZwiki reviewed annotations", "pzwiki", wiki_version,
                             "PZwiki contributors, https://pzwiki.net . Per-article revision and history links in pzwiki.json. Edited plaintext excerpts under CC BY-NC-SA 3.0.",
                             "CC BY-NC-SA 3.0, " + CC_LICENSE, "wiki_export", "pzwiki.json",
                             max(page["revisionTimestamp"] for page in wiki)[:10])
    wiki_manifest["upstreamBuilds"] = sorted({page["upstreamBuild"] for page in wiki})
    wiki_manifest["upstreamLineageIds"] = ["pzwiki"]
    retained = []
    registry_path = DEST / "manifest.json"
    if registry_path.is_file():
        registry = json.loads(registry_path.read_text(encoding="utf-8"))
        if registry.get("schema") != 1 or not isinstance(registry.get("providers"), list):
            raise ValueError("Existing provider registry has an unsupported shape")
        retained = [provider for provider in registry["providers"]
                    if provider.get("providerId") not in {"knoxtoolkit", "pzwiki"}]
    files = {
        "toolkit.json": json_bytes({"records": records}), "pzwiki.json": json_bytes({"pages": wiki}),
        "manifest.json": json_bytes({"schema": 1, "providers": [toolkit_manifest, wiki_manifest, *retained]}),
        "licenses/CC-BY-NC-SA-3.0.txt": legalcode.encode(),
        "licenses/KnoxToolkit.txt": TOOLKIT_NOTICE.encode(),
        "NOTICE.txt": ("KnoxAtlas offline snapshot notices\n\n"
                       "toolkit.json: Knox Toolkit compilation and original descriptions.\n"
                       "Credit https://knoxtoolkit.com . Reuse grant at https://knoxtoolkit.com/sources/ .\n"
                       "See licenses/KnoxToolkit.txt. Game data belongs to The Indie Stone.\n\n"
                       "pzwiki.json: PZwiki contributors. Selected gameplay paragraphs converted to plaintext.\n"
                       "Markup, templates, links, and images removed. Muldraugh shortened to its first sentence.\n"
                       "Per-article titles, revision URLs, history links, and changes remain in pzwiki.json.\n"
                       "These adapted annotations remain under CC BY-NC-SA 3.0. Commercial use is not permitted.\n"
                       "https://creativecommons.org/licenses/by-nc-sa/3.0/ . See licenses/CC-BY-NC-SA-3.0.txt.\n"
                       "https://pzwiki.net/wiki/PZwiki:Copyrights . No developer art, images, or lore included.\n"
                       "The license supplies no warranties. Preserve the attribution, license, and change notices.\n\n"
                       "Toolkit and PZwiki share some game and PZwiki lineage.\n"
                       "These two files have no coordinates, floors, current world observations, or verified build compatibility.\n"
                       "Other providers keep their own notices and provenance beside this file.\n"
                       "Original KnoxAtlas code remains the user's copyright. No software license is selected here.\n").encode(),
        "provenance.json": json_bytes({"schema": 1, "userAgent": USER_AGENT, "requests": provenance,
                                      "rightsCheckedOn": datetime.now(timezone.utc).date().isoformat(),
                                      "toolkitMetadata": metadata, "toolkitExportCounts": counts,
                                      "wikiReviewedRevisions": [{key: page[key] for key in ("pageid", "title", "revid", "revisionTimestamp", "upstreamBuild", "contentSha256")} for page in wiki],
                                      "wikiCopyrightPolicyRevision": 1156861,
                                      "scope": "Toolkit and PZwiki refresh only. Shared wiki and game lineage does not establish independent corroboration. Other installed providers are retained.",
                                      "transformation": "Toolkit named JSON tables converted to reference annotations. Wiki reviewed gameplay paragraphs converted to plaintext. No assets, coordinates, code, or developer quotations retained."}),
    }
    for name, body in files.items():
        limit = 65536 if name == "manifest.json" else 8388608
        if len(body) > limit:
            raise ValueError("Pack file exceeds runtime limit: " + name)
    hashes = {}
    hash_path = DEST / "hashes.json"
    if hash_path.is_file():
        previous = json.loads(hash_path.read_text(encoding="utf-8"))
        if previous.get("schema") != 1 or previous.get("algorithm") != "sha256" or not isinstance(previous.get("files"), dict):
            raise ValueError("Existing file hash registry has an unsupported shape")
        for name in previous["files"]:
            if not re.fullmatch(r"[A-Za-z0-9_./-]+", name) or ".." in Path(name).parts or Path(name).is_absolute():
                raise ValueError("Unsafe retained hash path")
            if name not in files:
                body = (DEST / name).read_bytes()
                hashes[name] = {"sha256": sha256(body), "bytes": len(body)}
    hashes.update({name: {"sha256": sha256(body), "bytes": len(body)} for name, body in files.items()})
    files["hashes.json"] = json_bytes({"schema": 1, "algorithm": "sha256", "files": hashes})
    for name, body in files.items():
        path = DEST / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(body)
    return {"providers": len([toolkit_manifest, wiki_manifest, *retained]), "toolkitRecords": len(records), "toolkitTables": counts, "wikiPages": len(wiki), "datasetHashes": hashes}


if __name__ == "__main__":
    try:
        print(json.dumps(refresh(), sort_keys=True, indent=2))
    except (ValueError, KeyError, TypeError, urllib.error.URLError) as error:
        raise SystemExit("Snapshot refresh failed: " + str(error)) from error
