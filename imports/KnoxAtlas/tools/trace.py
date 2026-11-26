#!/usr/bin/env python3
"""Writes docs/traceability.md: every requirement in PRD.md section 21 with its status and
the evidence for it. Fails when a requirement has no entry or an entry names no
requirement, so the report cannot quietly fall behind the PRD.

Statuses (PRD 17: blocked is not passed, unavailable is not passed):
  met        built, with unit tests and an in-game check in single player
  partly     built in part, or built without all the evidence the PRD asks for
  not built  nothing yet
  blocked    cannot be done as specified in this game or scope; the reason is given
  changed    the user chose differently (docs/approved-scope.md)
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
UT = "unit tests"
LAB = "checked in the game (single player, lab)"

S = {
    "DEP-01": ("changed", "The user chose normal server activation (approved-scope.md); independent activation on a server without Atlas is not promised."),
    "DEP-02": ("partly", "No Loot Tracker or navigation mod is required (mod.info); not exercised with them absent on a dedicated server."),
    "DEP-03": ("partly", "docs/capabilities.json records G1 to G7 from this build; several gates are untested or out of scope and are marked so."),
    "DEP-04": ("partly", "Atlas only reads the world; no test proves no mutation."),
    "DEP-05": ("partly", "World data survives reload in single player (lab); joining a dedicated server works (lab); reconnect, restart and update not tested."),
    "DEP-06": ("partly", "Claims are for 42.22.2 on Linux only; no other build or platform was run."),
    "DAT-01": ("met", "Items, rooms, buildings, roads and loot are read from the running game; " + LAB + "."),
    "DAT-02": ("partly", "Active mods, sandbox loot rules and map are read; changes mid-session are not followed."),
    "DAT-03": ("partly", "Items, places, streets, saved places, routes, vehicles, settings, listed places and sources in one search; recipes not indexed."),
    "DAT-04": ("met", "No server scripts are run; packs are data only (Packs.lua); " + UT + "."),
    "DAT-05": ("partly", "A manifest of game version, KnoxAtlas version and active mods is compared on each load; changes are logged and said. The index itself is rebuilt each session in the background, not by partition."),
    "DAT-06": ("partly", "Seen, likely (loot tables) and listed (packs) are separate kinds; no general evidence model."),
    "DAT-07": ("partly", "Containers by square and index, vehicles by key id, buildings by game id; pack places by provider key."),
    "DAT-08": ("partly", "Items and memory kept as text and columns; not measured against a budget."),
    "DAT-09": ("partly", "Unknown values, hidden results and sources not in use are counted in search; " + UT + "."),
    "SRC-01": ("met", "Provider registry from Workshop snapshot packs, per-provider on/off and per-field precedence; " + UT + "; " + LAB + "."),
    "SRC-02": ("blocked", "No real permitted provider pack exists; only test packs (lab/packs). Three independent providers not met."),
    "SRC-03": ("partly", "Licence, attribution and lineage shown per source; a source whose pack is no longer installed can have what is kept of it forgotten (" + UT + "; the write checked in the game); no access ledger or retention policy."),
    "SRC-04": ("met", "Shared keys merge places; disagreements kept; saved places untouched; " + UT + "; " + LAB + "."),
    "SRC-05": ("met", "Same lineage counts once when saying how many agree; " + UT + "."),
    "SRC-06": ("changed", "Workshop delivery replaces live refresh (approved-scope.md): read on load and on request only."),
    "SRC-07": ("changed", "No HTTP: Workshop packs only (approved-scope.md)."),
    "SRC-08": ("changed", "No network transport: Workshop packs only (approved-scope.md); pack reading is in steps."),
    "SRC-09": ("met", "A pack is taken whole or the kept copy is used, marked stale; " + UT + "; " + LAB + " (pack cut short)."),
    "SRC-10": ("partly", "Everything works offline; kept copies of packs used when a pack breaks."),
    "SRC-11": ("met", "Nothing is sent anywhere; packs are only read."),
    "UX-01": ("partly", "The game's map, symbols and controls stay; not compared feature by feature."),
    "UX-02": ("partly", "Full atlas uses the map's own switch and is reversible; MP only where the server shows the whole map; " + LAB + " (including a map opened after turning it on)."),
    "UX-03": ("partly", "Explore, Plan and Memory views of one state; no separate Navigate view."),
    "UX-04": ("partly", "Panels show only what was asked for; no clarity measurement."),
    "UX-05": ("partly", "Mouse, keyboard and controller paths for main actions; large text and high contrast; not tested with a controller in this session."),
    "UX-06": ("met", "Settings with defaults, reset, world scope and search; " + UT + "; " + LAB + "."),
    "UX-07": ("met", "Saved places with notes, tags, folders, floors, visibility, import and export; " + UT + "; " + LAB + "."),
    "UX-08": ("partly", "Actions live in menus with conditions; no usability study."),
    "QRY-01": ("met", "Typed query parse and print; everything it can say can also be built by clicking (+ Filter and each condition's menu), through the same parser; " + UT + "; " + LAB + "."),
    "QRY-02": ("partly", "Kind, category, mod and source facets with counts; a floor field for saved and listed places (" + UT + "); no region or floor facets."),
    "QRY-03": ("partly", "ALL_OF WITHIN building or container; no room or area scope."),
    "QRY-04": ("met", "Unknown and does-not-apply are separate and counted; " + UT + "."),
    "QRY-05": ("partly", "Regex with a step limit; not fuzzed."),
    "QRY-06": ("partly", "Names, ids and typos; no alias table."),
    "QRY-07": ("met", "Saved searches with the mods and language they were made with; " + UT + "; " + LAB + "."),
    "QRY-08": ("partly", "Each result says why it matched; not every field."),
    "QRY-09": ("met", "Picks survive filtering with a snapshot; " + UT + "; " + LAB + "."),
    "QRY-10": ("met", "Show, collection, tag, compare, add to route, new route from picks; " + LAB + "."),
    "QRY-11": ("partly", "along<N is a map distance to the route; Detour to here works out the driving detour per place; " + UT + "."),
    "NAV-01": ("partly", "Roads from the game's street data; levels and overrides not validated."),
    "NAV-02": ("partly", "A* with an admissible bound (checked against an independent Floyd-Warshall by a review, 359 cases); no shipped oracle suite; edges touching a hard area close whole."),
    "NAV-03": ("partly", "Fast, short, balanced, quiet, least fuel (the shortest way, said so); " + UT + "."),
    "NAV-04": ("partly", "Never/avoid-if-possible roads and areas; hard rules never relaxed silently; " + UT + "; " + LAB + " (area)."),
    "NAV-05": ("partly", "Quiet route reads danger where it can and treats unknown as half; no sighting evidence."),
    "NAV-06": ("met", "Locks, order rules, optional stops, skip, way back, resume; " + UT + "; " + LAB + "."),
    "NAV-07": ("partly", "Drag and menu reorder with undo; keyboard and controller reorder not checked."),
    "NAV-08": ("met", "Best order is a labelled heuristic (nearest first, then 2-opt), worked out in steps and previewed before anything changes; dropped if the route changed meanwhile; " + UT + "; " + LAB + " (100 stops: 126 steps, none over 1 ms, 14.6 km to 2.7 km). Not claimed optimal."),
    "NAV-09": ("partly", "Approach points for vehicles; floors kept on stops; a stop whose floor is known (ground floor included) is reached only on it, one whose floor is not known on any (" + UT + "); the floor menu checked in the game; not walked up stairs in the game."),
    "NAV-10": ("partly", "Route on the full map and minimap; " + LAB + "."),
    "NAV-11": ("partly", "Maneuvers, follow/browse, zoom with speed; no heading-up (the map has no rotation for mods); not checked in a real drive this session."),
    "NAV-12": ("partly", "Reroute after leaving the route for a while, not every frame; " + UT + "."),
    "NAV-13": ("partly", "Arrival and done are kept apart from skipping; a stop reached without driving the road chosen for it is marked and said so, for that trip only; " + UT + "; the mark seen in the game with a road choice made by hand; not checked in a real drive."),
    "NAV-14": ("partly", "Straight-line legs say why (no road, avoided, inside an area)."),
    "NAV-15": ("partly", "Stop rules and one-leg recalculation; only order changes are previewed."),
    "NAV-16": ("partly", "Must use, one way by heading, prefer, avoid if possible, never, per stretch between junctions; no part-intervals."),
    "NAV-17": ("partly", "This leg and from here on; no approach-only or best remaining via a road."),
    "NAV-18": ("partly", "Road choices persist and are shown as lost when they no longer match; " + UT + "."),
    "NAV-19": ("met", "Conflicts are shown with ways out the player picks; " + UT + "."),
    "NAV-20": ("met", "Save, save as, load, rename, duplicate, tags, search, delete, import, export; the last five plans replaced or cleared are kept as drafts and can be restored (Recent plans); " + UT + "; " + LAB + "."),
    "NAV-21": ("partly", "Plans kept apart from trips; resume and start from a stop; " + UT + "; not checked across worlds."),
    "NAV-22": ("partly", "Preview, apply only on the same revision, undo, redo; " + UT + "; " + LAB + "."),
    "NAV-23": ("partly", "Legs reused when nothing they depend on changed; no turn-aware joins."),
    "MEM-01": ("partly", "Entered, counted, marked done and remembered contents are separate."),
    "MEM-02": ("partly", "Only containers on screen or moved into or out of count; MP synchronisation not validated."),
    "MEM-03": ("partly", "The player's own transfers move the baseline; automation not covered."),
    "MEM-04": ("met", "Remembered contents searched with age; " + LAB + "."),
    "MEM-05": ("partly", "Containers no longer there are marked gone; moved containers not followed."),
    "MEM-06": ("partly", "Building counts say 'at least' when not all was loaded; no basement handling."),
    "MEM-07": ("partly", "Journal of changes between visits as intervals with retention; " + UT + "; no synchronisation gaps or transformations."),
    "MEM-08": ("partly", "Exclusions, notes, saved places, reminders and retention; " + UT + "."),
    "RSP-01": ("met", "Loot rules read from sandbox options and the game's code (Restock.lua); " + UT + "."),
    "RSP-02": ("partly", "Rules follow 42.22.2 LootRespawn; no version table."),
    "RSP-03": ("partly", "Threshold (max items) and roll are said apart in text."),
    "RSP-04": ("partly", "Tick windows from the interval; unknown phase in MP said as unsure."),
    "RSP-05": ("partly", "Multiplayer evidence kept apart from single player; no other-player detection."),
    "RSP-06": ("met", "One outcome per building per day; " + UT + "."),
    "RSP-07": ("partly", "Where the loot rules cannot be read, a fixed set of intervals, 'no respawn' and 'something else' are weighed by revisits and said as a range, never the largest candidate by default; " + UT + ". Not visible in single player, where the rules are read."),
    "RSP-08": ("partly", "Revisit model on new contents seen, worded as revisits, not restock; " + UT + "."),
    "RSP-09": ("partly", "Groups by rules generation, mode, room kind and time; no pooling across groups."),
    "RSP-10": ("partly", "Prequential Brier against a constant baseline, with reliability bins per scope, saved and shown in the revisit text; " + UT + "; not seen in the game with real revisits."),
    "RSP-11": ("met", "Words until 100 outcomes, 20 buildings, 5 windows and beating the baseline; " + UT + "."),
    "RSP-12": ("partly", "A change of loot rules starts a new generation; world generation changes not detected."),
    "TEL-01": ("partly", "Engine, tires, tow and load read (javap-checked); not exercised in a drive this session."),
    "TEL-02": ("partly", "Active time leaves pauses out and counts game speed; MP clock not modelled."),
    "TEL-03": ("met", "Expected time and steady-speed time with their assumptions; planned stays at stops are said apart (plus N at stops); " + UT + "; " + LAB + "."),
    "TEL-04": ("partly", "Refills, vehicle or tow changes and fuel lost standing still restart learning; not exercised in a drive."),
    "TEL-05": ("partly", "Contexts by vehicle, tow and heavy load, falling back to the vehicle; " + UT + "."),
    "TEL-06": ("met", "Welford moments with documented forgetting checked against hand-worked values; " + UT + "."),
    "TEL-07": ("partly", "Interval from how earlier legs went after five; legs not split by correlation."),
    "TEL-08": ("partly", "Leaving the planned way three times near one place proposes avoiding it; " + UT + "."),
    "SYS-01": ("partly", "Modules per concern (docs/developing.md); no enforced boundaries."),
    "SYS-02": ("met", "Work queue with frame budgets; pack steps measured at about half a millisecond in plain Lua 5.1."),
    "SYS-03": ("partly", "No full-world scans per tick; not audited end to end."),
    "SYS-04": ("partly", "Hot paths bounded; best order is O(n^2) but spread over steps; not audited end to end."),
    "SYS-05": ("partly", "Measured with the mod's per-hook log (1 ms resolution) in single player and on a dedicated-server client: in steady play every hook and the tick stay at 1 to 2 ms per call. Each loader stage timed warm in the game (places, journal, revisits, travel, memory, packs): worst step 1 to 2 ms. On a cold load the logged worst frames vary from run to run (loader 14 to 138 ms, loot index 15 to 19 ms, the engine's street-file read up to 93 ms in one call) and could not be pinned on a step of KnoxAtlas when timed warm. No paired benchmarks, allocation or disk measures. The map layer with 100 stops through undiscovered country, measured in the lab (software rendering): about 15.5 ms a frame before the route drawing was kept and replayed, 3.4 to 4.6 ms after."),
    "SYS-06": ("partly", "Memory, journal, statistics and packs are capped; " + UT + "."),
    "SYS-07": ("partly", "Two copies, damaged files set aside, refuse to write over history that failed to load; " + UT + "; no downgrade test."),
    "SYS-08": ("met", "Pack lines validated with limits on lines, text, coordinates and counts; " + UT + "."),
    "SYS-09": ("partly", "Export asks what to include; logs are local; no redaction review."),
    "SYS-10": ("partly", "Hooks rest after repeated faults and the map keeps working; a broken pack does not stop the rest."),
    "REL-01": ("partly", "This report covers every requirement; most lack in-game behaviour tests."),
    "REL-02": ("partly", "Single player lab runs, and a private dedicated server with a non-admin client: Atlas runs, packs are read, sources are listed and undiscovered listed places stay hidden. Atlas was in the server's mod list (the user's choice)."),
    "REL-03": ("partly", "tools/check.py (CI) fails if shipped Lua refers to the lab REPL, the explorer or the test packs; the lab and tests are outside the shipped folder. No oracle-separated live suites."),
    "REL-04": ("partly", "lab/explore.lua runs seeded random journeys (routes, rules, roads, areas, previews, undo, packs, reminders, searches) in the live game, checks invariants after each action and prints a replayable sequence; it found three bugs fixed in 2.2.0 (the way back moved first, a saved order that broke its rule on a new trip, a loop of order rules). No autonomous agent beyond it."),
    "REL-05": ("met", "This report marks blocked, changed and not built apart from met."),
    "REL-06": ("partly", "Atlas owns its code; no provenance audit."),
    "REL-07": ("partly", "Shipped folder excludes lab and tests; not built from a clean checkout this session."),
    "REL-08": ("partly", "No publication without the owner; nothing published."),
}

prd = (ROOT / "PRD.md").read_text()
ids = re.findall(r"^\| \*\*([A-Z]+-\d+)\*\* \| ([^|]+)\|", prd, re.M)
names = {i: n.strip() for i, n in ids}
missing = [i for i in names if i not in S]
extra = [i for i in S if i not in names]
if missing or extra:
    sys.exit(f"missing: {missing} extra: {extra}")

counts = {}
for status, _ in S.values():
    counts[status] = counts.get(status, 0) + 1
order = ["met", "partly", "not built", "blocked", "changed"]
lines = ["# Traceability", "",
         "Every requirement in PRD section 21, its status in this build, and the evidence. Written by `tools/trace.py`; `tools/check.py` fails when a requirement has no entry. Statuses: met (built, unit tests and an in-game check), partly (built in part or without all the evidence asked for), not built, blocked (with the reason), changed (by the user's choice in docs/approved-scope.md). Blocked, changed and not built are never counted as met.", "",
         "Totals: " + ", ".join(f"{counts.get(s, 0)} {s}" for s in order) + f", of {len(names)}.", "",
         "| ID | Requirement | Status | Evidence |", "|---|---|---|---|"]
for i, n in ids:
    status, note = S[i]
    lines.append(f"| {i} | {n.strip()} | {status} | {note} |")
out = ROOT / "docs/traceability.md"
text = "\n".join(lines) + "\n"
if "--check" in sys.argv:
    if not out.exists() or out.read_text() != text:
        sys.exit("docs/traceability.md is out of date: run tools/trace.py")
else:
    out.write_text(text)
print("ok", counts)
