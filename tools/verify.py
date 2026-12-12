"""Build first, then check contracts in Lua 5.1 and optionally installed Kahlua."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time

from build import MOD_ID, ROOT, VERSION_PATTERN, build


def fingerprint() -> str:
    digest = hashlib.sha256()
    # The builder copies the top-level licence into the ZIP too.
    paths = [ROOT / "LICENSE"]
    for directory in ("mods", "tests", "tools", "workshop", ".github"):
        paths.extend(sorted((ROOT / directory).rglob("*")))
    for path in paths:
        # (Build output of the lab, which `sn-lab facts --check` writes while verify runs, is not source: tools/lab/target.)
        if path.is_file() and "__pycache__" not in path.parts and path.relative_to(ROOT).parts[:3] != ("tools", "lab", "target"):
            digest.update(path.relative_to(ROOT).as_posix().encode())
            digest.update(path.read_bytes())
    return digest.hexdigest()


def check(evidence: Path, name: str, command: list[str], *, cwd: Path = ROOT, env=None, timeout: int = 180) -> dict:
    started = time.monotonic()
    log = evidence / f"{name}.log"
    # A spec's own selector (run one test of a spec by hand) must never reach a run that is judged by its exit status.
    env = {key: value for key, value in (os.environ if env is None else env).items() if key != "SN_MAP_TEST_ONLY"}
    with log.open("w", encoding="utf-8") as output:
        result = subprocess.run(command, cwd=cwd, env=env, stdout=output, stderr=subprocess.STDOUT, timeout=timeout)
    passed = result.returncode == 0
    # A spec that skipped what it exists to check (the game's own files were not given) did not check it: said as skipped.
    skipped = passed and name_skips(log)
    print(f"{name}: {'PASS' if passed else 'FAIL'}{' (skipped: ' + skipped + ')' if skipped else ''}", flush=True)
    result_row = {"name": name, "passed": passed, "exitCode": result.returncode,
                  "elapsedSeconds": round(time.monotonic() - started, 3), "log": str(log)}
    if skipped:
        result_row["skipped"] = skipped
    return result_row


def name_skips(log: Path) -> str:
    """The first line of a log that says a case was not run for want of the game's files, or ''."""
    try:
        for line in log.read_text(encoding="utf-8", errors="replace").splitlines():
            if line.startswith("SKIP ") and ("media folder" in line or "was not run" in line):
                return line[:120]
    except OSError:
        pass
    return ""


# Core suites under tests/core/, named by package and service; they run in both lanes.
CORE_SUITES = tuple(("core-lang-" + name, "core/lang/" + name + ".lua")
                    for name in ("safe", "num", "sort", "tables", "text", "geom", "json", "counts")) + (
    ("core-runtime-log", "core/runtime/log.lua"), ("core-runtime-clock", "core/runtime/clock.lua"),
    ("core-runtime-hooks", "core/runtime/hooks.lua"), ("core-runtime-work", "core/runtime/work.lua"),
    ("core-runtime-features", "core/runtime/features.lua"), ("core-runtime-boot", "core/runtime/boot.lua"),
    ("core-data-store", "core/data/store.lua"), ("core-data-owner", "core/data/owner.lua"),
    ("core-data-state", "core/data/state.lua"), ("core-data-settings", "core/data/settings.lua"), ("core-data-versioned", "core/data/versioned.lua"),
    ("core-body-body", "core/body/body.lua"), ("core-body-presence", "core/body/presence.lua"),
    ("core-body-control", "core/body/control.lua"), ("core-body-actions", "core/body/actions.lua")) + tuple(
    ("core-safety-" + name.replace("_", "-"), "core/safety/" + name + ".lua")
    for name in ("model", "assess", "sound", "sense", "threat", "danger", "ladder")) + tuple(
    ("core-ui-" + name, "core/ui/" + name + ".lua") for name in ("theme", "menu", "toast", "kit", "rows", "dialog", "banner"))


# UI part 2: the item card (the former item card's suites, at their new paths), the section API, the HUD frame and markers.
CORE_SUITES += tuple(("core-ui-" + name.replace("_", "-"), "core/ui/" + name + ".lua") for name in (
    "tooltip_card", "tooltip_card_fluids", "tooltip_card_food", "tooltip_card_independence", "tooltip_card_misc",
    "tooltip_card_reading", "tooltip_card_rows", "tooltip_card_weapons", "tooltip_card_wearables", "tooltip_lines",
    "tooltip_sections", "tooltip_hook", "tooltip_game", "hud", "marker"))

# World and Items: the services Autopilot and Logistics share (tests/core/world, tests/core/items), in both lanes.
CORE_SUITES += tuple(("core-world-" + name.replace("_", "-"), "core/world/" + name + ".lua") for name in ("places", "buildings", "access", "vehicles", "hints", "user", "memory")) + tuple(
    ("core-items-" + name.replace("_", "-"), "core/items/" + name + ".lua") for name in ("wants", "container_key", "capacity", "watch", "recipes", "transfer", "find", "find_scan", "loans", "name"))

# Logistics: the module's suites under tests/logistics/, in both lanes (stock_pour_stacks reads the game's own Lua and runs with it below).
LOGISTICS_SUITES = tuple(("logistics-" + name.replace("_", "-"), "logistics/" + name + ".lua") for name in (
    "app", "area_picker", "auto_needs", "auto_put_away", "carry", "categories", "consume_menu", "container_focus", "dispenser",
    "flow", "game_windows", "job_bar", "job_engine", "jobs", "labels_describe", "locations", "matching", "menus", "native",
    "navigation", "needs_inventory", "object_menu", "places", "pouring", "pour_inventory", "pour_menu", "pour_stacks", "recovery",
    "review", "routing", "selection", "setups", "spotted", "storage_page", "storage_view", "survey", "til_full", "ui_actions",
    "windows", "world", "world_fluids", "app_setups"))
# The module contract lists the client tree with find, so it runs in the plain lane only (as the module contract of Autopilot does).
# These read the game's own Mod Options code (or its Lua), so with --game they are given the game's media folder in both lanes.
LOGISTICS_GAME_MEDIA = ("logistics/review.lua", "logistics/storage_page.lua", "logistics/windows.lua")
LOGISTICS_PLAIN_SUITES = (("logistics-module-contract", "logistics/module_contract.lua"),)
# Map: the module's specs under tests/map/ (one Lua process each, run from the repository root), named by file without ".lua".
# Each spec is a check in the plain lane (`lua5.1 tests/map/<name>.lua`) and, with --game, in the native lane (the Kahlua runner
# KahluaCheck with script `map/<name>.lua`), by map_suites below. The three tables sit with the list so that one place says how
# a spec runs.
MAP_SUITES = (
    "access_sightings", "catalog_context", "evidence", "explain_keys",
    "export_whitelist", "final_reviews", "harness", "hypothesis_generations",
    "index_partitions", "install_off", "review_fixes", "save_followup", "lab_b1_bugs", "lab_b1_fixes", "lab_b2_fixes",
    "lab_b3_fixes", "lab_b3_rows", "lab_b4_fixes", "lab_b5_fixes",
    "lab_b6_fixes", "lab_b7_departure", "lab_b7_fixes", "lab_b7_more",
    "lab_b7_streets", "lab_b8_fixes", "lab_b9a_fixes", "lab_b9a_ui",
    "lab_oracle", "loot", "map_provenance", "memory",
    "memory_journal", "module_env", "others", "package_independent",
    "packs_ledger", "perf_frames", "perf_memory_watch", "perf_search_loot",
    "perf_trip", "plan_reviews", "privacy", "revisit_restock",
    "roads_guidance", "route_display_steps", "route_fuel_dusk", "route_oracle",
    "route_planning", "route_turns", "route_turns_menu", "save_generations",
    "save_kahlua_pairs", "scale", "search_gaps", "search_query",
    "search_scopes", "settings_profiles", "stable_sort", "store_files",
    "tidy_defects", "trip_navigate", "ui_menus", "ui_navigate_rows",
    "ui_no_pause", "ui_search_field", "ui_sort_order", "util_json",
    "watch_doors_progress", "wording",
)
# Seconds a spec may run where the default (180, see check) is too short: {"spec_name": seconds}.
MAP_TIMEOUTS = {
    # About 12 minutes in the plain lane (three cases replay a 10,000-point route frame by frame under an instruction clock of
    # 4,000 instructions a millisecond, counted with debug.sethook); the native lane runs the cases without that count in about 70 s.
    "route_display_steps": 1800,
}
# Specs that need io, os or the debugger (the game's Kahlua has none of them): plain lane only.
MAP_PLAIN_ONLY = frozenset(("memory", "scale", "ui_no_pause", "wording"))
# Specs that read the game's own Lua: they are given the game's media folder (an argument in the plain lane, the reference
# folder in the native one).
MAP_GAME_SPECS = frozenset(("lab_b3_fixes", "memory", "roads_guidance"))

# Defense (tests/defense): the unit suites of the module, in both lanes. The weapon suite reads the game's own
# Lua, so it runs only with --game (and its native run takes the game's media folder as the reference root). The arena has
# its own runners: LuaJIT in the portable lane when luajit is installed, the game's interpreter in the native lane.
DEFENSE_SUITES = tuple(("defense-" + name.replace("_", "-"), "defense/" + name + ".lua") for name in (
    "brain", "climb", "combat", "endurance", "gait", "hide_sense", "hide_tactics", "kill_history", "motor", "options", "planner", "ring",
    "rollout", "route", "score", "sim", "sound", "status", "trigger", "budget", "controller", "module", "tactics", "frame", "rung"))

# The item card reads the game and nothing else: its files name no other mod, ask which mods are active, or read a mod's
# globals or text keys. tooltip_card_independence checks what the card shows; these check the source that could change it.
# (The module's own paths, SecondNature/Core/..., are not another mod.)
CARD_DIR = ROOT / "mods/SecondNature/common/media/lua/client/SecondNature/Core/UI"
CARD_FILES = tuple(CARD_DIR / ("Tooltip/" + name + ".lua") for name in (
    "Bait", "Catalog", "Formulas", "Links", "Slots", "Stats", "Card", "Lines", "Sections")) + (CARD_DIR / "Tooltip.lua",)
# The four former mods' names. This list is the only place they are written (the checks below, and the tests of those checks,
# take them from here).
FORMER_NAMES = ("AutoMindful", "LootBox", "ZedWatch", "KnoxAtlas")
FORMER_NAME = re.compile(r"auto\s?-?mindful|loot\s?-?box|zed\s?-?watch|knox\s?-?atlas", re.IGNORECASE)
MOD_NAMES = [re.compile(pattern) for pattern in (
    r"getActivatedMods", r"AllInfo", r"ShelfAware", r"\bNH_", r"NutritionHelper", r"LootSense", r"SecondNature",
    r"Second Nature", r"Shelf Aware", r"NeatInventory", r"NeatUI", r"NInv|Ninv", r"(?<![a-z])ninv",
    ) + tuple(re.escape(name) for name in FORMER_NAMES)]
OWN_PATHS = re.compile(r"SecondNature/Core/[A-Za-z/]*")


# No former mod's name appears anywhere in the repository (code, tests, tools, docs, the Workshop page, art, licence, CI),
# except in what is history: the release notes, the research, this file's own list of names and git.
FORMER_NAME_SKIP = ("docs/releases", "docs/research", "tools/verify.py", "tools/lab/target", "__pycache__")


def repository_files(root: Path) -> list[str]:
    """Every file git tracks or would track under `root`, as posix paths: the tree itself, not a list of folders."""
    listing = subprocess.run(["git", "ls-files", "--cached", "--others", "--exclude-standard", "-z"], cwd=root, capture_output=True, check=True).stdout
    return sorted({name for name in listing.decode("utf-8", errors="replace").split("\0") if name and (root / name).is_file()})


def former_name_findings(root: Path, files: list[str]) -> tuple[list[str], int]:
    """The findings and the count of files read. A file's path is checked before its contents are, so an empty or binary file
    with a former name in its path is found too."""
    found, scanned = [], 0
    for relative in files:
        if any(relative == skip or relative.startswith(skip + "/") or skip in relative.split("/") for skip in FORMER_NAME_SKIP):
            continue
        scanned += 1
        if FORMER_NAME.search(relative):
            found.append(f"{relative}: the path names a former mod")
        data = (root / relative).read_bytes()
        if b"\0" in data[:4096]:
            continue
        for number, line in enumerate(data.decode("utf-8", errors="replace").splitlines(), 1):
            if FORMER_NAME.search(line):
                found.append(f"{relative}:{number}: {line.strip()}")
    if not scanned:
        found.append("no file was scanned")
    return found, scanned


def former_names(evidence: Path) -> dict:
    started = time.monotonic()
    found, scanned = former_name_findings(ROOT, repository_files(ROOT))
    log = evidence / "former-names.log"
    log.write_text("\n".join(found or [f"No former mod's name is in any of the {scanned} files outside docs/releases, docs/research and this checker."]) + "\n", encoding="utf-8")
    print(f"former-names: {'PASS' if not found else 'FAIL'}", flush=True)
    return {"name": "former-names", "passed": not found, "exitCode": 1 if found else 0,
            "elapsedSeconds": round(time.monotonic() - started, 3), "log": str(log)}


# Every document under docs/ is reachable from docs/index.md through relative links, every relative link in docs/, the README and
# AGENTS.md points at a file or folder that exists, and every folder of documents has an index.md.
DOC_LINK = re.compile(r"\]\(([^)\s]+)\)")
DOC_CODE = re.compile(r"```.*?```|`[^`\n]*`", re.DOTALL)


HEADING = re.compile(r"^ {0,3}#{1,6}[ \t]+(.+?)[ \t]*#*[ \t]*$")
FENCE = re.compile(r"^ {0,3}(```|~~~)")


def heading_anchors(text: str) -> set[str]:
    """The anchors GitHub gives a page's headings: the text lower-cased, markup and punctuation dropped (letters, digits,
    underscores and hyphens stay), spaces made hyphens, a repeated heading numbered -1, -2 ..."""
    anchors, seen, fenced = set(), {}, False
    for line in text.splitlines():
        if FENCE.match(line):
            fenced = not fenced
            continue
        found = None if fenced else HEADING.match(line)
        if not found:
            continue
        heading = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", found.group(1))
        heading = re.sub(r"<[^>]+>", "", heading).replace("`", "").replace("*", "")
        slug = re.sub(r"[^\w\- ]", "", heading.lower(), flags=re.UNICODE).replace(" ", "-")
        count = seen.get(slug, 0)
        seen[slug] = count + 1
        anchors.add(slug if count == 0 else f"{slug}-{count}")
    return anchors


def link_problems(page: Path, root: Path, reached: set | None = None, todo: list | None = None) -> list[str]:
    """What is wrong with the relative links of one page: a missing file or folder, a #fragment that is no heading of its
    destination (or of the page itself). The pages a link reaches are added to `todo` when it is given."""
    problems = []
    for target in DOC_LINK.findall(DOC_CODE.sub("", page.read_text(encoding="utf-8"))):
        if re.match(r"[a-z][a-z0-9+.-]*:", target):
            continue
        name, _, fragment = target.partition("#")
        path = page if not name else (page.parent / name).resolve()
        label = page.relative_to(root).as_posix()
        if not path.exists():
            problems.append(f"{label}: broken link {target}")
            continue
        if fragment and path.suffix == ".md" and fragment not in heading_anchors(path.read_text(encoding="utf-8")):
            problems.append(f"{label}: no heading {fragment!r} in {path.relative_to(root).as_posix()} ({target})")
        if todo is not None and path.suffix == ".md" and path not in reached:
            todo.append(path)
    return problems


def doc_findings(root: Path) -> tuple[list[str], int]:
    docs = root / "docs"
    pages = sorted(docs.rglob("*.md"))
    found, reached, todo = [], set(), [docs / "index.md"]
    while todo:
        page = todo.pop()
        if page in reached:
            continue
        reached.add(page)
        found += link_problems(page, root, reached, todo)
    for extra in (root / "README.md", root / "AGENTS.md"):
        if extra.exists():
            found += link_problems(extra, root)
    found += [f"{page.relative_to(root)}: not reachable from docs/index.md" for page in pages if page not in reached]
    found += [f"{folder.relative_to(root)}: no index.md" for folder in sorted({page.parent for page in pages}) if not (folder / "index.md").exists()]
    return found, len(pages)


def docs_links(evidence: Path) -> dict:
    started = time.monotonic()
    found, count = doc_findings(ROOT)
    log = evidence / "docs-links.log"
    log.write_text("\n".join(found or [f"All {count} documents are reachable from docs/index.md, every link and #fragment resolves and every folder has an index.md."]) + "\n", encoding="utf-8")
    print(f"docs-links: {'PASS' if not found else 'FAIL'}", flush=True)
    return {"name": "docs-links", "passed": not found, "exitCode": 1 if found else 0,
            "elapsedSeconds": round(time.monotonic() - started, 3), "log": str(log)}


def card_names_no_mod(evidence: Path) -> dict:
    started = time.monotonic()
    found = []
    for path in CARD_FILES:
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            if any(pattern.search(OWN_PATHS.sub("", line)) for pattern in MOD_NAMES):
                found.append(f"{path.relative_to(ROOT)}:{number}: {line.strip()}")
    log = evidence / "card-names-no-mod.log"
    log.write_text("\n".join(found or [f"No other mod is named in the {len(CARD_FILES)} item card files."]) + "\n", encoding="utf-8")
    print(f"card-names-no-mod: {'PASS' if not found else 'FAIL'}", flush=True)
    return {"name": "card-names-no-mod", "passed": not found, "exitCode": 1 if found else 0,
            "elapsedSeconds": round(time.monotonic() - started, 3), "log": str(log)}



# Defense logs through the core only and depends on the core only: no print, no file of its own, no other module's files, no
# direct event subscription (Hooks installs them), and no former mod's name.
DEFENSE_DIR = ROOT / "mods/SecondNature/common/media/lua/client/SecondNature/Defense"
DEFENSE_FORBIDDEN = [(re.compile(pattern), why) for pattern, why in (
    (r"(?<![\w.])print\s*\(", "print: log through Core/Runtime/Log"),
    (r"getFileWriter|getFileReader", "a file of its own: Core/Data/Store and Core/Runtime/Log own files"),
    (r"SecondNature/(Autopilot|Logistics|Map)/", "another module's files"),
    (r"\bEvents\.", "an event subscription outside Core/Runtime/Hooks"),
    (r"zw-lab", "a former mod's name"))]


def defense_source(evidence: Path) -> dict:
    started = time.monotonic()
    found, files = [], sorted(DEFENSE_DIR.glob("*.lua"))
    for path in files:
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            code = line.split("--", 1)[0]
            for pattern, why in DEFENSE_FORBIDDEN:
                if pattern.search(code):
                    found.append(f"{path.relative_to(ROOT)}:{number}: {why}: {line.strip()}")
    log = evidence / "defense-source.log"
    log.write_text("\n".join(found or [f"The {len(files)} Defense files log, store and subscribe through the core only."]) + "\n", encoding="utf-8")
    print(f"defense-source: {'PASS' if not found else 'FAIL'}", flush=True)
    return {"name": "defense-source", "passed": not found, "exitCode": 1 if found else 0,
            "elapsedSeconds": round(time.monotonic() - started, 3), "log": str(log)}


# Logic the core owns is written once: no module spells a core helper again. A line that does is a failure. An exception is a file
# ("Core/Lang/Num.lua": the helper itself) or one site ("Map/Route.lua::sqrt(dx * dx": the lines of that file holding the text),
# each with its reason beside it.
SSOT_DIR = ROOT / "mods/SecondNature/common/media/lua/client/SecondNature"
_NUM = r"-?\d+(?:\.\d+)?"
_TERM = r"[\w.]+(?:\[[\w.]+\])?"
_PCALL_GAME_CALL = re.compile(r"pcall\(function\(\) return [\w.]+:\w+\([^()]*\) end\)")
_PCALL_STATUS = re.compile(r"local\s+\w+\s*(?:,\s*\w+\s*)?=\s*pcall\(|\bif\s+(?:not\s+)?pcall\(|\band\s+pcall\(|\bnot\s+pcall\(")
_CLAMP_START = re.compile(r"math\.max\(\s*(" + _NUM + r")\s*,\s*math\.min\(\s*(" + _NUM + r")\s*,|math\.min\(\s*(" + _NUM + r")\s*,\s*math\.max\(\s*(" + _NUM + r")\s*,")


def _unused_status(code: str) -> bool:
    """A protected call of one game method whose outcome is only a value: its status is not read."""
    return bool(_PCALL_GAME_CALL.search(code)) and not _PCALL_STATUS.search(code)


def _clamps(code: str) -> bool:
    """math.max(L, math.min(H, x)) or math.min(H, math.max(L, x)) with number literals L <= H, and nothing else inside the outer call."""
    for start in _CLAMP_START.finditer(code):
        low, high = (start.group(1), start.group(2)) if start.group(1) is not None else (start.group(4), start.group(3))
        if float(low) > float(high):
            continue
        depth, index = 0, start.end()
        while index < len(code):
            if code[index] in "([{":
                depth += 1
            elif code[index] in ")]}":
                if depth == 0:
                    break
                depth -= 1
            index += 1
        if re.match(r"\s*\)\s*\)", code[index:]):
            return True
    return False


SSOT_FORBIDDEN = (
    (re.compile(r"tonumber\(tostring\("), "a Java number is read with Num.of", ("Core/Lang/Num.lua",)),
    (re.compile(r"getTimestampMs"), "the wall clock is Clock.wallMs", ("Core/Runtime/Clock.lua",)),
    (re.compile(r"(\w[\w.]*) == math\.huge or \1 == -math\.huge|math\.abs\(\w[\w.]*\) < math\.huge"), "a finite number is tested with Num.finite or Num.number", ("Core/Lang/Num.lua",)),
    (re.compile(r"local function (?:dist|clamp|clamp01|lower|trimSpace)\("), "distance is Geom.dist, clamping Num.clamp, lower case Text.lower",
     ("Core/UI/Kit/Window.lua::local function clamp(",     # its bounds can cross: the lower one wins, which Num.clamp does not say
      "Core/UI/Tooltip/Card.lua::local function clamp",   # the card's own screen clamps are written as lambdas of two bounds
      "Core/Lang/Sort.lua::local function lower(")),      # a comparison of two values, not a text function
    (lambda code: _clamps(code), "clamping between two numbers is Num.clamp", ("Core/Lang/Num.lua",)),
    (lambda code: _unused_status(code), "a game call that may throw is Safe.call (a protected call whose status is used is fine: `local ok, line = pcall(...)`)", ()),
    (re.compile(r"sqrt\(\s*(" + _TERM + r")\s*\*\s*\1\s*\+\s*(" + _TERM + r")\s*\*\s*\2\s*\)|sqrt\(\s*\(([^()]*)\)\s*\^\s*2\s*\+\s*\(([^()]*)\)\s*\^\s*2\s*\)"),
     "the length of an offset is Geom.hypot (Defense binds it once: local hypot = Geom.hypot), a distance only compared is Geom.hypot2 against its square",
     ("Core/Lang/Geom.lua", "Map/Route.lua::d = sqrt(dx * dx + dy * dy)")),  # the one memoised distance tests/map/scale.lua counts
    (re.compile(r"getNum(?:Chasing|VeryClose|Visible)Zombies"), "the engine's zombie counts are Danger.counts and Danger.chasing", ("Core/Safety/Danger.lua", "Core/Runtime/Log.lua::get(source, ")),
    (re.compile(r"getRoomDef"), "the room definition of a square is Places.roomDef", ("Core/World/Places.lua", "Map/Watch.lua::room:getRoomDef()")),
    (re.compile(r"local function roomOf\("), "the room of a square is Places.roomDef", ("Core/World/Places.lua", "Autopilot/SurvivalRoute.lua::local function roomOf(")),
    (re.compile(r"getCurrentSquare[^\n]{0,40} or [^\n]{0,40}getSquare"), "the square a character stands on is Places.standing", ("Core/World/Places.lua", "Core/Runtime/Log.lua::get(player, ")),
    (re.compile(r"getItemDisplayName"), "the name of a kind of item is Name.ofType, of an item Name.of", ("Core/Items/Name.lua",)),
    (re.compile(r":getDisplayName\(\)"), "an item's name is Name.of (a script's or a fluid's own name is read on its own)",
     ("Map/Recipes.lua::thing:getDisplayName()", "Map/Defs.lua::f:getDisplayName()", "Map/Items.lua::script:getDisplayName()",
      "Autopilot/Treat.lua::script:getDisplayName()", "Core/Items/Name.lua")),
    (re.compile(r"gsub\(\s*[\"'](?:%\.\?)?0\+\$[\"']|gsub\(\s*[\"']\(%\.[^\"']*\)0\+\$[\"']"), "a number without its trailing zeros is Text.decimal",
     ("Core/Lang/Text.lua", "Core/UI/Tooltip/Formulas.lua::string.format(\"%0\" .. places")),  # Java DecimalFormat's half-even places, zero-padded
    (re.compile(r"for (\w+), (\w+) in pairs\(([\w.]+)\) do ([\w.]+)\[\1\] = \2 end"), "copying or merging fields is Tables.assign or Tables.shallow", ("Core/Lang/Tables.lua",)),
    (re.compile(r"EngineErrorTexture"), "whether a texture is usable is Theme.usable, its name Theme.textureName", ("Core/UI/Theme.lua",)),
)


def _allowed(relative: str, line: str, allowed: tuple) -> bool:
    for entry in allowed:
        path, _, snippet = entry.partition("::")
        if path == relative and (not snippet or snippet in line):
            return True
    return False


def ssot_findings(directory: Path, forbidden=SSOT_FORBIDDEN) -> tuple[list[str], int]:
    """The findings and the count of Lua files read: the check fails when it read none. Comments are not code; a long-bracket
    comment is cut as well, its lines being dropped between `--[[` and `]]`."""
    found, files, long_comment = [], sorted(directory.rglob("*.lua")), False
    for path in files:
        relative = path.relative_to(directory).as_posix()
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            if long_comment:
                long_comment = "]]" not in line
                continue
            if re.search(r"--\[=*\[", line) and "]]" not in line:
                long_comment = True
            code = line.split("--", 1)[0]
            for pattern, why, allowed in forbidden:
                if (pattern(code) if callable(pattern) else pattern.search(code)) and not _allowed(relative, line, allowed):
                    found.append(f"{relative}:{number}: {why}: {line.strip()}")
    if not files:
        found.append(f"no Lua file under {directory}")
    return found, len(files)


def ssot_source(evidence: Path) -> dict:
    started = time.monotonic()
    found, count = ssot_findings(SSOT_DIR)
    log = evidence / "ssot-source.log"
    log.write_text("\n".join(found or [f"None of the {count} Lua files spells a core helper again."]) + "\n", encoding="utf-8")
    print(f"ssot-source: {'PASS' if not found else 'FAIL'}", flush=True)
    return {"name": "ssot-source", "passed": not found, "exitCode": 1 if found else 0,
            "elapsedSeconds": round(time.monotonic() - started, 3), "log": str(log)}


# Every text key the card asks the game for must be one the game has. A key is a string given to one of the card's text
# functions, in any quotes or long brackets, or any string that starts like the game's own keys; a key built with ".." can
# only have its prefix checked, which must begin at least one game key. A key from another mod's translation files is in
# neither place. Lua is read by a small lexer so that comments are skipped and every kind of string is seen.
TEXT_CALLERS = {"getText", "getTextOrNull", "text", "localized", "readingText", "message"}
KEY_SHAPE = re.compile(r"^[A-Za-z]+_[A-Za-z0-9_]*$")
# The keys the card builds with `..` (a game key per kind of thing: a fire mode, a fluid, an animal group), each by its fixed start. A
# built key whose start is not listed here fails, so a new dynamic key is a decision made here, not a pass because some game key
# happens to start alike; a listed start must still begin at least one game key.
DYNAMIC_PREFIXES = {"Tooltip_food_", "Fluid_Poison_", "Tooltip_item_", "Farming_Month_", "ContextMenu_FireMode_", "Tooltip_weapon_",
                    "IGUI_Animal_Group_", "IGUI_AnimalType_", "Tooltip_compass_", "IGUI_ItemCat_", "IGUI_SearchMode_Categories_", "Sandbox_"}


def lua_tokens(text: str) -> list:
    """Strings, names and the .. operator of Lua source with its line, comments dropped."""
    tokens, i, line = [], 0, 1
    while i < len(text):
        c = text[i]
        if c == "\n":
            line += 1
            i += 1
        elif c.isspace():
            i += 1
        elif text.startswith("--", i):
            long = re.match(r"--\[(=*)\[", text[i:])
            if long:
                end = text.find("]" + long.group(1) + "]", i)
                end = len(text) if end < 0 else end + len(long.group(1)) + 2
                line += text.count("\n", i, end)
                i = end
            else:
                end = text.find("\n", i)
                i = len(text) if end < 0 else end
        elif c in "\"'":
            j, value = i + 1, []
            while j < len(text) and text[j] != c:
                if text[j] == "\\":
                    value.append(text[j + 1:j + 2])
                    j += 2
                else:
                    value.append(text[j])
                    j += 1
            tokens.append(("str", "".join(value), line))
            i = j + 1
        elif c == "[" and re.match(r"\[=*\[", text[i:]):
            equals = re.match(r"\[(=*)\[", text[i:]).group(1)
            start = i + len(equals) + 2
            end = text.find("]" + equals + "]", start)
            end = len(text) if end < 0 else end
            tokens.append(("str", text[start:end], line))
            line += text.count("\n", i, end)
            i = end + len(equals) + 2
        elif text.startswith("..", i):
            tokens.append(("op", "..", line))
            i += 2
        elif c.isalpha() or c == "_":
            j = i
            while j < len(text) and (text[j].isalnum() or text[j] == "_"):
                j += 1
            tokens.append(("name", text[i:j], line))
            i = j
        else:
            tokens.append(("op", c, line))
            i += 1
    return tokens


def card_text_keys(evidence: Path, game: Path) -> dict:
    started = time.monotonic()
    translations = game / "media/lua/shared/Translate/EN"
    keys = set()
    for path in translations.rglob("*"):
        if path.is_file():
            keys.update(re.findall(r'^\s*"([^"]+)"\s*:', path.read_text(encoding="utf-8", errors="replace"), re.M))
    # The game's own families of keys (Tooltip_, IGUI_, ...), not a lone word that happens to start one.
    sizes = {}
    for key in keys:
        sizes[key.split("_")[0]] = sizes.get(key.split("_")[0], 0) + 1
    families = {prefix for prefix, size in sizes.items() if size >= 50}
    missing, unchecked = [], []
    for path in CARD_FILES:
        tokens = lua_tokens(path.read_text(encoding="utf-8"))
        for index, (kind, value, line) in enumerate(tokens):
            if kind != "str":
                continue
            # Any string given to a text function is a key, whether it is called f("x"), f 'x', f "x" or f [[x]];
            # elsewhere only a string that starts like the game's own keys is taken for one.
            before = tokens[index - 2:index]
            called = (index >= 1 and tokens[index - 1][0] == "name" and tokens[index - 1][1] in TEXT_CALLERS) or (
                len(before) == 2 and before[1][:2] == ("op", "(") and before[0][0] == "name" and before[0][1] in TEXT_CALLERS)
            if not called and not (KEY_SHAPE.match(value) and value.split("_")[0] in families):
                continue
            built = index + 1 < len(tokens) and tokens[index + 1][:2] == ("op", "..")
            where = f"{path.relative_to(ROOT)}:{line}: {value}"
            if built:
                unchecked.append(where)
                if value not in DYNAMIC_PREFIXES:
                    missing.append(where + " (a key built at run time whose start is not in DYNAMIC_PREFIXES)")
                elif not any(known.startswith(value) for known in keys):
                    missing.append(where + " (no game key begins with it)")
            elif value not in keys:
                missing.append(where)
    log = evidence / "card-text-keys.log"
    lines = [f"{len(keys)} game keys read from {translations}"]
    lines += ["MISSING " + entry for entry in missing]
    lines += ["PREFIX (built with .., each begins a game key) " + entry for entry in unchecked]
    log.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"card-text-keys: {'PASS' if not missing else 'FAIL'}", flush=True)
    return {"name": "card-text-keys", "passed": not missing, "exitCode": 1 if missing else 0,
            "elapsedSeconds": round(time.monotonic() - started, 3), "log": str(log)}


# Map's suites, one check per spec in a lane. Plain lane: map_suites(evidence, lua). Native lane (--game): map_suites(evidence, lua,
# native=(java, classpath, game, env)), where the Kahlua runner is run with the game folder as its working directory.
def map_suites(evidence: Path, lua: str, specs=None, *, game: Path | None = None, native=None) -> list[dict]:
    checks = []
    for name in MAP_SUITES if specs is None else specs:
        timeout = MAP_TIMEOUTS.get(name, 180)
        label = name.replace("_", "-")
        if native is None:
            command = [lua, f"tests/map/{name}.lua"]
            if game and name in MAP_GAME_SPECS:
                command.append(str(game / "media"))
            checks.append(check(evidence, "map-" + label, command, timeout=timeout))
        elif name not in MAP_PLAIN_ONLY:
            java, classpath, game_folder, env = native
            reference = str(game_folder / "media") if name in MAP_GAME_SPECS else "-"
            checks.append(check(evidence, "native-map-" + label, [str(java), "-Xmx512m", "-Djava.awt.headless=true", "-cp", classpath,
                "KahluaCheck", str(ROOT), reference, f"map/{name}.lua"], cwd=game_folder, env=env, timeout=timeout))
    return checks


# The source checks (tools/source_checks.py for the whole mod, tools/map_checks.py and tools/worldcalls.py for the Map folder):
# each reads the Lua and its data files and writes only its log in the evidence folder. With --game they also compare the
# lists they keep with the installed game (its Lua, javap of its jar).
def run_source_checks(evidence: Path, game: Path | None) -> list[dict]:
    import map_checks
    import source_checks as whole
    import worldcalls

    def world_calls() -> list[str]:
        problems = []
        if game and set(worldcalls.generate(game)) != set(worldcalls.load()):
            problems.append("tools/world-mutators.txt is not what this game build gives: run python3 tools/worldcalls.py --game DIR --write-mutators")
        worldcalls.check(problems.append)
        return problems

    results = [whole.run(evidence, name, found()) for name, found in (
        ("source-syntax", whole.syntax_problems), ("source-globals-created", whole.created_problems),
        ("source-globals-read", whole.read_problems), ("source-requires", whole.require_problems), ("source-text-keys", whole.text_problems),
        ("map-boundaries", lambda: map_checks.boundary_problems(real=True)), ("map-live-objects", lambda: map_checks.live_problems(real=True)),
        ("map-console-and-privacy", lambda: map_checks.console_problems(map_checks.map_files(), real=True)),
        ("map-test-markers", lambda: map_checks.marker_problems(map_checks.map_files())), ("map-world-calls", world_calls))]
    if game:
        results += [whole.run(evidence, name, found()) for name, found in (
            ("source-game-globals", lambda: whole.game_problems(game)), ("map-game-assets", lambda: map_checks.game_problems(game)),
            ("map-restock-mechanics", lambda: map_checks.mechanics_problems(game)))]
    return results


def checkout_sha() -> str | None:
    try:
        result = subprocess.run(["git", "rev-parse", "--verify", "HEAD^{commit}"], cwd=ROOT,
                                capture_output=True, timeout=10)
    except (OSError, subprocess.TimeoutExpired):
        return None
    sha = result.stdout.strip()
    return sha.decode("ascii") if result.returncode == 0 and re.fullmatch(rb"(?:[0-9a-f]{40}|[0-9a-f]{64})", sha) else None


def package_identity(archive: Path) -> dict[str, str]:
    manifest_path = archive.with_name("manifest.json")
    for path in (archive, manifest_path):
        if path.is_symlink() or not path.is_file():
            raise ValueError("Package file is missing or not a regular file: " + path.name)
    raw_manifest = manifest_path.read_bytes()
    manifest = json.loads(raw_manifest)
    version = manifest.get("version") if isinstance(manifest, dict) else None
    if not isinstance(version, str) or not re.fullmatch(VERSION_PATTERN, version) or (
            manifest.get("id") != MOD_ID or archive.name != f"{MOD_ID}-{version}.zip"):
        raise ValueError("Package manifest version or ID does not match the archive name")
    digest = hashlib.sha256()
    with archive.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    archive_sha = digest.hexdigest()
    if archive_sha != manifest.get("archiveSha256"):
        raise ValueError("Package archive SHA256 does not match the manifest")
    return {"id": MOD_ID, "version": version, "archiveSha256": archive_sha,
            "manifestSha256": hashlib.sha256(raw_manifest).hexdigest()}


def package_readback(evidence: Path, archive: Path, expected: dict[str, str]) -> tuple[dict, dict[str, str] | None]:
    started = time.monotonic()
    log = evidence / "package-readback.log"
    try:
        package = package_identity(archive)
        if package != expected:
            raise ValueError("Package archive or manifest changed after build")
    except (OSError, ValueError) as failure:
        package = None
        detail = str(failure)
    else:
        detail = "Retained archive and manifest match the verified build."
    passed = package is not None
    log.write_text(detail + "\n", encoding="utf-8")
    print(f"package-readback: {'PASS' if passed else 'FAIL'}", flush=True)
    return {"name": "package-readback", "passed": passed, "exitCode": 0 if passed else 1,
            "elapsedSeconds": round(time.monotonic() - started, 3), "log": str(log)}, package


def verify(evidence: Path, game: Path | None, lifestyle: Path | None, tag: str | None = None,
           autoall: Path | None = None) -> bool:
    evidence = evidence.expanduser().resolve()
    evidence.mkdir(parents=True, exist_ok=False)
    checkout_before = checkout_sha()
    source_before = fingerprint()
    archive = build(evidence / "package", tag)
    package_before = package_identity(archive)
    lua = shutil.which("lua5.1")
    if not lua:
        raise RuntimeError("Lua 5.1 (lua5.1) is required")
    reference_root = None
    references = {}
    if lifestyle:
        reference_root = lifestyle.expanduser().resolve() / "common/media"
        for name in ("perks.txt", "lua/client/Helper/HSMng.lua", "lua/client/ISMeditation/ZenWellnessContextMenu.lua",
                     "lua/shared/TimedActions/LSMeditateAction.lua", "lua/shared/TimedActions/LSYogaAction.lua",
                     "lua/client/ISMeditation/Mindfulness.lua", "lua/client/LSMoodleManager.lua", "lua/client/ZLSUpdate.lua"):
            references[name] = hashlib.sha256((reference_root / name).read_bytes()).hexdigest()
    command = [lua, "tests/autopilot/contracts.lua"]
    if reference_root:
        command.append(str(reference_root))
    checks = [check(evidence, "portable-contracts", command)]
    checks.append(card_names_no_mod(evidence))
    checks.append(former_names(evidence))
    checks.append(docs_links(evidence))
    checks += run_source_checks(evidence, game.expanduser().resolve() if game else None)
    checks.append(defense_source(evidence))
    checks.append(ssot_source(evidence))
    if lifestyle:
        checks.append(check(evidence, "lifestyle-wellness-source", [sys.executable, "tools/extract_wellness_facts.py",
            str(lifestyle.expanduser().resolve()), "--check",
            "mods/SecondNature/common/media/lua/client/SecondNature/Autopilot/WellnessFacts.lua"]))
    for name, script in (("lifestyle-care-journey", "autopilot/lifestyle_care_journey.lua"),
                         ("lifestyle-restroom", "autopilot/restroom_care.lua"), ("lifestyle-hygiene", "autopilot/hygiene_care.lua"),
                         ("ui-contracts", "autopilot/ui.lua"), ("log-contracts", "autopilot/log.lua"), ("regressions", "autopilot/regressions.lua"), ("recovery-steward", "autopilot/recovery_steward.lua"), ("first-aid", "autopilot/first_aid.lua"), ("nutrition", "autopilot/nutrition.lua"), ("food-hover", "autopilot/food_hover.lua"), ("bag-park", "autopilot/bag_park.lua"), ("spans", "autopilot/spans.lua"), ("autocook", "autopilot/autocook.lua"), ("rejoin", "autopilot/rejoin.lua"), ("moodle-clock", "autopilot/moodle_clock.lua"), ("care-menu", "autopilot/care_menu.lua"), ("hud-regions", "autopilot/hud_regions.lua"), ("hud", "autopilot/hud.lua"), ("hud-studio", "autopilot/hud_studio.lua"), ("skill-decay", "autopilot/skill_decay.lua"), ("health-panel", "autopilot/health_panel.lua"), ("countdowns", "autopilot/countdowns.lua"), ("dressings", "autopilot/dressings.lua"), ("boil", "autopilot/boil.lua"), ("fire-fuel", "autopilot/fire_fuel.lua"), ("no-lifestyle", "autopilot/no_lifestyle.lua"), ("coexist", "autopilot/coexist.lua"), ("kitchen", "autopilot/kitchen.lua"), ("diet", "autopilot/diet.lua"), ("diet-need", "autopilot/diet_need.lua"), ("relief-end", "autopilot/relief_end.lua"), ("decision-status", "autopilot/decision_status.lua"), ("registry", "autopilot/registry.lua"), ("reloading", "autopilot/reloading.lua"), ("books", "autopilot/books.lua"), ("firearms", "autopilot/firearms.lua"), ("training-cycle", "autopilot/training_cycle.lua"), ("plan-cycle", "autopilot/plan_cycle.lua"), ("plans", "autopilot/plans.lua"), ("exercise", "autopilot/exercise.lua"), ("movement", "autopilot/movement.lua"), ("chores", "autopilot/chores.lua"), ("craft-kit", "autopilot/craft_kit.lua"), ("craft", "autopilot/craft.lua"), ("mechanics", "autopilot/mechanics.lua"), ("roaming", "autopilot/roaming.lua"), ("stations-chores", "autopilot/stations_chores.lua"), ("first-aid-practice", "autopilot/first_aid_practice.lua"), ("stations-craft", "autopilot/stations_craft.lua"), ("inventing", "autopilot/inventing.lua"),
                         ("training-scheduler-integration", "autopilot/training_scheduler_integration.lua"),
                         ("tier-targets", "autopilot/tier_targets.lua"), ("tier-options", "autopilot/tier_options.lua"),
                         ("wellness-provider", "autopilot/wellness_provider.lua"),
                         ("tier-goals-integration", "autopilot/tier_goals_integration.lua"), ("tier-one-shot-witness", "autopilot/tier_one_shot_witness.lua"),
                         ("hunger-relief", "autopilot/hunger_relief.lua"), ("hunger-prerequisite", "autopilot/hunger_prerequisite.lua"), ("starving", "autopilot/starving.lua"), ("practice-care", "autopilot/practice_care.lua"), ("practice-care-integration", "autopilot/practice_care_integration.lua"),
                         ("recovery-mode", "autopilot/recovery_mode.lua"), ("smarter-recovery", "autopilot/smarter_recovery.lua"), ("strict-recovery-tier", "autopilot/strict_recovery_tier.lua"), ("idle", "autopilot/idle.lua"), ("sleep-healing", "autopilot/sleep_healing.lua"), ("walking-handoff", "autopilot/walking_handoff.lua"),
                         ("progress-contracts", "autopilot/progress.lua"),
                         ("skills-pane-contracts", "autopilot/skills_pane.lua"), ("yoga-bar-contracts", "autopilot/yoga_bar.lua"),
                         ("wellness-guide-contracts", "autopilot/wellness.lua"), ("zen-moodle", "autopilot/zen_moodle.lua"),
                         ("module-contract", "autopilot/module_contract.lua"),
                         ("consumable-contracts", "autopilot/consumables.lua"), ("supply-policy-contracts", "autopilot/supply_policy.lua"),
                         ("water-source-contracts", "autopilot/water_sources.lua"), ("fluid-transfer-contracts", "autopilot/fluid_transfers.lua"),
                         ("pain-policy", "autopilot/pain_care.lua"), ("pain-supplies", "autopilot/pain_supplies.lua"),
                         ("pain-journey", "autopilot/pain_journey.lua"), ("nearby-contracts", "autopilot/nearby.lua"), ("nearby-memory", "autopilot/nearby_memory.lua"), ("scan-autopilot", "autopilot/scan_autopilot.lua"),
                         ("places", "autopilot/places.lua"), ("places-trip", "autopilot/places_trip.lua"),
                         ("outdoors", "autopilot/outdoors.lua"), ("outdoors-trip", "autopilot/outdoors_trip.lua"), ("forecast", "autopilot/forecast.lua"),
                         ("shared-actions", "autopilot/shared_actions.lua"), ("shelter", "autopilot/shelter.lua"), ("receipt-durable", "autopilot/receipt_durable.lua"), ("survivor-state", "autopilot/survivor_state.lua"), ("receipt-origin", "autopilot/receipt_origin.lua"), ("grid-square", "autopilot/grid_square.lua")) + CORE_SUITES + LOGISTICS_SUITES + LOGISTICS_PLAIN_SUITES + DEFENSE_SUITES:
        suite = [lua, "tests/" + script]
        if game and script in ("autopilot/water_sources.lua", "autopilot/fluid_transfers.lua", "autopilot/tier_options.lua", "autopilot/sleep_healing.lua", "autopilot/shared_actions.lua",
                                  "core/data/settings.lua", "core/data/versioned.lua", "core/runtime/boot.lua") + LOGISTICS_GAME_MEDIA:
            suite.append(str(game.expanduser().resolve() / "media"))
        elif game and reference_root and script == "autopilot/hygiene_care.lua":
            suite.extend((str(game.expanduser().resolve() / "media"), str(reference_root)))
        elif reference_root and script in ("autopilot/progress.lua", "autopilot/restroom_care.lua", "autopilot/training_scheduler_integration.lua", "autopilot/tier_targets.lua", "autopilot/zen_moodle.lua"):
            suite.append(str(reference_root))
        checks.append(check(evidence, name, suite))
    if reference_root:
        native_effects = [lua, "tests/autopilot/mindfulness_native.lua", str(reference_root)]
        if game:
            native_effects.append(str(game.expanduser().resolve() / "media"))
        checks.append(check(evidence, "lifestyle-mindfulness-effects", native_effects))
    checks.append(check(evidence, "card-check-contracts", [sys.executable, "-m", "unittest", "discover", "-s", "tests", "-p", "test_card_checks.py"]))
    checks += map_suites(evidence, lua, game=game.expanduser().resolve() if game else None)
    checks.append(check(evidence, "source-check-contracts", [sys.executable, "-m", "unittest", "discover", "-s", "tests", "-p", "test_source_checks.py"]))
    checks.append(check(evidence, "map-check-contracts", [sys.executable, "-m", "unittest", "discover", "-s", "tests", "-p", "test_map_checks.py"]))
    checks.append(check(evidence, "map-regex-fuzz", [sys.executable, "tools/fuzz_regex.py", "--quiet"]))
    checks.append(check(evidence, "map-bench-selftest", [sys.executable, "tools/bench.py", "--selftest"]))
    checks.append(check(evidence, "verify-check-contracts", [sys.executable, "-m", "unittest", "discover", "-s", "tests", "-p", "test_verify_checks.py"]))
    checks.append(check(evidence, "release-contracts", [sys.executable, "-m", "unittest", "discover", "-s", "tests", "-p", "test_release.py"]))
    checks.append(check(evidence, "build-recovery", [sys.executable, "-m", "unittest", "discover", "-s", "tests", "-p", "test_build_recovery.py"]))
    if shutil.which("luajit"):
        checks.append(check(evidence, "defense-arena-luajit", [shutil.which("luajit"), "tests/defense/arena/run.lua"], timeout=1800))
    else:
        print("defense-arena-luajit: SKIPPED (luajit is not installed; the native lane plays the arena)", flush=True)
        checks.append({"name": "defense-arena-luajit", "passed": True, "skipped": "luajit is not installed",
                       "exitCode": 0, "elapsedSeconds": 0, "log": ""})
    native_scope = "not requested"
    if game:
        game = game.expanduser().resolve()
        checks.append(card_text_keys(evidence, game))
        checks.append(check(evidence, "stock-native-aim-stop", [lua, "tests/autopilot/stock_aim.lua", str(game / "media")]))
        checks.append(check(evidence, "stock-scout-route-outcome", [lua, "tests/autopilot/stock_route_outcome.lua", str(game / "media")]))
        checks.append(check(evidence, "stock-interject", [lua, "tests/autopilot/stock_interject.lua", str(game / "media")]))
        checks.append(check(evidence, "stock-takeover", [lua, "tests/autopilot/stock_takeover.lua", str(game / "media")]))
        if autoall:
            checks.append(check(evidence, "stock-autoall-reload", [lua, "tests/autopilot/autoall_reload.lua",
                str(game / "media"), str(autoall.expanduser().resolve())]))
        checks.append(check(evidence, "stock-menu", [lua, "tests/autopilot/stock_menu.lua", str(game / "media")]))
        checks.append(check(evidence, "stock-reload", [lua, "tests/autopilot/stock_reload.lua", str(game / "media")]))
        checks.append(check(evidence, "stock-exercise", [lua, "tests/autopilot/stock_exercise.lua", str(game / "media")]))
        checks.append(check(evidence, "stock-chores", [lua, "tests/autopilot/stock_chores.lua", str(game / "media")]))
        checks.append(check(evidence, "stock-craft", [lua, "tests/autopilot/stock_craft.lua", str(game / "media")]))
        checks.append(check(evidence, "stock-mechanics", [lua, "tests/autopilot/stock_mechanics.lua", str(game / "media")]))
        checks.append(check(evidence, "stock-roaming", [lua, "tests/autopilot/stock_roaming.lua", str(game / "media")]))
        checks.append(check(evidence, "stock-stations-chores", [lua, "tests/autopilot/stock_stations_chores.lua", str(game / "media")]))
        checks.append(check(evidence, "stock-first-aid-practice", [lua, "tests/autopilot/stock_first_aid_practice.lua", str(game / "media")]))
        checks.append(check(evidence, "stock-stations-craft", [lua, "tests/autopilot/stock_stations_craft.lua", str(game / "media")]))
        checks.append(check(evidence, "stock-books", [lua, "tests/autopilot/stock_books.lua", str(game / "media")]))
        checks.append(check(evidence, "stock-pain-action", [lua, "tests/autopilot/stock_pain.lua", str(game / "media")]))
        checks.append(check(evidence, "stock-supply-loans", [lua, "tests/autopilot/stock_supply_loans.lua", str(game / "media")]))
        checks.append(check(evidence, "stock-care-ownership", [lua, "tests/autopilot/stock_care_ownership.lua", str(game / "media")]))
        checks.append(check(evidence, "stock-skills-pane", [lua, "tests/autopilot/stock_skills_pane.lua", str(game / "media")]))
        checks.append(check(evidence, "stock-core-body-actions", [lua, "tests/core/body/stock_actions.lua", str(game / "media")]))
        checks.append(check(evidence, "stock-core-body-actions-kahlua-lookup",
                            [lua, "tests/core/body/stock_actions.lua", str(game / "media"), "--kahlua-queue-lookup"]))
        checks.append(check(evidence, "stock-logistics-pour-stacks", [lua, "tests/logistics/stock_pour_stacks.lua", str(game / "media")]))
        checks.append(check(evidence, "defense-weapon", [lua, "tests/defense/weapon.lua", str(game / "media")]))
        java, jar = game / "jre64/bin/java", game / "projectzomboid.jar"
        compiler = shutil.which("javac")
        if not java.is_file() or not jar.is_file() or not compiler:
            raise RuntimeError("Native check requires the installed game JAR, bundled JVM and JDK 25 javac")
        # The nutrition rules Nutrition.lua runs forward, against the game's own bytecode.
        checks.append(check(evidence, "game-nutrition-rules", [sys.executable, "tools/game_rules.py", str(game)]))
        with tempfile.TemporaryDirectory(prefix="secondnature-kahlua-") as temporary:
            classes = Path(temporary)
            checks.append(check(evidence, "native-compile", [compiler, "--release", "25", "-cp", str(jar),
                "-d", str(classes), str(ROOT / "tools/KahluaCheck.java"), str(ROOT / "tools/SteamWorkshopBootstrap.java"),
                str(ROOT / "tools/NativeLogCheck.java"), str(ROOT / "tools/NativeStoreCheck.java"),
                str(ROOT / "tools/NativeTooltipCheck.java"), str(ROOT / "tools/NativeCompileCheck.java"), str(ROOT / "tools/KahluaArena.java")]))
            if checks[-1]["passed"]:
                env = {key: value for key, value in os.environ.items() if key not in {
                    "JAVA_TOOL_OPTIONS", "JDK_JAVA_OPTIONS", "_JAVA_OPTIONS", "JAVA_OPTS", "CLASSPATH", "LD_PRELOAD"}}
                for name, script in (("native-stock-scout-route-outcome", "autopilot/stock_route_outcome.lua"),
                                     ("native-lifestyle-care-journey", "autopilot/lifestyle_care_journey.lua"),
                                     ("native-lifestyle-restroom", "autopilot/restroom_care.lua"),
                                     ("native-lifestyle-stock-wash", "autopilot/stock_hygiene.lua"),
                                     ("native-lifestyle-hygiene", "autopilot/lifestyle_hygiene.lua"),
                                     ("native-contracts", "autopilot/contracts.lua"), ("native-ui-contracts", "autopilot/ui.lua"), ("native-log-contracts", "autopilot/log.lua"), ("native-regressions", "autopilot/regressions.lua"), ("native-recovery-steward", "autopilot/recovery_steward.lua"), ("native-first-aid", "autopilot/first_aid.lua"), ("native-nutrition", "autopilot/nutrition.lua"), ("native-food-hover", "autopilot/food_hover.lua"), ("native-bag-park", "autopilot/bag_park.lua"), ("native-spans", "autopilot/spans.lua"), ("native-autocook", "autopilot/autocook.lua"), ("native-rejoin", "autopilot/rejoin.lua"), ("native-moodle-clock", "autopilot/moodle_clock.lua"), ("native-care-menu", "autopilot/care_menu.lua"), ("native-hud-regions", "autopilot/hud_regions.lua"), ("native-hud", "autopilot/hud.lua"), ("native-hud-studio", "autopilot/hud_studio.lua"), ("native-skill-decay", "autopilot/skill_decay.lua"), ("native-health-panel", "autopilot/health_panel.lua"), ("native-countdowns", "autopilot/countdowns.lua"), ("native-dressings", "autopilot/dressings.lua"), ("native-boil", "autopilot/boil.lua"), ("native-fire-fuel", "autopilot/fire_fuel.lua"), ("native-no-lifestyle", "autopilot/no_lifestyle.lua"), ("native-coexist", "autopilot/coexist.lua"), ("native-kitchen", "autopilot/kitchen.lua"), ("native-diet", "autopilot/diet.lua"), ("native-diet-need", "autopilot/diet_need.lua"), ("native-relief-end", "autopilot/relief_end.lua"), ("native-stock-interject", "autopilot/stock_interject.lua"),
                                     ("native-decision-status", "autopilot/decision_status.lua"), ("native-registry", "autopilot/registry.lua"), ("native-reloading", "autopilot/reloading.lua"), ("native-books", "autopilot/books.lua"), ("native-firearms", "autopilot/firearms.lua"),
                                     ("native-training-cycle", "autopilot/training_cycle.lua"),
                                     ("native-plan-cycle", "autopilot/plan_cycle.lua"), ("native-exercise", "autopilot/exercise.lua"), ("native-movement", "autopilot/movement.lua"), ("native-chores", "autopilot/chores.lua"), ("native-craft-kit", "autopilot/craft_kit.lua"), ("native-craft", "autopilot/craft.lua"), ("native-mechanics", "autopilot/mechanics.lua"), ("native-roaming", "autopilot/roaming.lua"), ("native-stations-chores", "autopilot/stations_chores.lua"), ("native-first-aid-practice", "autopilot/first_aid_practice.lua"), ("native-stations-craft", "autopilot/stations_craft.lua"), ("native-inventing", "autopilot/inventing.lua"),
                                     ("native-training-scheduler-integration", "autopilot/training_scheduler_integration.lua"),
                                     ("native-tier-targets", "autopilot/tier_targets.lua"), ("native-tier-options", "autopilot/tier_options.lua"),
                                     ("native-wellness-provider", "autopilot/wellness_provider.lua"),
                                     ("native-tier-goals-integration", "autopilot/tier_goals_integration.lua"), ("native-tier-one-shot-witness", "autopilot/tier_one_shot_witness.lua"),
                                     ("native-hunger-relief", "autopilot/hunger_relief.lua"), ("native-hunger-prerequisite", "autopilot/hunger_prerequisite.lua"), ("native-starving", "autopilot/starving.lua"), ("native-practice-care", "autopilot/practice_care.lua"), ("native-practice-care-integration", "autopilot/practice_care_integration.lua"),
                                     ("native-recovery-mode", "autopilot/recovery_mode.lua"), ("native-smarter-recovery", "autopilot/smarter_recovery.lua"), ("native-strict-recovery-tier", "autopilot/strict_recovery_tier.lua"), ("native-sleep-healing", "autopilot/sleep_healing.lua"), ("native-walking-handoff", "autopilot/walking_handoff.lua"),
                                     ("native-lifestyle-mindfulness-effects", "autopilot/mindfulness_native.lua"),
                                     ("native-skills-pane", "autopilot/skills_pane.lua"), ("native-yoga-bar", "autopilot/yoga_bar.lua"),
                                     ("native-wellness-guide", "autopilot/wellness.lua"), ("native-zen-moodle", "autopilot/zen_moodle.lua"),
                                     ("native-stock-skills-pane", "autopilot/stock_skills_pane.lua"),
                                     ("native-stock-menu", "autopilot/stock_menu.lua"),
                                     ("native-stock-supply-loans", "autopilot/stock_supply_loans.lua"),
                                     ("native-stock-care-ownership", "autopilot/stock_care_ownership.lua"),
                                     ("native-stock-aim-stop", "autopilot/stock_aim.lua"), ("native-stock-pain-action", "autopilot/stock_pain.lua"),
                                     ("native-pain-policy", "autopilot/pain_care.lua"), ("native-pain-supplies", "autopilot/pain_supplies.lua"),
                                     ("native-pain-journey", "autopilot/pain_journey.lua"),
                                     ("native-progress-contracts", "autopilot/progress.lua"), ("native-supply-policy-contracts", "autopilot/supply_policy.lua"),
                                     ("native-consumable-contracts", "autopilot/consumables.lua"),
                                     ("native-water-source-contracts", "autopilot/water_sources.lua"),
                                     ("native-fluid-transfer-contracts", "autopilot/fluid_transfers.lua"),
                                     ("native-nearby-contracts", "autopilot/nearby.lua"), ("native-nearby-memory", "autopilot/nearby_memory.lua"), ("native-scan-autopilot", "autopilot/scan_autopilot.lua"),
                                     ("native-places", "autopilot/places.lua"), ("native-places-trip", "autopilot/places_trip.lua"),
                                     ("native-outdoors", "autopilot/outdoors.lua"), ("native-outdoors-trip", "autopilot/outdoors_trip.lua"),
                                     ("native-forecast", "autopilot/forecast.lua"), ("native-shared-actions", "autopilot/shared_actions.lua"), ("native-shelter", "autopilot/shelter.lua"), ("native-receipt-durable", "autopilot/receipt_durable.lua"), ("native-survivor-state", "autopilot/survivor_state.lua"), ("native-receipt-origin", "autopilot/receipt_origin.lua"), ("native-grid-square", "autopilot/grid_square.lua"))\
                                     + tuple(("native-" + name, script) for name, script in CORE_SUITES + LOGISTICS_SUITES) \
                                     + tuple(("native-" + name, script) for name, script in DEFENSE_SUITES) \
                                     + (("native-core-body-stock-actions", "core/body/stock_actions.lua"),
                                        ("native-logistics-stock-pour-stacks", "logistics/stock_pour_stacks.lua"),
                                        ("native-defense-weapon", "defense/weapon.lua")):
                    if script in ("autopilot/lifestyle_hygiene.lua", "autopilot/mindfulness_native.lua") and not reference_root:
                        continue
                    suite_reference = game / "media" if script in ("autopilot/stock_route_outcome.lua", "autopilot/stock_hygiene.lua", "autopilot/stock_supply_loans.lua", "autopilot/stock_care_ownership.lua", "autopilot/sleep_healing.lua", "autopilot/water_sources.lua", "autopilot/fluid_transfers.lua", "autopilot/stock_aim.lua", "autopilot/stock_pain.lua", "autopilot/stock_menu.lua", "autopilot/stock_interject.lua", "autopilot/stock_skills_pane.lua", "autopilot/tier_options.lua", "autopilot/shared_actions.lua", "core/body/stock_actions.lua", "logistics/stock_pour_stacks.lua", "core/data/settings.lua", "core/data/versioned.lua", "core/runtime/boot.lua", "core/world/user.lua", "core/world/memory.lua", "defense/weapon.lua") + LOGISTICS_GAME_MEDIA else reference_root
                    command = [str(java), "-Xmx512m", "-Djava.awt.headless=true", "-cp", os.pathsep.join((str(classes), str(jar))),
                               "KahluaCheck", str(ROOT), str(suite_reference) if suite_reference else "-", script]
                    if script == "autopilot/mindfulness_native.lua":
                        command.append(str(game / "media"))
                    checks.append(check(evidence, name, command, cwd=game, env=env))
                # The game compiles every client and shared file whatever is switched on, and a -debug session keeps a line for each
                # local a function declares (200 at most): a file the compiler refuses there stops the whole mod.
                checks.append(check(evidence, "native-compile-debug-mode", [str(java), "-Xmx512m", "-Djava.awt.headless=true",
                    "-cp", os.pathsep.join((str(classes), str(jar))), "NativeCompileCheck", str(ROOT / "mods/SecondNature")], cwd=game, env=env))
                # The facts the decision code takes from the game (tools/lab: `sn-lab facts --check`): the committed generated files
                # must match the installed game. A few seconds; the lab is built into the evidence folder, never into the source tree.
                cargo = shutil.which("cargo")
                if cargo:
                    lab_env = dict(env, CARGO_TARGET_DIR=str(evidence / "lab-target"))
                    checks.append(check(evidence, "lab-build", [cargo, "build", "--offline", "--manifest-path", str(ROOT / "tools/lab/Cargo.toml")],
                                        env=lab_env, timeout=900))
                    if checks[-1]["passed"]:
                        checks.append(check(evidence, "lab-facts-check", [str(evidence / "lab-target/debug/sn-lab"), "--game", str(game), "facts", "--check"],
                                            env=lab_env, timeout=600))
                else:
                    print("lab-facts-check: skipped (no cargo); run `cargo run --offline --manifest-path tools/lab/Cargo.toml -- facts --check`", flush=True)
                # The arena in the game's interpreter, one interpreter per worker thread, each scenario played once: every one must
                # be at or above its recorded survival (tests/defense/arena/baseline.lua).
                workers = max(1, min(8, (os.cpu_count() or 2) - 1))
                checks.append(check(evidence, "native-defense-arena", [str(java), "-Xmx2g", f"-Dsn.workers={workers}",
                    "-Djava.awt.headless=true", "-cp", os.pathsep.join((str(classes), str(jar))), "KahluaArena", str(ROOT)],
                    cwd=game, env=env, timeout=3600))
                checks.append(check(evidence, "native-core-runtime-log-files", [str(java), "-Xmx512m", "-Djava.awt.headless=true",
                    "-cp", os.pathsep.join((str(classes), str(jar))), "NativeLogCheck", str(ROOT)], cwd=game, env=env))
                checks.append(check(evidence, "native-core-ui-tooltip-layout", [str(java), "-Xmx512m", "-Djava.awt.headless=true",
                    "-cp", os.pathsep.join((str(classes), str(jar))), "NativeTooltipCheck", str(ROOT)], cwd=game, env=env))
                checks.append(check(evidence, "native-core-data-store-files", [str(java), "-Xmx512m", "-Djava.awt.headless=true",
                    "-cp", os.pathsep.join((str(classes), str(jar))), "NativeStoreCheck", str(ROOT)], cwd=game, env=env))
                checks += map_suites(evidence, lua, native=(java, os.pathsep.join((str(classes), str(jar))), game, env))
        native_scope = "Installed Kahlua interpreter. Game, player, queue, mood and XP receiver boundaries are explicit doubles."
    stable = source_before == fingerprint()
    # A stable HEAD identifies the checkout, not uncommitted worktree bytes.
    checkout = checkout_before if checkout_before == checkout_sha() else None
    package_check, package = package_readback(evidence, archive, package_before)
    checks.append(package_check)
    report = {"passed": stable and all(item["passed"] for item in checks), "sourceStable": stable,
              "sourceSha256": source_before, "checkoutSha": checkout, "package": package,
              "checks": checks, "nativeScope": native_scope, "upstreamSha256": references,
              "progressionScope": "With --lifestyle, real upstream menu/action/hidden-skill Lua and raw perk metadata run under an accelerated action clock. This is not native gameplay or multiplayer progression."}
    (evidence / "report.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(f"Report: {evidence / 'report.json'}", flush=True)
    if report["passed"] and package is not None:
        receipt = {**package, "checkoutSha": checkout, "sourceSha256": source_before,
                   "scope": "portable+installed-kahlua-doubles" if game else "portable-only"}
        print("Verified package: " + json.dumps(receipt, sort_keys=True), flush=True)
    return report["passed"]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", type=Path)
    parser.add_argument("--tag", help="Require the package version to match this stable release tag")
    parser.add_argument("--autoall", type=Path, help="Installed Auto All client Lua directory, for use with --game")
    parser.add_argument("--lifestyle", type=Path, help="Installed Lifestyle mod root; read without modification")
    parser.add_argument("--evidence", type=Path, default=Path.home() / ".local/state/app-verification/SecondNature" /
                        time.strftime("verify-%Y%m%d-%H%M%S", time.gmtime()))
    args = parser.parse_args()
    if args.autoall and not args.game:
        parser.error("--autoall requires --game")
    raise SystemExit(0 if verify(args.evidence, args.game, args.lifestyle, args.tag, args.autoall) else 1)
