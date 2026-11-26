# Traceability

Every requirement in PRD section 21, its status in this build, and the evidence. Written by `tools/trace.py`; `tools/check.py` fails when a requirement has no entry. Statuses: met (built, unit tests and an in-game check), partly (built in part or without all the evidence asked for), not built, blocked (with the reason), changed (by the user's choice in docs/approved-scope.md). Blocked, changed and not built are never counted as met.

Totals: 27 met, 82 partly, 0 not built, 1 blocked, 4 changed, of 114.

| ID | Requirement | Status | Evidence |
|---|---|---|---|
| DEP-01 | Independent client runtime | changed | The user chose normal server activation (approved-scope.md); independent activation on a server without Atlas is not promised. |
| DEP-02 | Workshop-first, Atlas-owned features | partly | No Loot Tracker or navigation mod is required (mod.info); not exercised with them absent on a dedicated server. |
| DEP-03 | Capability proof | partly | docs/capabilities.json records G1 to G7 from this build; several gates are untested or out of scope and are marked so. |
| DEP-04 | No simulation mutation | partly | Atlas only reads the world; no test proves no mutation. |
| DEP-05 | Lifecycle recovery | partly | World data survives reload in single player (lab); joining a dedicated server works (lab); reconnect, restart and update not tested. |
| DEP-06 | Build and platform scope | partly | Claims are for 42.22.2 on Linux only; no other build or platform was run. |
| DAT-01 | Game-first extraction | met | Items, rooms, buildings, roads and loot are read from the running game; checked in the game (single player, lab). |
| DAT-02 | Active configuration | partly | Active mods, sandbox loot rules and map are read; changes mid-session are not followed. |
| DAT-03 | Universal catalog | partly | Items, places, streets, saved places, routes, vehicles, settings, listed places and sources in one search; recipes not indexed. |
| DAT-04 | Safe discovery | met | No server scripts are run; packs are data only (Packs.lua); unit tests. |
| DAT-05 | Incremental invalidation | partly | A manifest of game version, KnoxAtlas version and active mods is compared on each load; changes are logged and said. The index itself is rebuilt each session in the background, not by partition. |
| DAT-06 | Evidence separation | partly | Seen, likely (loot tables) and listed (packs) are separate kinds; no general evidence model. |
| DAT-07 | Identity and coordinates | partly | Containers by square and index, vehicles by key id, buildings by game id; pack places by provider key. |
| DAT-08 | Compact relations | partly | Items and memory kept as text and columns; not measured against a budget. |
| DAT-09 | Coverage visibility | partly | Unknown values, hidden results and sources not in use are counted in search; unit tests. |
| SRC-01 | Extensible source registry | met | Provider registry from Workshop snapshot packs, per-provider on/off and per-field precedence; unit tests; checked in the game (single player, lab). |
| SRC-02 | Real adapter breadth | blocked | No real permitted provider pack exists; only test packs (lab/packs). Three independent providers not met. |
| SRC-03 | Rights and access ledger | partly | Licence, attribution and lineage shown per source; a source whose pack is no longer installed can have what is kept of it forgotten (unit tests; the write checked in the game); no access ledger or retention policy. |
| SRC-04 | Field-level mixing | met | Shared keys merge places; disagreements kept; saved places untouched; unit tests; checked in the game (single player, lab). |
| SRC-05 | Lineage deduplication | met | Same lineage counts once when saying how many agree; unit tests. |
| SRC-06 | Refresh controls | changed | Workshop delivery replaces live refresh (approved-scope.md): read on load and on request only. |
| SRC-07 | Protocol correctness | changed | No HTTP: Workshop packs only (approved-scope.md). |
| SRC-08 | Nonblocking transport | changed | No network transport: Workshop packs only (approved-scope.md); pack reading is in steps. |
| SRC-09 | Atomic refresh | met | A pack is taken whole or the kept copy is used, marked stale; unit tests; checked in the game (single player, lab) (pack cut short). |
| SRC-10 | Offline behavior | partly | Everything works offline; kept copies of packs used when a pack breaks. |
| SRC-11 | Private data boundary | met | Nothing is sent anywhere; packs are only read. |
| UX-01 | Native parity | partly | The game's map, symbols and controls stay; not compared feature by feature. |
| UX-02 | Reversible reveal | partly | Full atlas uses the map's own switch and is reversible; MP only where the server shows the whole map; checked in the game (single player, lab) (including a map opened after turning it on). |
| UX-03 | Unified workspace | partly | Explore, Plan and Memory views of one state; no separate Navigate view. |
| UX-04 | Viewport clarity | partly | Panels show only what was asked for; no clarity measurement. |
| UX-05 | Accessible input | partly | Mouse, keyboard and controller paths for main actions; large text and high contrast; not tested with a controller in this session. |
| UX-06 | Granular options | met | Settings with defaults, reset, world scope and search; unit tests; checked in the game (single player, lab). |
| UX-07 | Waypoints and collections | met | Saved places with notes, tags, folders, floors, visibility, import and export; unit tests; checked in the game (single player, lab). |
| UX-08 | Action clarity | partly | Actions live in menus with conditions; no usability study. |
| QRY-01 | Typed query model | met | Typed query parse and print; everything it can say can also be built by clicking (+ Filter and each condition's menu), through the same parser; unit tests; checked in the game (single player, lab). |
| QRY-02 | Granular facets | partly | Kind, category, mod and source facets with counts; a floor field for saved and listed places (unit tests); no region or floor facets. |
| QRY-03 | Explicit match scope | partly | ALL_OF WITHIN building or container; no room or area scope. |
| QRY-04 | Unknown semantics | met | Unknown and does-not-apply are separate and counted; unit tests. |
| QRY-05 | Real safe regex | partly | Regex with a step limit; not fuzzed. |
| QRY-06 | Universal names and aliases | partly | Names, ids and typos; no alias table. |
| QRY-07 | Saved searches | met | Saved searches with the mods and language they were made with; unit tests; checked in the game (single player, lab). |
| QRY-08 | Explanation | partly | Each result says why it matched; not every field. |
| QRY-09 | Persistent multiselection | met | Picks survive filtering with a snapshot; unit tests; checked in the game (single player, lab). |
| QRY-10 | Batch workflows | met | Show, collection, tag, compare, add to route, new route from picks; checked in the game (single player, lab). |
| QRY-11 | Corridor and detour | partly | along<N is a map distance to the route; Detour to here works out the driving detour per place; unit tests. |
| NAV-01 | Validated graph | partly | Roads from the game's street data; levels and overrides not validated. |
| NAV-02 | Exactness contract | partly | A* with an admissible bound (checked against an independent Floyd-Warshall by a review, 359 cases); no shipped oracle suite; edges touching a hard area close whole. |
| NAV-03 | Distinct objectives | partly | Fast, short, balanced, quiet, least fuel (the shortest way, said so); unit tests. |
| NAV-04 | Hard versus soft avoidance | partly | Never/avoid-if-possible roads and areas; hard rules never relaxed silently; unit tests; checked in the game (single player, lab) (area). |
| NAV-05 | Risk evidence limits | partly | Quiet route reads danger where it can and treats unknown as half; no sighting evidence. |
| NAV-06 | Multiple stops | met | Locks, order rules, optional stops, skip, way back, resume; unit tests; checked in the game (single player, lab). |
| NAV-07 | Drag and equivalent reorder | partly | Drag and menu reorder with undo; keyboard and controller reorder not checked. |
| NAV-08 | Order optimization | met | Best order is a labelled heuristic (nearest first, then 2-opt), worked out in steps and previewed before anything changes; dropped if the route changed meanwhile; unit tests; checked in the game (single player, lab) (100 stops: 126 steps, none over 1 ms, 14.6 km to 2.7 km). Not claimed optimal. |
| NAV-09 | Approach and floor handling | partly | Approach points for vehicles; floors kept on stops; a stop whose floor is known (ground floor included) is reached only on it, one whose floor is not known on any (unit tests); the floor menu checked in the game; not walked up stairs in the game. |
| NAV-10 | Navigation surfaces | partly | Route on the full map and minimap; checked in the game (single player, lab). |
| NAV-11 | Vehicle-relative guidance | partly | Maneuvers, follow/browse, zoom with speed; no heading-up (the map has no rotation for mods); not checked in a real drive this session. |
| NAV-12 | Reroute control | partly | Reroute after leaving the route for a while, not every frame; unit tests. |
| NAV-13 | Arrival semantics | partly | Arrival and done are kept apart from skipping; a stop reached without driving the road chosen for it is marked and said so, for that trip only; unit tests; the mark seen in the game with a road choice made by hand; not checked in a real drive. |
| NAV-14 | Disconnected and unknown routes | partly | Straight-line legs say why (no road, avoided, inside an area). |
| NAV-15 | Individual row/leg editing | partly | Stop rules and one-leg recalculation; only order changes are previewed. |
| NAV-16 | Explicit road traversal | partly | Must use, one way by heading, prefer, avoid if possible, never, per stretch between junctions; no part-intervals. |
| NAV-17 | Scoped recalculation | partly | This leg and from here on; no approach-only or best remaining via a road. |
| NAV-18 | Persistent road intent | partly | Road choices persist and are shown as lost when they no longer match; unit tests. |
| NAV-19 | Constraint reconciliation | met | Conflicts are shown with ways out the player picks; unit tests. |
| NAV-20 | Saved route library | met | Save, save as, load, rename, duplicate, tags, search, delete, import, export; the last five plans replaced or cleared are kept as drafts and can be restored (Recent plans); unit tests; checked in the game (single player, lab). |
| NAV-21 | Reuse versus resume | partly | Plans kept apart from trips; resume and start from a stop; unit tests; not checked across worlds. |
| NAV-22 | Transactional preview and undo | partly | Preview, apply only on the same revision, undo, redo; unit tests; checked in the game (single player, lab). |
| NAV-23 | Correct incremental reuse | partly | Legs reused when nothing they depend on changed; no turn-aware joins. |
| MEM-01 | Separate progress states | partly | Entered, counted, marked done and remembered contents are separate. |
| MEM-02 | Inspection validity | partly | Only containers on screen or moved into or out of count; MP synchronisation not validated. |
| MEM-03 | Post-action baseline | partly | The player's own transfers move the baseline; automation not covered. |
| MEM-04 | Remembered item search | met | Remembered contents searched with age; checked in the game (single player, lab). |
| MEM-05 | Identity continuity | partly | Containers no longer there are marked gone; moved containers not followed. |
| MEM-06 | Unknown completeness | partly | Building counts say 'at least' when not all was loaded; no basement handling. |
| MEM-07 | Change journal | partly | Journal of changes between visits as intervals with retention; unit tests; no synchronisation gaps or transformations. |
| MEM-08 | Private controls | partly | Exclusions, notes, saved places, reminders and retention; unit tests. |
| RSP-01 | Direct settings first | met | Loot rules read from sandbox options and the game's code (Restock.lua); unit tests. |
| RSP-02 | Versioned mechanics | partly | Rules follow 42.22.2 LootRespawn; no version table. |
| RSP-03 | Threshold versus yield | partly | Threshold (max items) and roll are said apart in text. |
| RSP-04 | Interval-aware timing | partly | Tick windows from the interval; unknown phase in MP said as unsure. |
| RSP-05 | Contamination | partly | Multiplayer evidence kept apart from single player; no other-player detection. |
| RSP-06 | Correlation control | met | One outcome per building per day; unit tests. |
| RSP-07 | Bounded hypotheses | partly | Where the loot rules cannot be read, a fixed set of intervals, 'no respawn' and 'something else' are weighed by revisits and said as a range, never the largest candidate by default; unit tests. Not visible in single player, where the rules are read. |
| RSP-08 | Revisit model | partly | Revisit model on new contents seen, worded as revisits, not restock; unit tests. |
| RSP-09 | Scoped pooling | partly | Groups by rules generation, mode, room kind and time; no pooling across groups. |
| RSP-10 | Prospective calibration | partly | Prequential Brier against a constant baseline, with reliability bins per scope, saved and shown in the revisit text; unit tests; not seen in the game with real revisits. |
| RSP-11 | Abstention and wording | met | Words until 100 outcomes, 20 buildings, 5 windows and beating the baseline; unit tests. |
| RSP-12 | Rule/profile changes | partly | A change of loot rules starts a new generation; world generation changes not detected. |
| TEL-01 | Actual vehicle reads | partly | Engine, tires, tow and load read (javap-checked); not exercised in a drive this session. |
| TEL-02 | Unit-aware clocks | partly | Active time leaves pauses out and counts game speed; MP clock not modelled. |
| TEL-03 | Two ETA meanings | met | Expected time and steady-speed time with their assumptions; planned stays at stops are said apart (plus N at stops); unit tests; checked in the game (single player, lab). |
| TEL-04 | Fuel contamination | partly | Refills, vehicle or tow changes and fuel lost standing still restart learning; not exercised in a drive. |
| TEL-05 | Context and pooling | partly | Contexts by vehicle, tow and heavy load, falling back to the vehicle; unit tests. |
| TEL-06 | Correct bounded moments | met | Welford moments with documented forgetting checked against hand-worked values; unit tests. |
| TEL-07 | Calibrated route uncertainty | partly | Interval from how earlier legs went after five; legs not split by correlation. |
| TEL-08 | Anomaly proposals | partly | Leaving the planned way three times near one place proposes avoiding it; unit tests. |
| SYS-01 | Explicit module boundaries | partly | Modules per concern (docs/developing.md); no enforced boundaries. |
| SYS-02 | Budgeted scheduling | met | Work queue with frame budgets; pack steps measured at about half a millisecond in plain Lua 5.1. |
| SYS-03 | No full-world tick scans | partly | No full-world scans per tick; not audited end to end. |
| SYS-04 | Big-O correctness | partly | Hot paths bounded; best order is O(n^2) but spread over steps; not audited end to end. |
| SYS-05 | Measured performance | partly | Measured with the mod's per-hook log (1 ms resolution) in single player and on a dedicated-server client: in steady play every hook and the tick stay at 1 to 2 ms per call. Each loader stage timed warm in the game (places, journal, revisits, travel, memory, packs): worst step 1 to 2 ms. On a cold load the logged worst frames vary from run to run (loader 14 to 138 ms, loot index 15 to 19 ms, the engine's street-file read up to 93 ms in one call) and could not be pinned on a step of KnoxAtlas when timed warm. No paired benchmarks, allocation or disk measures. The map layer with 100 stops through undiscovered country, measured in the lab (software rendering): about 15.5 ms a frame before the route drawing was kept and replayed, 3.4 to 4.6 ms after. |
| SYS-06 | Bounded learning/storage | partly | Memory, journal, statistics and packs are capped; unit tests. |
| SYS-07 | Crash-safe migrations | partly | Two copies, damaged files set aside, refuse to write over history that failed to load; unit tests; no downgrade test. |
| SYS-08 | Data-only external inputs | met | Pack lines validated with limits on lines, text, coordinates and counts; unit tests. |
| SYS-09 | Privacy and export | partly | Export asks what to include; logs are local; no redaction review. |
| SYS-10 | Failure isolation | partly | Hooks rest after repeated faults and the map keeps working; a broken pack does not stop the rest. |
| REL-01 | Full traceability | partly | This report covers every requirement; most lack in-game behaviour tests. |
| REL-02 | Real SP and MP testing | partly | Single player lab runs, and a private dedicated server with a non-admin client: Atlas runs, packs are read, sources are listed and undiscovered listed places stay hidden. Atlas was in the server's mod list (the user's choice). |
| REL-03 | Blind ground truth | partly | tools/check.py (CI) fails if shipped Lua refers to the lab REPL, the explorer or the test packs; the lab and tests are outside the shipped folder. No oracle-separated live suites. |
| REL-04 | Exploratory autonomy | partly | lab/explore.lua runs seeded random journeys (routes, rules, roads, areas, previews, undo, packs, reminders, searches) in the live game, checks invariants after each action and prints a replayable sequence; it found three bugs fixed in 2.2.0 (the way back moved first, a saved order that broke its rule on a new trip, a loop of order rules). No autonomous agent beyond it. |
| REL-05 | Honest reporting | met | This report marks blocked, changed and not built apart from met. |
| REL-06 | Original features and provenance | partly | Atlas owns its code; no provenance audit. |
| REL-07 | Clean reproducible package | partly | Shipped folder excludes lab and tests; not built from a clean checkout this session. |
| REL-08 | Update and publication control | partly | No publication without the owner; nothing published. |
