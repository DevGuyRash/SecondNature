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
    "DAT-02": ("partly", "Active mods in load order with each one's version folder and version, sandbox loot rules and the map are read from the game; the loot rules are checked on load and every ten seconds, and a change starts a new generation of evidence and is said (" + UT + "; not checked in the game). Overrides are taken as the game resolved them (the runtime tables), not compared."),
    "DAT-03": ("partly", "Items, places, streets, saved places, routes, vehicles, settings, listed places, sources and crafting recipes (the crafting and building lists, by name, category, what they make and need) in one search; a recipe is found with nothing known of where its items are; the game's vehicle scripts are searched as kind:model (not kind:vehicle, which is the player's own), a few a step, named as the game names a vehicle, found with nothing known of where, and a model's menu finds the player's remembered vehicles of it; " + UT + "; other kinds of definition (fluids, traits, ...) are not indexed; the vehicle scripts were read from the game's jar and Lua. In the game (lab, 42.22.2): 241 vehicle models read, none failed; kind:model pickup found them by the name the game shows (a burnt one as Burnt Chevalier D6, as the game names it), with Find my vehicles and Why this result on the menu; 1167 recipes indexed; kind:recipe plank found by name, what it makes and needs, with Find rows on its menu."),
    "DAT-04": ("met", "No server scripts are run; packs are data only (Packs.lua); " + UT + "."),
    "DAT-05": ("partly", "A manifest of game version, KnoxAtlas version and active mods is compared on each load; changes are logged and said. The index is in partitions (items, recipes, vehicle models, buildings, basement links, loot tables, roads), each built aside and put in place whole, with its own fingerprint (version, mods and layout, map, loot options); a changed fingerprint, the loot options being the realistic one, builds again only the partitions that read it and what is made from them, in steps, and cancels the running search, selection, route and menu jobs first (" + UT + ", including a search running during a rebuild). Only the consumers that read a partition are cancelled (a route reads the roads and buildings). A partition that fails keeps what it had, its own remaining jobs stopped (a half-read street set is not installed), and fails what is built from it; the rest is used, except without the roads, when searches wait and say why and routes go on with the roads read before (none on a first load: each leg says the roads are not ready); searches name what could not be read; it is tried again 10 s after failing, then twice as long, five times at most, then on a changed fingerprint (" + UT + "). A route being worked out when the roads or buildings go stale is worked out again, with the scope it was asked with, when they are ready; a preview or pick-all stopped is said; a submenu being filled is filled when pointed at again, from the new index only. Diminishing loot moves the loot multiplier with the days (zombie.SandboxOptions.getCurrentLootMultiplier, read with javap): the tables are built with it rounded to 0.05 and read again at each step, said as loot thinning (" + UT + "); RuralLooted, applied by the game square by square outside named regions, is not handled. In the game (lab), before only the consumers that read a partition were cancelled: a route being worked out was interrupted by a loot rebuild and worked out again when the index was ready (since then the loot leaves a route running; checked by unit test); the loot build made to fail once left the rest usable, the search said loot could not be read, and it was built again by itself within 20 s; MaterialLootNew changed in play and the check run by hand (the ten-second timer was not waited for): only the loot tables were read again, the items and buildings stayed the same tables, the index was ready again, no faults. Not kept between sessions, by decision (docs/developing.md): every session reads the index again on load. Whether the engine takes up a changed option mid-session was not established, and a loot option added by a mod is not in the fingerprint."),
    "DAT-06": ("partly", "Seen, likely (loot tables) and listed (packs) are separate kinds; no general evidence model."),
    "DAT-07": ("partly", "Containers by square and index, vehicles by key id, buildings by game id; pack places by provider key."),
    "DAT-08": ("partly", "Items and memory kept as text and columns; not measured against a budget."),
    "DAT-09": ("partly", "Unknown values, hidden results and sources not in use are counted in search; " + UT + "."),
    "SRC-01": ("met", "Provider registry from Workshop snapshot packs, per-provider on/off and per-field precedence; " + UT + "; " + LAB + "."),
    "SRC-02": ("blocked", "No real permitted provider pack exists; only test packs (lab/packs). Three independent providers not met."),
    "SRC-03": ("partly", "Per source: licence, attribution, lineage and a ledger (mod and Workshop item, first seen, last read, access basis or the player's allowing, schema, retention) in its menu; a source in a schema this version cannot read, or with no access basis and not allowed, is not used; retention is enforced (no copy, or a copy emptied past it); forgetting what is kept (" + UT + "; not checked in the game)."),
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
    "UX-03": ("partly", "Explore, Plan, Navigate and Memory are tabs of the one panel, over one route and one trip: Navigate shows the next maneuver and how far, the street, being off the route, and every stop to go with both time meanings and the stays apart, with pause, skip, arrived and recenter; " + UT + " for what it says; not followed in a real drive. In the game (lab): the Navigate tab with the next maneuver, stops to go with times, Pause, Skip and More."),
    "UX-04": ("partly", "Panels show only what was asked for; no clarity measurement."),
    "UX-05": ("partly", "Mouse, keyboard and controller paths for main actions; large text and high contrast; not tested with a controller in this session."),
    "UX-06": ("met", "Settings with defaults, reset, world scope and search; " + UT + "; " + LAB + "."),
    "UX-07": ("met", "Saved places with notes, tags, folders, floors, visibility, import and export; " + UT + "; " + LAB + "."),
    "UX-08": ("partly", "Actions live in menus with conditions; no usability study."),
    "QRY-01": ("met", "Typed query parse and print; everything it can say can also be built by clicking (+ Filter and each condition's menu), through the same parser; " + UT + "; " + LAB + "."),
    "QRY-02": ("partly", "Kind, category, mod, source, evidence, freshness, state, region, floor and detour facets with counts, in chips and + Filter; several values of one facet are either, different facets are all, and those with no value are counted apart (" + UT + "); region is the map's own Region zone and is not known where the game gives none (a multiplayer client was not checked); detour is how far a place is from the route still to go, in four bands of the existing along distance (under 100 m, under 300, under 1000, farther), for places with a point (listed, saved, vehicles, streets at the point they are shown) and it does not apply without a route (in the game, lab: with a route, listed places counted near=3 and + Filter offers How far off the route); no access facet: whether a door is locked is kept by the door objects of squares that are loaded (zombie.iso.objects.IsoDoor), BuildingDef has no such value, so for most of the map it cannot be read, and a guess would show unknown as accessible. In the game (lab): category and state facets shown with counts for recipes; a region asked of a kind of room counts only the buildings in that region."),
    "QRY-03": ("partly", "ANY, ALL and NOT, and ALL_OF within container, room, building, area (N tiles) and trip (the stops of the route), each with its own meaning, in the parser, printer, evaluation, + Filter and the ALL_OF chip (" + UT + "). In the game (lab): room, area:50 and trip scopes typed and answered (trip on open-ground stops said as not known); stepped to 2 to 3 ms a step for nails and hammer (building 2 to 3 ms, against 10 to 11 ms before)."),
    "QRY-04": ("met", "Unknown and does-not-apply are separate and counted; " + UT + "."),
    "QRY-05": ("partly", "Regex with a step limit; not fuzzed."),
    "QRY-06": ("partly", "Names, IDs, typos and the game's item tags as aliases, said as such in the result (" + UT + "); no aliases beyond what the engine gives. In the game (lab): tag:hammer finds the hammers and the stone by the game's own tags, each said as matched by its tag."),
    "QRY-07": ("met", "Saved searches with the mods and language they were made with; " + UT + "; " + LAB + "."),
    "QRY-08": ("partly", "Each result says what each condition matched, its evidence class and, where known, how long ago it was seen (" + UT + "); the row's one line is cut to fit, so each result's right-click menu has Why this result: a row for its kind, each condition's reason, what an ALL_OF or listed result adds, each class of evidence with its age and when it was last seen (" + UT + "). In the game (lab): Why this result opened on a kind:model row lists its kind, what matched, its evidence and Not seen by you yet; recipe rows say name, makes or needs, and their evidence; tag rows say the tag."),
    "QRY-09": ("met", "Picks survive filtering with a snapshot; " + UT + "; " + LAB + "."),
    "QRY-10": ("met", "Show, collection, tag, compare, add to route, new route from picks; " + LAB + "."),
    "QRY-11": ("partly", "along<N is a map distance to the route's own line (the legs' points, not thinned; checked against every segment on random routes of up to 1001 points and on 100 legs), looked up through boxes of 16 segments and groups of 16 boxes, made once a leg by the route's own job, and a search pays for what it looked at (one distance with the boxes made: at most 128 units of work on 10000 segments, 324 on 100 legs; making them costs about a tenth of a unit a segment, once; not split within one distance); Detour to here works out the driving detour per place; " + UT + "."),
    "NAV-01": ("partly", "Roads from the game's street data; levels and overrides not validated."),
    "NAV-02": ("partly", "A* with an admissible bound (checked against an independent Floyd-Warshall by a review, 359 cases); no shipped oracle suite; edges touching a hard area close whole."),
    "NAV-03": ("partly", "Fast, short, balanced, quiet, least fuel (the shortest way, said so); " + UT + "."),
    "NAV-04": ("partly", "Never/avoid-if-possible roads and areas; hard rules never relaxed silently; " + UT + "; " + LAB + " (area)."),
    "NAV-05": ("partly", "Quiet route goes by two layers kept apart and each switchable: the map's baked-in danger (unknown counts as half) and the zombies the player saw, read from the engine's own list of what the player sees (IsoPlayer.getSpottedList, checked in the game's bytecode, not run in the game), kept as aged evidence per 32-tile area (exp(-age/life), 400 areas at most, the oldest let go), one observation per encounter, and said in the route panel and optionally drawn; " + UT + "; no negative evidence is ever recorded. In the game (lab, zombies on): zombies in the player's view recorded as sighting areas (3 seen, 2 areas) and drawn on the map; with sightings alone, unseen ground keeps the unknown weight."),
    "NAV-06": ("met", "Locks, order rules, optional stops, skip, way back, resume; " + UT + "; " + LAB + "."),
    "NAV-07": ("partly", "Drag and menu reorder with undo; keyboard and controller reorder not checked."),
    "NAV-08": ("met", "Best order is a labelled heuristic (nearest first, then 2-opt), worked out in steps and previewed before anything changes; dropped if the route changed meanwhile; " + UT + "; " + LAB + " (100 stops: 126 steps, none over 1 ms, 14.6 km to 2.7 km). Not claimed optimal."),
    "NAV-09": ("partly", "Approach points for vehicles; floors kept on stops; a stop whose floor is known (ground floor included) is reached only on it, one whose floor is not known on any (" + UT + "); the floor menu checked in the game; not walked up stairs in the game."),
    "NAV-10": ("partly", "Route on the full map and minimap; " + LAB + "."),
    "NAV-11": ("partly", "Maneuvers, follow/browse, zoom with speed; no heading-up (the map has no rotation for mods); not checked in a real drive this session."),
    "NAV-12": ("partly", "Reroute after leaving the route for a while, not every frame; " + UT + "."),
    "NAV-13": ("partly", "Arrival and done are kept apart from skipping; a stop reached without driving the road chosen for it is marked and said so, for that trip only; " + UT + "; the mark seen in the game with a road choice made by hand; not checked in a real drive."),
    "NAV-14": ("partly", "Straight-line legs say why (no road, avoided, inside an area)."),
    "NAV-15": ("partly", "Every edit of a row, road or area that can move the road or the order (remove a stop, road choices, parts, a way back, skipping optional stops, areas, other places to leave the vehicle, order rules) is run on a copy and shown as before and after unless nothing depends on it, when it is applied at once; one undo each; " + UT + "; moving a stop by menu or drag is not previewed (it has undo); edits other than a part of a road not checked in the game. In the game (lab): the part-road edit asked about with the route's length before and after, and applied."),
    "NAV-16": ("partly", "Must use (either way, or one way), prefer, avoid if possible, never, per stretch between junctions, and for must use a part of a stretch between two points on it, driven from the first to the second or either way: routed exactly (checked against an exhaustive oracle on 120 random cases), ticked off only when that part was driven, saved and loaded with plans, kept as lost when its points leave the road; " + UT + "; prefer and avoid stay per stretch (no junction inside a stretch to separate a part); no floors (the street data has none); the part ticked off by driving it not checked in the game. In the game (lab): a part of E Maple St chosen by two clicks, previewed (450 m to 620 m), applied and drawn along the part."),
    "NAV-17": ("partly", "This leg, from here on, the way in to a stop only (what is kept up to the end of the last chosen road is said, and a whole-leg recalculation when nothing is chosen, when a kept road is now never-use, or when no way in is found) and best remaining route via a road (tried on every leg, the stop order kept or first shortened by the straight-line heuristic, shown before and after, with the number of legs tried); " + UT + "; the way to a chosen road only (from the start of the leg or the end of the road chosen before it, to the road's entry in the direction it is driven; the road, what follows it and what comes before are kept; the whole leg is worked out again, said, when a part kept is now never-use or no longer matches the road or no way is found; one undo step that puts the old leg back; said in a message, not shown as before and after first); unit tests of it by hand-worked lengths on the road fixture, including that the kept parts are untouched; not checked in the game."),
    "NAV-18": ("partly", "Road choices persist and are shown as lost when they no longer match; " + UT + "."),
    "NAV-19": ("met", "Conflicts are shown with ways out the player picks; " + UT + "."),
    "NAV-20": ("met", "Save, save as, load, rename, duplicate, tags, search, delete, import, export; the last five plans replaced or cleared are kept as drafts and can be restored (Recent plans); " + UT + "; " + LAB + "."),
    "NAV-21": ("partly", "Plans kept apart from trips; resume and start from a stop; " + UT + "; not checked across worlds."),
    "NAV-22": ("partly", "Preview, apply only on the same revision, undo, redo; " + UT + "; " + LAB + "."),
    "NAV-23": ("partly", "Legs reused when nothing they depend on changed (where they start and end, roads chosen, rules, objective, the evidence the quiet route used), and a kept leg is not reused when a road kept in it is now never-use (approach only); no turn-aware search or joins: judged not worth building, see docs/developing.md."),
    "MEM-01": ("partly", "Entered, counted, marked done and remembered contents are separate."),
    "MEM-02": ("partly", "Only containers on screen or moved into or out of count; MP synchronisation not validated."),
    "MEM-03": ("partly", "The player's own transfers, and everything the game does for the player through them (Loot all, Transfer all, drag, crafting inputs, eating, equipping, fuelling, gas actions), and Remove all on a container, move the baseline once the items are where they were sent or the container is empty; some arrived is taken after five seconds in multiplayer, none is nothing taken (" + UT + " with stand-ins for the game's objects; not run in the game). The game's own work (a composter using food, rotting) and other players stay a change between visits; a corpse's items are not tracked."),
    "MEM-04": ("met", "Remembered contents searched with age; " + LAB + "."),
    "MEM-05": ("partly", "A container seen to leave its square is set gone at once; one the player picks up and puts down again in single player keeps its first-seen time, marks and notes (it starts empty, as the game makes it), and a rotation, which the game does by putting down the first like it in the inventory, keeps each piece's own; anything else standing where one was seen to leave starts fresh and the old record is kept, set aside, with its notes. Moves on a server, by others or of pieces the game cuts into several items are not followed, and a container replaced while this client was not looking cannot be told apart (" + UT + " with stand-ins for the game's objects; the hooks were not run in the game)."),
    "MEM-06": ("partly", "Building counts say 'at least' when not all was loaded and while a basement (a building of its own, linked to the building above by position) was never counted, or rooms below ground in its own definition were not loaded (" + UT + "; counting a basement whole not checked in the game). In the game (lab): 544 basements found, 526 linked to the building above, 18 left unlinked; 4 have the very box of their house and are told apart; 0 duplicate ids; building results list no basement on its own."),
    "MEM-07": ("partly", "Journal of net changes between visits as intervals with retention, of what looks like a transformation (food the game turns into another item; said as 'looks like', since a swap by hand between visits would look the same, and only when the target is there) and of gaps (away, unrecorded, unsynchronised, world changed) as separate entries (" + UT + "; not checked in the game, and in multiplayer an unsynchronised container is only noticed after six seconds)."),
    "MEM-08": ("partly", "Exclusions, notes, saved places, reminders and retention; " + UT + "."),
    "RSP-01": ("met", "Loot rules read from sandbox options and the game's code (Restock.lua); " + UT + "."),
    "RSP-02": ("partly", "Restock.MECHANICS tables the comparator, schedule, zones, eligibility and exceptions of 42.22.2's LootRespawn with where each was read; checked against the running build and its options at start (another build: unverified, nothing claimed) and against the jar by tools/check.py --game (" + UT + "; not checked against a non-admin client on controlled server settings). In the game (lab): the mechanics table checked against the running 42.22.2 and found verified."),
    "RSP-03": ("partly", "Threshold (max items) and roll are said apart in text."),
    "RSP-04": ("partly", "Tick windows from the interval; unknown phase in MP said as unsure."),
    "RSP-05": ("partly", "Multiplayer evidence kept apart from single player; no other-player detection."),
    "RSP-06": ("met", "One outcome per building per day; " + UT + "."),
    "RSP-07": ("partly", "Where the loot rules cannot be read, a fixed set of intervals, 'no respawn' and 'something else' are weighed by revisits and said as a range, never the largest candidate by default; " + UT + ". Not visible in single player, where the rules are read."),
    "RSP-08": ("partly", "Revisit model on new contents seen, worded as revisits, not restock; " + UT + "."),
    "RSP-09": ("partly", "Groups by rules generation, mode, room kind and time; a sparse group borrows a prior from the groups beside it (other room kinds, same generation, mode and time bucket) only with enough across buildings and days and while they agree (Cochran's Q); disagreement splits it off and withholds a percentage (" + UT + "). No pooling across rules generations, modes or servers, and no wider server-wide prior."),
    "RSP-10": ("partly", "Prequential Brier against a constant baseline, with reliability bins per scope, saved and shown in the revisit text; " + UT + "; not seen in the game with real revisits."),
    "RSP-11": ("met", "Words until 100 outcomes, 20 buildings, 5 windows and beating the baseline; " + UT + "."),
    "RSP-12": ("partly", "A change of loot rules, of what the construction or safehouse rule says, or of the world (maps; in single player the saved seed and bounds) starts a new generation of evidence and containers seen under another are not compared with; saved places and routes are never touched (" + UT + "; not checked in the game). A multiplayer client cannot read the seed, so a change only it would show is not detected."),
    "TEL-01": ("partly", "Engine, tires, tow and load read (javap-checked); not exercised in a drive this session."),
    "TEL-02": ("partly", "Active time leaves pauses out and counts game speed; MP clock not modelled."),
    "TEL-03": ("met", "Expected time and steady-speed time with their assumptions; planned stays at stops are said apart (plus N at stops); " + UT + "; " + LAB + "."),
    "TEL-04": ("partly", "Refills, vehicle or tow changes and fuel lost standing still restart learning; not exercised in a drive."),
    "TEL-05": ("partly", "Contexts by vehicle, tow and heavy load, falling back to the vehicle; " + UT + "."),
    "TEL-06": ("met", "Welford moments with documented forgetting checked against hand-worked values; " + UT + "."),
    "TEL-07": ("partly", "The legs of a trip count once (the log of the ratio of their totals); the interval needs five trips and is widened up to twofold when the trips driven after it was shown leave it too often (" + UT + ", values worked by hand; not checked in a real drive)."),
    "TEL-08": ("partly", "Leaving the planned way three times near one place proposes avoiding it; " + UT + "."),
    "SYS-01": ("partly", "Modules per concern (docs/developing.md); no enforced boundaries."),
    "SYS-02": ("met", "Work queue with frame budgets; pack steps measured at about half a millisecond in plain Lua 5.1."),
    "SYS-03": ("partly", "No full-world scans per tick; not audited end to end."),
    "SYS-04": ("partly", "Hot paths bounded; best order is O(n^2) but spread over steps; not audited end to end."),
    "SYS-05": ("partly", "Measured with the mod's per-hook log (1 ms resolution) in single player and on a dedicated-server client: in steady play every hook and the tick stay at 1 to 2 ms per call. Each loader stage timed warm in the game (places, journal, revisits, travel, memory, packs): worst step 1 to 2 ms. On a cold load the logged worst frames vary from run to run (loader 14 to 138 ms, loot index 15 to 19 ms, the engine's street-file read up to 93 ms in one call) and could not be pinned on a step of KnoxAtlas when timed warm. No paired benchmarks, allocation or disk measures. The map layer with 100 stops through undiscovered country, measured in the lab (software rendering): about 15.5 ms a frame before the route drawing was kept and replayed, 3.4 to 4.6 ms after. A one-letter search (a, e) in the lab: worst step 1 to 2 ms, against 6 ms before the street phase was held to a budget; with a 28 km route on the map, 0 or 1 ms for almost every one of about 1900 steps, with a few of 3 to 28 ms in phases that asked nothing of the route, seen only while the route was drawn under software rendering and not traced to the search. A distance from the route: about 0.16 ms in the game on that route, the first after a change 0 to 1 ms. The full fingerprint check every minute: at most 1 ms."),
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
