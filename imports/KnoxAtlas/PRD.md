# Zomboid Atlas
## Product requirements and engineering specification · v0.3

**Distribution:** Steam Workshop  
**Product:** General-purpose, client-side atlas, search, navigation, and exploration memory for Project Zomboid  
**Date:** November 8, 2026  
**Status:** Standalone implementation specification. Not an implemented mod, a runtime compatibility certification, or a record of completed gameplay tests.  
**Audience:** The implementation agent, maintainers, testers, and reviewers. No earlier conversation, personal map, user dataset, or previous PRD is required.

**Revision focus:** Atlas-owned tracking and navigation features; independently editable route rows and selected road sections; scoped recalculation; persistent road choices; and a complete save/load route library. This revision incorporates the entire specification rather than requiring an earlier version. Source research dates remain those of the cited baseline; this revision does not assert a new game/API verification.

> **Product promise:** Find anything the active game configuration can describe, understand the evidence for where it may be, select and organize destinations, and navigate with an interface that learns from legitimate local play—without installing Atlas on the game server or maintaining a handwritten world database.

**Non-negotiable distinction:** A game definition is not a live world observation; a live observation is not knowledge of an unloaded area; a prediction is not confirmation. The interface must preserve those distinctions without making the player study a technical manual.

---

## 1. Product decision and delivery contract

Build one cohesive Steam Workshop mod, not a collection of unrelated map windows. Its core is a locally generated atlas backed by active game definitions and accessible session state. External providers supplement missing coverage, names, classifications, or imagery through a replaceable adapter system. Private observations and navigation learning stay on the player's computer.

**Original implementation contract:** Atlas recreates and improves the relevant capabilities of Loot Tracker and the referenced navigation mods as its own integrated features. These projects are feature/UX references only—not products to bundle, fork, wrap, or require. Implement Atlas's own tracking, map UI, search integration, routing, and inference code. Do not copy their source code, assets, or branding, and do not make the work conditional on bundling permission. Players install Atlas for these capabilities; they do not need the reference mods on their client or server.

All production functionality runs on the client. Singleplayer, a non-host multiplayer client, and a hosted-session client are separate supported environments to prove. A host-only implementation does not satisfy multiplayer support. A server extension, admin account, server configuration change, game-integrity bypass, or access to a server's files must never be required for the promised product.

The intended installation is **Subscribe → enable Atlas and any explicitly declared utility dependencies → play**. Loot Tracker and the referenced navigation/map feature mods are not required dependencies. A mandatory external executable, Java injector, modified game archive, browser companion, or local service is not an assumed dependency. If the normal runtime cannot provide a required capability, report that requirement as blocked and supply a concrete alternative design for approval. Do not silently substitute an external planner or server-required mod and call the client-only requirement complete.

### What success looks like

A player opens the map, searches across arbitrary indexed items and places, combines several filters, selects results with checkboxes, and either displays them or creates an ordered route. They can drag destinations to reorder them, edit individual stop or leg rows, choose a road section that the route must use, recalculate only the approach or a wider explicitly selected scope, choose distance/time/fuel/risk preferences, and follow a vehicle-relative navigation panel. Named routes retain their stop order, chosen roads, and settings across save/load and can be reused without inheriting a previous trip's completion state. Searched containers retain useful item memory. On revisiting, Atlas separates actual changes from possible restocks and gradually improves useful estimates. Cached data and all private planning continue to work without an internet connection.

### Explicit exclusions

No autopilot, auto-looting, modification of loot rules, automatic inventory transfers, omniscient server inventory, remote zombie radar, private-player tracking, anti-cheat evasion, or remote code download. The mod does not force map privileges on servers that prohibit them. It does not need an account, cloud backend, subscription, or telemetry service. Developer test tools may control disposable test worlds; those tools are not part of the public runtime.

### Research baseline

The official site identifies 42.21 as stable and 42.22 as pre-release at the research date. This establishes a starting test matrix, not compatibility with future versions. The Indie Stone supports Lua modding and explicitly distinguishes unsupported Java modification/loader approaches. Official multiplayer documentation also describes server-authoritative inventory and timed actions. These facts make actual client-loading, observable-data, and transport probes mandatory. [S01](#source-s01)–[S03](#source-s03)

## 2. Feasibility gates before full implementation

Complete these gates with the smallest possible in-game probe. Record build, branch, OS, package hash, actual API calls, observations, logs, and a result of **passed / failed / unavailable**. API names in documentation are candidates to investigate, not proof that a method is Lua-exposed, safe, synchronized, or usable without a server mod.

| Gate | Required demonstration | Failure handling |
|---|---|---|
| G1 · Independent MP activation | Atlas executes after an ordinary player joins a private dedicated server whose mod list does not contain Atlas. Integrity checks remain enabled. Reconnect and restart also work. | Stop claiming client-only MP support. Investigate supported activation mechanisms; do not alter checksums or disguise a server dependency. |
| G2 · Map integration | Draw a reversible layer and route in the actual full map and navigation surface; retain existing symbols, notes, controls, and save behavior. | Identify exact missing binding or rendering capability; retain native-map access. |
| G3 · Local data access | Enumerate active definitions and ordered map/mod identity; read representative geometry/metadata without executing server-side scripts or altering world state. | Publish a per-domain coverage gap; do not invent a full-map extraction capability. |
| G4 · Safe external refresh | Use a supported client-accessible asynchronous or demonstrably nonblocking transport for permitted HTTPS data, cancellation, limits, and cache validation. | Manual files alone do not pass automatic refresh. No blocking HTTP on the game thread; mark this feature blocked until a compliant solution exists. |
| G5 · Trustworthy observations | Capture a fully synchronized container snapshot, player-origin transfers, and a later revisit as a non-admin MP client. Do not cause additional remote inventory reads. | Restrict tracking to observable events; classify incomplete samples as unknown. |
| G6 · Vehicle telemetry and timing | Read the player's current vehicle, position, motion, accessible parts/fuel/towing information, and appropriate clocks with known units. | Expose unavailable properties; use labeled estimates only where meaningful. |
| G7 · Persistence and packaging | A clean Workshop-layout installation saves private data outside the subscription folder; an update and reconnect retain it. | Fix packaging/migrations before public release. |

Official references expose candidate surfaces including item enumeration and file readers, script registries, sandbox options, container methods, vehicle scripts, live vehicle state, and vehicle-part contents. Each must still be tested through the actual supported client runtime. Public Java documentation must not be treated as a permission or availability guarantee. [S04](#source-s04)–[S10](#source-s10)

**Engineering autonomy:** The agent may inspect its legally installed game and active mod files, run disposable SP/MP sessions, create test fixtures, examine logs, and investigate alternative implementations. It must not require personal files from the requester, publish the Workshop item without authorization, or experiment on public servers.

## 3. User experience: one map, progressive complexity

### Main workspace

The map remains the central canvas. The default layout has a top search field, a compact row of filter chips, a collapsible results panel on the left, and a contextual inspector on the right. A route drawer replaces—not competes with—the inspector while planning. Sources, advanced filters, and diagnostics are drawers rather than permanent toolbars.

The four primary destinations are **Explore, Plan, Navigate, and Memory**. These are views of shared state, not separate copies of the map. Opening the map returns to its last useful state, except while driving when an optional navigation-first preference applies.

| Surface | Always apparent | Revealed only when needed |
|---|---|---|
| Explore | Search, active filters, visible result count, map, selection count | Nested query builder, provider conflicts, detailed provenance |
| Plan | Editable stop/leg rows, chosen-road chips, route alternatives, estimates, Save/Load, Start | Recalculation scope, dependencies, optimization limits, per-leg cost breakdown |
| Navigate | Next maneuver, distance, destination progress, Recenter, mute | Alternative routes, source age, advanced risk settings |
| Memory | Searched/visited state, last observation, remembered contents | Changes, event intervals, settings evidence, model diagnostics |

### Interaction contract

Search updates after a short debounce and preserves typing focus. Results are virtualized; map markers cluster by zoom. Checkboxes control selection, clicking a row opens its inspector, and a separate navigation action creates a route. These actions must not unexpectedly replace each other. A persistent selection tray makes selections survive filtering and pagination; it explicitly reports hidden selected results.

The bulk actions are **Show on map**, **Save as collection**, **Add to route**, and **Create route**. Displaying results never starts guidance. “Select this page” and “Select all matching” are distinct commands. A query snapshot and result count are recorded when selecting all; subsequent provider changes do not quietly replace selected entities.

Dragging a route card reorders stops with a visible insertion target. Keyboard Move up/down and controller reorder mode provide equivalent behavior. Undo restores the previous order. Locking a stop preserves its requested position or relative dependency, whichever the UI explicitly offers. Automatic optimization is opt-in and previews its changes.

Clicking an individual stop/leg row opens a scoped editor and highlights its geometry. Clicking a road opens a separate road inspector; it does not immediately change the route. **Use this section**, **Avoid this section**, **Recalculate approach only**, and **Recalculate remaining route** are explicit actions. A constrained road section is not an extra arrival stop. The same controls are reachable from the route drawer with keyboard/controller input. In route-shaping mode only, dragging a route line creates a previewed road constraint; ordinary map dragging still pans.

The Plan toolbar includes **Save**, **Save as**, and **Load**, plus a searchable **My routes** library. Loading previews the saved plan and its compatibility warnings; it does not start navigation or overwrite unsaved changes without a choice. A route revision preview highlights changed legs, summarizes time/distance/fuel differences and constraint conflicts, and offers Apply, Cancel, and Undo.

Panning during navigation enters Browse. A clear Recenter control restores follow mode. Do not snap back while a person is inspecting a location unless they enabled an auto-recenter delay. Map zoom must anchor at the cursor or controller focus and preserve the chosen floor where appropriate.

### Accessibility and visual clarity

Use readable text, meaningful icon shapes, keyboard focus, scalable panels, contrast presets, reduced motion, and colorblind-safe semantic styles. Color alone cannot distinguish observed, inferred, stale, blocked, and selected states. Support localized names and canonical IDs; long translated labels must not collide with route buttons. Design and test at 1280×720, 1920×1080, ultrawide, and increased UI scale. Steam Deck/controller support must be exercised as an actual interaction path, not inferred from mouse testing.

### Native-map parity

Before adding features, inventory the supported build's full-map and minimap behavior: pan, zoom, symbols, text notes, erasure/editing, position display, floors, controllers, map items where relevant, and other supported overlays. Make an explicit parity checklist and regression suite. Do not claim every legacy feature is preserved without that inventory. Atlas-off must restore original controls and drawing without deleting native notes.

### Reveal and minimap

Offer **Exploration-respecting** and **Full atlas** modes. Full atlas reveals available static map geometry through Atlas presentation, not weather fog, hidden actors, or remote inventories. Prefer a reversible overlay rather than rewriting exploration history. In exploration-respecting mode, static search results and route previews must follow the same spoiler policy as the map.

Integrate the native minimap when available. A compact Atlas navigation panel is a separately labeled rendering option, not proof that the native minimap is enabled. Respect server rules and actual client capabilities. Every chosen waypoint can be displayed on the full map, minimap, and guidance surface with independent visibility settings.

## 4. Universal entities, evidence, and scope

Do not hardcode a shopping list, named server, town, playstyle, or target item. Discover supported entity types from the active configuration and use canonical, namespaced identifiers.

Supported search domains include item and vehicle definitions, accessible recipes and tools, mapped buildings/rooms/fixtures, distributions and conditional spawn rules, location categories, user waypoints, personal observations, remembered contents, and route collections. A definition remains searchable even when its location evidence is unavailable.

### Evidence classes

| Class | Meaning | Forbidden implication |
|---|---|---|
| Definition | An active game/mod definition exists. | It necessarily spawns in this world. |
| Static placement | Applicable map data contains the object/feature. | The object still exists in the running save. |
| Possible source | A recognized distribution/rule connects an entity to a location class. | A specific instance is present or its loot weight is a probability. |
| Conditional spawn | A supported script/data rule defines a potential creation event. | Unknown conditions or one-time state have passed. |
| Personal observation | The player legitimately observed the contents/object at a known time. | Unseen changes since then are known. |
| User annotation | A private note, correction, exclusion, or imported claim. | It is an authoritative game property. |
| Inference | A model estimates an event, travel time, availability, or preference. | It is confirmed live state. |

Expose **source class, observation age, applicability, and uncertainty** separately. One arbitrary “confidence” number must not flatten all four into a misleading ranking.

**Scope key:** session/world identity + generation identity when available + map/mod load fingerprint + rules fingerprint + relevant character/profile. Reusing a server address, changing characters, or changing a mod list does not by itself establish either a new world or the same world. Where stable world identity is unavailable, warn and offer manual profile separation rather than silently combining histories.

## 5. Game-first acquisition and automatic adaptation

### Ordered acquisition policy

1. **Accessible current session state** for authoritative properties that are actually synchronized and verified.
2. **Resolved active game/mod definitions and map metadata** for static knowledge, using the actual load order and effective overrides.
3. **Permitted external providers** for missing domains, enrichment, independent comparisons, or optional imagery.
4. **Private imports and observations** as separate, provenance-preserving layers; cache only validated derivations and permitted provider content.

This is a semantic precedence policy, not an instruction to discard external evidence. A local observation should answer “what I saw”; a local definition should answer “what this build defines”; an external annotation may supply a useful name absent from both.

### Runtime-first extraction

Use runtime registries and already-resolved data where available. They better represent load-order overrides than an arbitrary text file. Fingerprint active mods, selected version directories, relevant files, adapter version, and applicable settings. Do not equate all subscribed Workshop mods with active session mods.

Where runtime enumeration is unavailable, use bounded, read-only parsers for recognized local declarative formats. Inspect shipped Lua tables or metadata without running server scripts, distribution functions, or arbitrary mod callbacks for discovery. Never call loot-generation routines simply to learn their output. Dynamic scripted behavior that cannot be safely interpreted receives a coverage gap and an adapter extension point.

Build the relation index lazily: **entity → rule/distribution/recipe → container/room/zone class → applicable mapped locations**. Keep the relation compact rather than materializing every item–location combination. Track unresolved IDs, unsupported conditions, overwritten definitions, missing map coverage, and uncertain joins.

### Change handling

At game/session load, check a small manifest. Reuse compatible derived caches; rebuild only changed partitions. During play, respond to validated setting/mod/map reload events if supported, otherwise recheck at safe lifecycle boundaries. A provider refresh cannot make local game definitions current after the local game changes. A route/search result carries the snapshot version used to produce it.

**No interpretation by guesswork:** Static road metadata is not a live road-obstruction scan. A locally installed server script is not proof that all its conditional branches are active. A default option value is not the server's current value. An undocumented reflective method is not a supported API merely because its class appears in a Java reference.

## 6. Many providers, controlled mixing, and external refresh

The system must support an extensible registry of independent providers, not a PinDrop/PZmap toggle. Data-source selection and base-map selection are independent. A user can use local roads, one provider's labels, another provider's classifications, and private memory together.

### Candidate research register—not a list of completed integrations

| Candidate/source family | Potential role | Access decision required |
|---|---|---|
| Active game and active local mods | Core definitions, map metadata, settings, observed state | Verify client exposure and scope. |
| PZmap and its open conversion/marker ecosystem | Interoperability, optional map-derived metadata and imagery | Separate MIT software rights from hosted datasets and copyrighted textures. [S14](#source-s14)–[S15](#source-s15) |
| PinDrop | Enrichment and map/search UX reference | No approved integration API was established here. Published terms restrict systematic harvesting without permission. Keep disabled until access is approved. [S16](#source-s16) |
| PZwiki / an approved MediaWiki endpoint or dump | Names, aliases, explanatory metadata and cross-links | Verify the actual endpoint, content license, revision provenance, permitted reuse, and limits; generic MediaWiki documentation does not prove a specific wiki is accessible. [S17](#source-s17) |
| KnoxToolkit | Potential location/category enrichment | An owner-published structured feed/export and reuse terms must be established; a readable site is not an API contract. [S18](#source-s18) |
| Map/mod authors' own repositories and published manifests | Versioned mod-specific metadata and declared compatibility | Confirm ownership, license, active version, and stable schema. |
| Other licensed community feeds and user-owned imports | Additional coverage and private annotations | Adapter registration, permissions, schema, and matching checks. |
| Workshop-distributed provider packs | Optional versioned external snapshots | Declare dependencies/rights and freshness; Workshop delivery is not arbitrary live HTTP. |

The official map address currently redirects to PZmap; do not count two aliases of the same underlying dataset as two independent sources. Likewise, several websites copying the same game extraction are not independent corroboration. [S19](#source-s19)

**Full-product diversity target:** support and ship at least three genuinely independent, permissioned external data adapters when access is obtainable, in addition to local extraction and private import. This is a release target—not a claim that three suitable public APIs have been verified. If permissions/transport prevent it, retain the requirement as blocked rather than inventing feeds or counting mirrors. There is no hardcoded two-provider ceiling.

### Provider contract

Each adapter declares a stable provider ID; upstream lineage; dataset and schema versions; supported builds/maps/mods; domain coverage; coordinate system and floors; attribution/license; allowed cache retention; authentication needs; rate limits; page/response limits; and capabilities such as incremental updates, validators, bulk download, region filtering, and offline retention.

The player can enable/disable each source, allow it for specific domains/regions, choose fallback or supplementary behavior, set precedence by field, and inspect disagreements. Disabling a source hides its contribution and cancels new requests but does not delete private waypoints. A separate action purges its cache.

### Refresh controls

Provide **Refresh selected**, **Refresh all enabled**, **revalidate current dataset**, and an explicit **rebuild local index** action. They do different jobs. A manual refresh can revalidate immediately but cannot bypass provider cooldowns or download prohibitions.

Each source has Manual / On-load when stale / Interval / Combined policies. Proposed presets are 1 h, 6 h, 24 h, and 7 d, plus a permitted custom interval. The provider's minimum interval overrides a more aggressive user value and is explained. Network access is opt-in, with one clear consent flow and remembered per-provider choices. Local manifest checks are always local.

On-load network refresh is queued after gameplay initialization, with jitter and a frame-health check, while cached results are immediately usable. Refresh happens only while the game is running; no background daemon or promise of updates while the computer/game is closed. Offline time only determines whether a refresh is due on the next launch.

### Cache and request behavior

Use HTTP validators such as ETag/Last-Modified where supported, honor cache directives and allowed retention, respect Retry-After/rate limits, back off with jitter, and cancel obsolete requests. Store content hash, fetched time, upstream revision/effective date, source policy, and applicability separately. A newly fetched old dataset is still old data. HTTP caching behavior must follow the provider contract and applicable protocol rules. [S20](#source-s20)

Start with at most two external requests in flight globally and one per provider, bounded response sizes, a total download budget, and no request in the render path. These are tunable engineering defaults. Validate into staging, build affected indexes incrementally, and publish one atomic dataset snapshot. Failed or partial refreshes retain the last valid snapshot with a visible stale/error indicator. Do not delete valid data because a source temporarily returns an empty response.

Data responses are data, never executable Lua/Java or UI markup. Use allowlisted HTTPS endpoints, validated redirects, decompression/size/depth limits, and sanitized text. Providers do not receive private inventory, route history, server address, character identity, or exact live position. Region/imagery requests may reveal viewed regions; disclose that and prefer coarse public-dataset requests.

## 7. Granular search, filter algebra, and regex

### Basic mode

Use one universal search with suggestions for names, aliases, IDs, categories, and saved searches. Field chips expose category, source, map/mod, region, floor, evidence, age, memory state, access, route detour, and applicable numeric properties. Multi-select controls use checkboxes and searchable option lists. Values come from the index, not a curated list of favorite items.

Multiple search groups can be combined with **ANY / ALL / NOT**. Specify whether matching applies to the same entity, container, room, building, nearby group, or coverage across a route. A building with two possible loot sources is not a container confirmed to hold both requested items.

### Advanced mode

A typed query AST is the source of truth. The visual builder and expression editor round-trip without losing parentheses, null semantics, or units. Save queries, share them as text/data, and preview parse errors without discarding valid edits. Invalid syntax does not execute a partial query that looks complete.

Illustrative syntax, to be implemented and documented:

```text
kind IN (item, vehicle)
AND (name MATCHES /pattern_a|pattern_b/i OR category IN (Category_A, Category_B))
AND source IN (local_game, provider_alpha)
AND evidence NOT IN (unverified_report)
```

```text
ALL_OF(item:Module.Item_A, item:Module.Item_B)
WITHIN building
AND route.detour <= 1200 tiles
AND observed.age <= 48 game_hours
```

`Module.Item_A`, `Category_A`, and provider IDs here are synthetic placeholders, not special product targets. A location-only query, recipe query, or remembered-inventory query uses the same system.

Unknown is not false. For example, `fuel >= 20` excludes an unknown fuel value but labels how many results lack that property; `fuel IS UNKNOWN` retrieves those records. Negation must not accidentally include unknowns as confirmed opposite values. Facet counts use the current query scope and display when coverage is partial.

### Regex contract

Deliver real, documented regular expressions—not silently substituted Lua patterns. Preferred baseline is a bounded Thompson-NFA-style implementation that fits the supported Workshop runtime, or a verified safe exposed engine. Support literals, groups, alternation, classes, anchors, common repetition, escapes, and documented flags. Reject unsupported backreferences/lookbehind with a useful message. Unicode behavior, normalization, case folding, and word boundaries must be explicit and tested.

The safe-engine references explain why avoiding unbounded backtracking matters; RE2 is a design reference, not an assumed native dependency available to Lua. [S21](#source-s21)–[S22](#source-s22)

Cap compiled expression size and input field length, prefilter with indexed constraints, compile once per query, cancel superseded queries, and yield between bounded batches. A malformed or expensive expression must never freeze rendering. A truncated search reports partial results and offers Continue/refine instead of claiming zero matches.

### Selection and routing

Results support multiselect, pinning, batch tags, comparison, lasso/rectangle selection where practical, and a persistent selection tray. Selection can remain purely visual. Creating a route asks for origin, endpoint/return preference, current/manual vehicle, visit order, and objective. An item definition without a location cannot be routed until a location candidate is selected.

## 8. Routing, controls, and navigation

### Graph construction

Extract a graph from validated active road/street metadata and supported map geometry. Resolve overlaps according to the effective map load order. Use proper intersection/level handling: two lines crossing in a drawing do not necessarily form a traversable junction. Deduplicate geometric artifacts without snapping unrelated nearby roads together. Missing data stays missing.

Road segments carry known geometry, direction restrictions if defined, surface/class, uncertain width/clearance, map provenance, and access status. Do not invent traffic rules or road classifications absent from the game. Allow transparent geometric inference for classifications, tagged as inferred and independently disableable.

For turn costs, the search state includes the incoming directed edge or an equivalent turn-aware state. Otherwise the cost of entering a junction depends on hidden path history and the usual shortest-path assumptions fail. Define graph/weights as an immutable snapshot for each search. Return the snapshot ID and cancel/recompute if material conditions change.

### Objectives and constraints

| Objective/control | Contract |
|---|---|
| Shortest | Minimum graph distance under explicit hard constraints; do not call a heuristic multi-stop order globally optimal. |
| Fastest estimated | Minimum modeled traversal time, including calibrated maneuver/delay terms; show assumptions and data coverage. |
| Fuel efficient | Minimum estimated fuel over feasible roads, with detour/time constraints if chosen; unavailable when no meaningful fuel model exists. |
| Lower exposure | Penalize credible risk evidence; do not claim safe roads or knowledge of unseen zombies. |
| Balanced | User-visible tradeoff using dimensionless normalized nonnegative terms; show its components. |
| Avoid highways | Off / Prefer avoiding / Exclude. Hard exclusion can produce no route. |
| Avoid dense zombie areas | Use supported static population priors and/or aged personal sightings; each layer is switchable. Unknown areas are not automatically safe. |
| Other controls | Surface restrictions, road width confidence, turns/U-turns, vehicle/trailer feasibility, manual no-go regions and temporary closures, region entry versus destination exclusions. |

A preference and a prohibition must look different. Never silently violate a prohibition to produce a route. Explain which constraint disconnects the destination and offer explicit changes. Vehicle-derived limits are enforced only when the necessary data is available; otherwise show a suitability estimate.

For a fixed snapshot, shortest routing uses A* with an admissible lower bound or Dijkstra. A distance heuristic can use straight-line distance in the same units. A time heuristic needs a validated upper speed bound; otherwise use zero. Fuel routing defaults to zero heuristic unless a valid lower-bound model is established. Negative costs are forbidden. Corridor pruning must either preserve an exactness proof or label the result approximate and offer a full search.

### Risk without omniscience

Store local observations only within legitimate visibility and available client state. A client-loaded zombie behind an unseen wall is not automatically a player sighting. Do not force streaming or request remote actor counts. Cache aggregated exposure by area, age it, and distinguish static population propensity from live observed presence.

A possible observation-aging rule is `w(age) = exp(-age / tau)` with configurable lifetime, blended with an applicable static prior. That is a modeling assumption, not proof zombies disperse exponentially. A negative sighting requires adequate observed area; failure to notice a zombie is not evidence that an entire region is clear. Repeated frames of the same encounter are one correlated observation cluster.

### Multi-stop planning

Preserve selected stop identities and user order. Support drag-and-drop, move commands, locked stops, optional visits, priorities, dependencies, skipped stops, reverse/roundtrip, and save/resume. Select approach/parking points separately from the target's exact floor/container coordinate. Do not route a vehicle into a basement or through a wall to reach an interior pin.

Offer **Optimize order** as an explicit operation. Use cached graph leg costs with a bounded insertion/relocation heuristic for larger plans; exact ordering may be offered for small unconstrained sets after benchmarking. Label optimized versus proven optimal. An interrupted optimization returns the best feasible order found, not an invalid partial itinerary. Retain the user's original order for undo.

A reordered stop invalidates only affected route legs when cost assumptions remain unchanged. Time-window/dependency effects may require wider recomputation and must be handled honestly. Carrying/towing requirements and driver availability are optional generic planning constraints, not hardcoded vehicle-specific scripts.

### Editable rows and selected road sections

A stop row, a calculated leg, and a shaping road constraint are separate concepts. A stop is a destination/visit objective; a leg connects objectives; a shaping constraint specifies where or how to travel without generating an arrival or acquisition event. Their icons, controls, and persistence must preserve the distinction.

| Selection | Per-element controls | Unchanged unless explicitly requested |
|---|---|---|
| Stop row | Edit label/note, target or approach, optional status, stop duration, order/lock; skip or remove | Other stop identities, global profile, saved version |
| Leg row | Inspect cost/geometry; select an alternative; add/remove a via-road or avoidance; choose recomputation scope | Other legs' explicit intent and the stop order |
| Road section on map | Inspect candidate road/floor/direction; **Must use this section**, **Prefer this section**, **Avoid this section**, or remove constraint | Existing destinations and settings |
| Saved route row | Preview, load, resume, rename, duplicate, tag/favorite, export, delete with confirmation | Current unsaved route until the player confirms a replacement |

**Must use** is the default for an explicit **Use this section** action. It means traverse the selected interval in the chosen permitted direction, not merely reach a nearby pin or touch an intersection. Select an entry/exit section with handles or a highlighted between-junctions default; do not interpret a click as requiring an entire highway. For parallel roads or overlapping floors, offer the actual candidates and show which one was chosen. Direction choices are **this direction** or **either permitted direction**; the latter must still respect validated road/vehicle restrictions. **Prefer** is a visibly softer request and can be omitted by the optimizer with an explanation.

Each shaping choice has a stable ID, an owning leg or explicit before/after stop relation, its order, direction, hard/soft status, and map-aware anchors. The drawer renders it as a removable, editable chip. Reordering/deleting stops must not silently discard or transfer a leg's road choices. Rebind only when the relationship is unambiguous and preview the change; otherwise flag **Needs review** and retain the intent for the player to resolve. A missed-turn reroute preserves every still-pending required road. Only actual valid traversal or an explicit user edit/skip satisfies or removes it; proximity alone does not.

### Recalculation scope and retained constraints

| Action | What Atlas may change | What Atlas must retain |
|---|---|---|
| **Approach only** | The path from the applicable origin/previous fixed boundary to the selected stop or road entry | The selected road traversal, downstream route geometry from the named join boundary, stop order, and all constraints |
| **Selected leg / through this road** | Connectors needed to reach and leave the chosen road within the selected leg | The required road section, other leg intent, locked anchors, stop order, and settings |
| **From this row onward** | Paths after the selected boundary | The completed/locked prefix, remaining stop order, required road choices, and settings |
| **Best remaining route via this road** | Remaining road paths under the current objective and declared editable scope | Required road choices, existing hard exclusions, vehicle constraints, and stop order unless **Also optimize unlocked stop order** is explicitly selected |

Always display the actual start and retained join boundaries. During active guidance the applicable origin can be the player's current validated position; during planning it is the plan's declared fixed/current-position origin or previous stop. If a new road has no downstream join yet, a through-road edit may add the necessary exit connector, but **Approach only** cannot silently invent a new suffix. Offer the wider scope explicitly.

Changing only an approach is not a promise of a globally optimal whole itinerary: label it **Best within the retained route**. Wider optimization can improve the remaining path without changing the requested road or stop order. Altering stop order is a separate opt-in operation and must respect locked stops, dependencies, and shaping relations.

Every candidate uses the effective distance/time/fuel/risk objective, highway/surface/region restrictions, vehicle/trailer feasibility, and applicable local evidence. **Must use this section** never overrides a hard exclusion. For example, selecting a highway while **Exclude highways** is active produces a clear conflict with explicit resolutions: choose another section, remove that road choice, or approve a narrowly scoped exception/settings change. A soft preference may be outweighed, but is not silently deleted. Preserve the user's old valid plan while conflicts are resolved; if new information has also invalidated it, pause unsafe guidance and mark it invalid rather than presenting it as safe.

Plan edits are transactions: immutable input revision → cancellable preview → feasibility check → atomic Apply. While a preview runs, unaffected guidance can continue only while still valid. Apply rejects stale results produced before another edit, vehicle change, or material graph update. Rapid row edits and dragging debounce/coalesce; do not run a whole graph search on every pointer movement. Undo/Redo restores both intent and a compatible calculation, or recalculates restored intent when its cached geometry is no longer valid.

### Constrained-path correctness and incremental work

Use ordered road constraints on the existing turn-aware graph. A required road is a traversal obligation with entry/exit and direction semantics, not an unconstrained coordinate waypoint. Account for the arrival edge and transition cost when reconnecting a retained suffix. Independently taking the cheapest point-to-point path to each anchor can be wrong when its arrival direction changes turn legality or total cost; carry the necessary boundary state or search a layered state graph containing both the turn-aware position and constraint progress.

For **either permitted direction**, evaluate legal entry/exit alternatives jointly; never pick the locally nearest entry and assume it yields the best whole route. For approach-only edits, treat the preserved suffix's reconnect state as a boundary condition. An exact claim is made only within the selected scope and fixed cost snapshot. Do not claim globally optimal multi-stop ordering from a heuristic.

Invalidate only legs/subpaths whose endpoints, ordered road obligations, applicable constraints, vehicle profile, topology, or material costs changed. Reuse other cached geometry only when its complete dependency signature remains compatible. A time-dependent objective or changed towing/fuel state can propagate effects downstream; revalidate/recalculate those dependent estimates and paths as needed. Explain unavoidable broader work rather than promising every edit is constant-time. A retained road that is now disconnected, blocked by a hard rule, or missing from the active map requires user review; it must never vanish from the plan in order to produce a route.

### Saved routes, templates, and trip progress

Provide a private **My routes** library with names, notes, tags/favorites, search, sorting, last-modified time, compatibility status, and a compact preview. Support Save, Save as, load/replace, duplicate, rename, delete with confirmation, and validated import/export. Adding stops from another route is a separate explicit action, not a side effect of Load. Autosave recovers an unfinished working draft; it does not silently overwrite a named saved plan. Warn about unsaved changes and provide Save / Discard / Cancel before replacing one.

Persist the player's intent: origin policy (fixed or current position), target and approach identities/floors, stop order, locks/dependencies, chosen road intervals and direction, hard/soft choices, local blocks, vehicle-profile preference, objective, and effective settings overrides. Record applicability and map/mod identity, provenance, and the calculation version. Cached paths/ETAs are disposable derivatives, not the sole saved representation.

Loading normally restores the route's own explicit preferences rather than silently substituting changed global defaults. Show differences and offer **Keep saved settings** or **Apply current settings**. Mandatory current runtime/server restrictions and actual vehicle infeasibility still apply; they cannot be bypassed by loading an old plan. Cross-world/template import previews and resolves every incompatible target or road anchor. Never transfer observations, inferred stock state, or trip progress into another world's knowledge.

Offer **Start new trip**, **Resume this trip**, and **Start from selected stop** separately. A reusable route template stores planning intent without completed-visit state; an execution instance stores reached/skipped stops and satisfied road obligations, separate from loot/objective completion. Reconnect/resume restores eligible progress and recalculates from the current position; it does not teleport the player back to a saved origin. Starting a new trip resets execution progress, not the saved route or its constraints. Reversal revalidates directions, fixed-order dependencies, and approach suitability; it is not merely reversing a polyline.

On load or update, match saved road anchors against active map identity, floor, directed geometry, and endpoint context, with bounded spatial tolerances. A transient graph-edge index alone is insufficient persistence. A unique compatible match can be remapped with notice; ambiguous or missing matches stay visible as **Needs review**, never snap automatically to a neighboring road. Offline loading uses compatible local/cached data. Missing external enrichment does not delete a user's plan or authorize fabricated geometry.

### Guidance

Provide north-up, heading-up, and game-isometric display modes. Heading-up rotates the navigation display, not the game camera. Use player/car position, a stable map match, approach direction, and route geometry to create left/right instructions. Handle reversing, stopping, parallel roads, junction ambiguity, teleports, road exits, and walking transitions. Auto-zoom should reveal upcoming junctions without oscillation.

Proposed starting cadence: 5–10 Hz telemetry samples, approximately 5 Hz progress/map matching, render interpolation, and event-driven reroutes with debounce. A complete path search must not run every frame or because an irrelevant distant data record changed. Heading jitter and replan thrashing are acceptance failures.

Arrival completes navigation to a stop, not a loot objective. A user must confirm inspection/acquisition or an observed interaction must support that state. Off-network final guidance is a labeled bearing/approach, never a fabricated drivable road.

## 9. Exploration memory and container observations

Implement Atlas's own tracking subsystem with original code, UI, and persistence. Recreate and improve the useful capabilities referenced by Loot Tracker: inspection state, searchable remembered contents, map presentation, change detection, and revisit planning. Add Atlas's observation quality controls and calibrated respawn intelligence as specified below. This is built-in Atlas functionality—not a bundled copy, fork, wrapper, or add-on to Loot Tracker. Loot Tracker must not need to be installed on either client or server. Optional interoperability with unrelated gameplay mods must never become a requirement for core tracking.

### Separate state dimensions

Track **entered**, **inspected**, **observed empty**, **contents remembered**, **changed since last observation**, and **manually marked complete** separately. Inspecting a container does not mean emptying it. Walking through a building does not mean inspecting every room. A display such as “7 of 9 known containers inspected” must say **known** if the full building/container inventory is not established. Unloaded basements and mod interiors cannot be silently counted as cleared.

Item memory is searchable through the universal query engine. Remember the post-interaction contents the player left, with the last valid observation time, rather than retaining only the contents present before the player removed items. Support excluded containers, private collections, bookmarks, personal notes, and optional reminders.

### Observation lifecycle

Capture only contents legitimately made available through ordinary gameplay. Merely being near a container, a speculative UI entry, or a partially received inventory packet is not a completed inspection. Use a validated synchronization-complete signal when available; otherwise record the uncertainty of a bounded stabilization heuristic. Time spent deliberately inspecting may be configurable. Transfers initiated by the player or a supported auto-loot integration can provide inspection evidence after confirmation, not at button-press time.

For every inspected container, maintain a **pre-interaction snapshot**, a journal of confirmed player-origin additions/removals, and a **post-interaction baseline** after the relevant transactions settle. Compare the next pre-interaction snapshot to that last baseline. Coalesce duplicate UI updates. Queue snapshots while a transfer is unresolved; do not train on a temporary empty list.

### Snapshot fields

Store world/profile key; stable container locator; floor; parent/building identity and identity confidence; natural/player-created/moved/unknown origin; known claim or protection status; container class; synchronization quality; item counts by canonical ID; optional reliable instance IDs; relevant observable state transformations; last observed and last baseline times; own transfers; and privacy flags.

A coordinate alone is insufficient identity: furniture may be moved, replaced, or destroyed. A runtime object pointer is not persistent identity. Prefer a verified stable ID, then a composed map/object/container locator with generation and replacement checks. Unknown identity changes quarantine the old history. Vehicles, corpses, dropped bags, player storage, and natural fixtures have different lifecycles and must not share a naive respawn model.

Use the game's verified count semantics for respawn eligibility, not UI stack count, weight, volume, or recursively counted bag contents. Nested contents are remembered only when legitimately inspected; do not recursively expose unseen bags. Freshness changes, crafted/transformed items, splits/merges, repairs, mod conversions, and container replacement are potential confounders.

### Observable changes

Let `B_j(x)` be the multiplicity of canonical item type `x` in the previous post-interaction baseline, and `O_j(x)` the next synchronized pre-interaction observation. Define:

```text
added_j   = sum_x max(0, O_j(x) - B_j(x))
removed_j = sum_x max(0, B_j(x) - O_j(x))
```

These are **net detectable type-count changes**, not a complete event log. Equal counts can hide replacement; retained instance IDs may improve detection only when ID stability is verified. A type transformation can produce both an addition and a removal without loot respawn. Adjust for confirmed own transactions and known transformations before interpretation.

Keep observation time distinct from event time. Without a trustworthy event timestamp, a change occurred within an interval between valid observations. The time the client learned about new contents is not necessarily when the server inserted them.

## 10. Respawn intelligence: direct properties before inference

### The three quantities that must never be confused

**Eligibility threshold:** a rule deciding whether a container may receive respawned loot at its current count. The historical official description of `MaxItemsForLootRespawn` is an eligibility rule, not a guarantee of final contents. Current documentation exposes related sandbox fields, but the exact comparator and execution rules must be validated against the supported installed build. [S06](#source-s06), [S25](#source-s25)

**Refill yield or observed occupancy:** how much content happens to be added or remains after a restock and other activity. This varies with rules, randomness, capacity, and player interference.

**Timing/availability:** when a qualifying restock may occur and whether any new contents will still be present when the player returns. A known interval does not prove an individual container is currently stocked.

### Direct setting discovery

Probe accessible synchronized settings first. Candidate domains include loot interval, eligibility threshold, time-since-visit blocking, construction restrictions, safehouse rules, applicable loot modifiers, and relevant mod settings. Source states are **verified session property**, **locally exposed but synchronization unverified**, **manual override**, **inferred**, or **unavailable**. A non-null local default is not automatically the remote server value.

Build a versioned rule adapter from the actual relevant game implementation. Record the verified eligibility predicate, scheduling/time basis, location eligibility, construction/claim checks, and exceptions. Do not hardcode an old build's `.ini` location, default value, inequality, or schedule. Test the adapter with a non-admin client against controlled server settings. ItemPicker/loot structures are useful discovery references, not a reason to invoke generation functions. [S26](#source-s26)

Direct known properties outrank statistical estimates of those same properties. Persistent contradictions trigger “custom behavior or incomplete rule coverage” and a diagnostic—not automatic replacement of an authoritative setting by a guessed one.

### What the client cannot reconstruct exactly

The client may not know other players' visits, removals, deposits, unseen construction, server-only rules, unloaded chunk checks, or intervening restocks. It cannot infer unique server settings merely by observing a few final container totals. The product must still be useful through conservative bounds and revisit recommendations, but missing information must remain visible.

The player's own revisit may affect a visit-based respawn restriction. Model that feedback explicitly: recommend a useful revisit window rather than repeatedly reminding the player to return early and postpone eligibility. Observations obtained because Atlas recommended a visit are also a selected sample, not a random survey of the entire server. Unvisited containers and intervals with no follow-up are missing observations, not failed respawns. Keep the inspection policy in evaluation metadata and use held-out areas/windows to detect self-reinforcing bias.

A predicted restock must not request, load, or mutate the target container. No automatic “checking” by opening remote inventories, teleporting, or refreshing authoritative world data. All learning is passive from normal client observations.

### Interpreting the proposed “same items plus one” example

Assume a test build has the verified strict rule `count < M`. A container is left with four items and later has those four plus one. That establishes a net addition, not its cause. Even if a natural refill were confirmed and the pre-refill count were known to remain four, it would support only `M >= 5`, not `M = 5` and not a final-content cap of five.

Repeatedly seeing five unchanged items does not provide repeated independent confirmations of a threshold. No change may reflect ineligibility, no scheduled opportunity, another player's visit, unsuccessful rolls, or new loot taken before inspection. Different natural containers and separated windows can add evidence, but cannot remove these identifiability limits by repetition alone.

## 11. Mathematical model, confidence, and global learning

The following is a proposed implementable model contract, not a claim that its parameters have already been calibrated. Keep the first production model small, inspectable, and versioned; do not introduce a large neural model or a remote inference service.

### 11.1 Three independent outputs

1. **Rule status:** known properties or conservative hypotheses about threshold, schedule, and eligibility.
2. **Change classification:** observed additions/removals with candidate explanations, such as natural restock, player action, transformation, or synchronization uncertainty.
3. **Revisit utility:** likelihood of detecting useful new contents on a comparable future visit, conditional on the observation policy and available data.

Only the first can claim a server setting, and only with direct verification or explicitly qualified inference. The third can become useful even when the true server mechanics are not identifiable. Do not rename a revisit prediction as a confirmed respawn probability.

### 11.2 Hypothesis support with hidden causes

For a valid observation interval `j`, let `Y_j = 1` mean a net detectable new-content signal after excluding confirmed own actions and recognized transformations. Let a candidate mechanics hypothesis be `h = (threshold, schedule family, interval, phase, rule scope)` where applicable. Include disabled/unknown/custom-mechanism hypotheses rather than forcing every server into one finite interval list.

One explicit observation model is:

```text
b_j(h) = e_j(h) * r_j(h) * d_j(h)
p_j(h) = b_j(h) + (1 - b_j(h)) * a_j(h)
L_j(h) = p_j(h)^Y_j * (1 - p_j(h))^(1 - Y_j)
```

Here `e` is the probability of an eligible opportunity, `r` the probability of natural replenishment conditional on that opportunity, `d` the probability its addition remains detectable at observation, and `a` the probability of a non-natural detectable signal conditional on no detectable natural addition. These conditional definitions avoid assuming that every positive observation was a restock. Unknown other-player activity broadens these terms; it must not be silently set to zero.

The current baseline count is not necessarily the pre-respawn count: unseen removals can change eligibility. Therefore `e_j(h)` marginalizes or bounds that uncertainty rather than always substituting the last observed count. Without defensible nuisance estimates, maintain ranges or qualitative hypothesis support and do not display a precise posterior percentage.

A bounded implementation may maintain at most 128 mechanics hypotheses plus residual “other/unknown” support and update in log space. Candidate generation must expand/refine when the boundary is reached; an integer search cap must never become an inferred server cap. If a quality weight is applied as a tempered likelihood, label the result **support score**, not an exact Bayesian probability.

### 11.3 Scheduling and interval censoring

Use the verified game-time scheduling implementation when available. Do not assume “last opened + interval” or a Poisson process is the actual game rule.

For an explicitly validated periodic candidate with period `T` and phase `phi`, the number of potential ticks in `(l, u]` is:

```text
K = floor((u - phi) / T) - floor((l - phi) / T)
```

If each of those eligible opportunities independently produces a detectable result with probability `q`, then `P(at least one) = 1 - (1 - q)^K`. Eligibility/detection varying by tick requires `1 - product_k(1 - q_k)`. These are conditional models, not a claim that the game uses independent rolls or performs work while a chunk is unloaded.

Sparse visits can fit several periods/phases equally well. Preserve those alternatives and show a window or Unknown. A change observed between two inspections provides an interval for detectable change, not an exact insertion timestamp or proof it was the first restock in that interval.

### 11.4 Empirical revisit model

Build a simpler companion model around the observable question: **“On a comparable revisit after this elapsed game-time window, did I detect new contents?”** Group by compatible world/rules profile, container/location class, elapsed-time bucket, eligibility evidence, and contamination context. Keep the grouping coarse to avoid sparsity and an exploding model count.

For appropriately separated, comparable binary observations in a group, a Beta–Bernoulli baseline is:

```text
p ~ Beta(alpha_0, beta_0)
posterior = Beta(alpha_0 + successes, beta_0 + failures)
mean = (alpha_0 + successes) / (alpha_0 + beta_0 + successes + failures)
```

Use a weak documented prior when data are absent. A parent prior can borrow from other compatible groups or a frozen earlier training window; do not count the same observations as both prior evidence and new data. The probability describes the stated detectable-change outcome among comparable visits, not true natural restock causality. Identical type/count replacements remain outside that outcome unless stable IDs detect them.

Use retained, bounded cohorts or explicitly documented forgetting. Fractionally decayed pseudo-counts are an approximation, not a literal independent-trial posterior. Availability can decline after restock because others loot it; do not force a monotonic “longer wait always means more available loot” curve without supporting evidence.

### 11.5 Correlation, pooling, and contradictions

Consecutive UI ticks, repeated checks of one unchanged container, and multiple containers in one refill event are correlated. Group observations by building/area and plausible opportunity window. Do not multiply confidence as though 100 containers checked in one store during one event were 100 independent experiments.

Share learning first within compatible container classes and rules profiles. Promote broader server-wide priors only after cross-building and cross-window validation. Keep a scope ledger and evidence lineage so related claims are not counted twice. New servers never inherit settings as if known. Generic travel priors may transfer only as low-confidence priors with compatible units and vehicle definitions.

If contradictions accumulate, widen uncertainty, split a mis-specified group, or retire a model generation. Direct setting changes create a new rules generation. Do not delete raw recent evidence to hide a bad prediction. Limit adaptation rate so a single player deposit cannot retune the whole server.

### 11.6 Calibration and confidence display

Store a forecast before the revisit and evaluate it only afterward. Use prequential holdout outcomes, temporal splits, and building/area cluster splits; do not test on the observations just used to fit the forecast. For binary outcomes report Brier loss `mean((p - y)^2)`, reliability bins, sample counts, and uncertainty. A constant baseline and a “no claim” abstention policy must be included in evaluation.

Until calibration and adequate independent coverage exist, show Low/Medium evidence and broad windows, not false precision. An initial policy may require at least 100 prospective outcomes across 20 buildings and five separated windows before enabling percentage display, plus acceptable held-out reliability. Those counts are conservative product gates to validate, not a mathematical guarantee. If a confidence claim cannot be calibrated, keep it qualitative.

### 11.7 Player-facing language

| Evidence | Suitable UI copy |
|---|---|
| Direct rules; unknown current condition | “Next eligible restock window …; current contents unverified.” |
| Strong but indirect trend | “Likely worth revisiting; based on comparable visits.” |
| Expected window elapsed | “Past expected window; not checked again.” |
| Net additions observed | “New contents observed; cause uncertain.” |
| Known player deposit | “Player-added contents; excluded from restock learning.” |
| Conflicting or sparse evidence | “Insufficient evidence to estimate.” |
| Known disqualifying rule | “Not eligible under the known rule,” with the rule and scope. |

A timer expiring must never repaint a building as confirmed restocked or fully unsearched. Preserve its historical inspection state and add a separate stale/revisit indicator.

## 12. Vehicle-aware time, fuel, and local learning

### Read the actual current vehicle

On enter/exit, confirmed part changes, tow changes, and relevant setting changes, resolve the active vehicle script and the player's current vehicle state. Candidate inputs include dimensions, mass, engine parameters, speed, fuel quantity/capacity, accessible part condition, cargo/load where exposed, towing partner, and enabled game modifiers. Official vehicle/script/part references show relevant surfaces, but exact Lua exposure and units remain a G6 test. [S08](#source-s08)–[S10](#source-s10)

Read immutable script properties once per definition generation, not every frame. Update live values at bounded cadence or events. Do not infer real cruising speed directly from maximum speed or engine power alone. Unknown tire, road, load, or trailer information stays unknown.

### Two time estimates

**Steady-motion estimate:** `remaining_graph_distance / chosen_cruise_speed`, using consistent units. Current measured speed may be an optional cruise input only when stable; stopped/reversing states cannot produce a meaningful “infinite” or artificially optimistic ETA. Label this estimate as ignoring future stops and hazards.

**Expected driving time:** predicted road traversal plus maneuver and learned obstruction delays. It excludes voluntary looting/AFK time by default; optional planned stop durations are separate. Real-time ETA uses active wall-clock time, not a fixed conversion from game hours. SP pause/fast-forward and MP clock behavior must be tested and modeled. Arrival clock times must disclose that future pauses and disconnections are not predicted.

### Travel model

For segment `e`, let `L_e` be graph distance and `mu_r(context)` the estimated active seconds per distance unit for its compatible vehicle/road context. Then:

```text
expected_time(route) = sum_e L_e * mu_r(context_e)
                     + sum_turns expected_turn_delay
                     + expected_residual_obstruction_delay
```

Avoid double counting: either the base travel-rate model includes ordinary turning/obstruction delays or those terms are modeled separately. Define that feature accounting explicitly. Residuals attributed to zombies must come from legitimate contextual observations; an unexplained delay should not be labeled zombie traffic.

Collect completed traversals or sensible grouped subtrips, not one statistically independent sample per frame. Exclude teleports, unresolved map matches, pauses, deliberate long stops, collisions under recovery, and out-of-scope time acceleration from the ordinary-speed model; retain them as separate diagnostics where useful. Prefer coarse road/vehicle classes before per-edge models so new areas remain usable.

### Fuel model

Use directly observable quantities and recognized consumption logic where available. A controlled interval with start/end fuel `F0,F1`, known refueling `R`, and known manual removal `S` has apparent consumption `F0 + R - S - F1`. Unknown leaks, tank swaps, external changes, and coarse/unstable synchronization can invalidate that interval. Do not call every fuel drop driving consumption.

Aggregate across enough fuel change to exceed gauge/packet quantization. Separate idle burn, distance-dependent travel burn, and repeatable maneuver/acceleration costs only when data can identify them. A practical route estimator is:

```text
expected_fuel = sum_e L_e * estimated_fuel_per_distance(context_e)
              + expected_idle_seconds * estimated_idle_rate
              + separately_modeled_maneuver_costs
```

Use consistent fuel/time units and no duplicated costs. The efficient route can be longer than the shortest route. Present alternatives with estimated time/fuel and uncertainty. A fuel-efficient label is unavailable—not fabricated—when coverage is inadequate. Route-to-refuel suggestions distinguish a mapped fuel source from recently observed remaining supply.

### Bounded sufficient statistics

For a scalar rate/delay model, an exponentially weighted online moment update can use:

```text
W1  = rho * W + w
Q1  = rho^2 * Q + w^2
mu1 = mu + (w / W1) * (x - mu)
M21 = rho * M2 + w * (x - mu) * (x - mu1)
```

Initialize/reset safely when total weight is zero; `0 <= rho <= 1` controls forgetting. `W^2 / Q` is a weight-based effective sample-size diagnostic, not a correction for correlated gameplay. Treat clustered trip counts separately. Stable moment summaries can be merged across compatible batches; incompatible worlds/vehicle definitions cannot be merged merely to save space.

Use conservative shrinkage toward a parent class when a vehicle/road bucket has little data. Store residual quantile summaries or a small bounded reservoir for empirical intervals. Do not sum per-segment variances as if all delays were independent; calibrate route-level uncertainty against held-out completed trips. A repeated route can improve its own estimate without making unrelated roads appear well measured.

### Other useful learning

Within the same bounded local system, learn preferred approach/parking points, repeated missed turns suggesting bad graph geometry, recurring blocked approaches, useful source freshness intervals, and which search facets a player chooses to pin. Geometry anomalies require a visible correction proposal or source fix; user driving habits must not silently delete roads. No learning may change hard routing constraints or privacy settings without consent.

## 13. Settings: granular without a wall of controls

Provide a searchable Atlas section in the game's Mods options and context links from the relevant map panel. Separate **Basic** and **Advanced** controls. Every option has a meaningful label, units, default, reset action, scope, and explanation of its cost/effect. Hide unsupported controls with a reason rather than leaving them apparently functional. No server sandbox setting is required for a personal preference.

| Group | Required controls | Proposed initial behavior |
|---|---|---|
| Map | Reveal/spoiler mode, orientation, labels, floor behavior, clustering, contrast, opacity, panel sizes | Preserve native behavior until the user chooses Full atlas. |
| Search | Debounce, fuzzy matching, aliases, default entity scope, ANY/ALL scope, regex, remembered filters, page/marker caps | Simple search first; advanced filters discoverable. |
| Navigation | Follow/recenter, auto-zoom, maneuver size, units, sound, arrival radius, reroute sensitivity | Stable follow; explicit Browse state; text guidance always available. |
| Route | Objective, highway/surface/region rules, turn penalties, risk layers, manual blocks, route order/optimization, recalculation scope, selected-road behavior | Constraints and scope visible; approach-only and whole-route edits are distinct; no silent relaxation. |
| Route library | Draft autosave/recovery, save/load defaults, template versus trip, saved versus current profile, confirmation and import/export options | Named plans are never silently overwritten; load previews applicability; resume differs from new trip. |
| Vehicle | Auto-detect, manual profile, trailer assumptions, cruise input, fuel reserve, time/fuel learning | Auto-read available state; unknowns visible. |
| Memory | Inspection dwell, included container types, item detail retention, own-storage exclusion, labels, reminders | Passive tracking; no remote requests. |
| Respawn | Direct-property use, inference toggle, qualitative/validated percent display, contamination sensitivity, notification cadence | Direct evidence first; abstain on weak/conflicting history. |
| Providers | Enable per provider/domain, precedence, refresh now, on-load, interval, rate limit, stale policy, cache purge | External access opt-in; usable local/offline experience. |
| Storage | Cache/RAM budgets, observation retention, aggregate lifetime, export/import, forget profile | Private plans never silently evicted to make room for public data. |
| Performance | Balanced/low-overhead presets, batch budgets, overlay caps, diagnostics | Auto-throttle background work during frame pressure. |
| Controls | Rebind map/search/recenter/stop/mark actions; mouse/controller behavior | No collisions with core movement/combat input. |
| Privacy | External access list, export redaction, observation logging, learning reset | No uploads or telemetry by default. |

Configuration is layered: global defaults → optional world profile → temporary session choices. A current vehicle's inferred model is data, not a hidden override of user preferences. Export presets separately from private observations. Switching a profile must show which settings changed.

## 14. Architecture: small modules, explicit boundaries

Use a modular client application, not microservices, a database server, or an event bus framework for its own sake. A small explicit scheduler and versioned data contracts are enough unless measurements prove otherwise.

| Module | Owns | Must not own |
|---|---|---|
| GameBridge & capabilities | Supported runtime probes, read-only game access, normalized events/clocks | UI policy, speculative facts, server mutation |
| Acquisition & adapters | Local extraction, provider contracts, schema normalization, change manifests | Rendering, route computation, execution of fetched code |
| Store & index | Versioned records, provenance, spatial/text indexes, bounded private persistence | HTTP decisions or gameplay actions |
| Query | AST, facets, matching, regex, result explanations, selection snapshots | Route guidance or live scanning |
| Router & navigation | Graphs, map matching, constraints, multi-stop legs, maneuvers | Inventing inventory or population data |
| Memory & learning | Valid observations, rule adapters, inference, vehicle/trip statistics | Changing containers or certainty labels without evidence |
| UI controllers & views | Accessible interactions, presentation, undo, settings | Database scans in render callbacks |
| Shared infrastructure | Budgeted scheduling, cancellation/version tokens, diagnostics, migrations | Unbounded polling or silent global side effects |

Prefer narrow function contracts and dependency injection only at these boundaries. Keep pure query/route/math functions testable without a game. GameBridge converts live objects into small immutable records; do not retain loaded world objects indefinitely or pin chunks through accidental references.

### Event and job policy

Events invalidate the smallest relevant partition. Jobs are coalesced by key and snapshot version, processed in bounded slices, cancellable, and prioritized: input/render safety → navigation progress → requested search/route → observations → persistence → refresh/reindex/learning. Lua coroutines are cooperative yielding, not background CPU threads. A blocking native call cannot be made safe merely by putting it inside a coroutine.

Do not rescan the entire map, all loaded items, every container, or every vehicle on each frame/tick. Poll only when no adequate event exists, at a bounded cadence, against a bounded set. New map tiles/observations are indexed incrementally. Source updates are staged; a consumer never mixes half of one dataset version with half of another.

### Error boundaries

One provider, malformed import, unsupported map, or model error must not disable the native map. Circuit-break a failing adapter, retain compatible data, display a small actionable status, and keep local waypoints usable. Recovery actions distinguish reindex, public-cache purge, private-memory reset, and full profile deletion. Never solve a failure by automatically deleting the user's plan history.

## 15. Complexity, frame budgets, and storage limits

**Performance requirement:** negligible measured impact on supported test systems, not the impossible universal promise of literally zero additional computation. Publish target hardware and workload, compare paired baseline/Atlas runs, and inspect frame-time tails and stutters—not just average FPS. Numerical budgets below are release targets to validate, not measured results.

### Complexity contract

Let `V,E` be route graph states/edges after turn expansion, `N` indexed entities, `P` touched posting entries, `C` filtered regex candidates, `m` regex program size, `L` candidate string length, `k` selected stops, `b` objects handled in one observation batch, and `H` mechanics hypotheses. Let `r` be the number of ordered shaping obligations after expanding multi-edge road intervals into the required progress states; count this expansion rather than just the number of UI chips.

| Operation | Target complexity / boundary |
|---|---|
| Road graph build | Linear in input plus indexed intersection/snap work; naive all-segment pair comparison is prohibited. Actual geometric worst cases must be reported. |
| Single route | Binary-heap Dijkstra bound `O((V + E) log V)`; A* usually explores less but has no blanket constant-time promise. Memory `O(V + E)` for resident graph plus bounded search state. |
| Turn-aware graph | Count expanded states/transitions explicitly; a high-degree junction can increase transitions quadratically in degree. Do not quote the unexpanded graph size. |
| Ordered road constraints | A layered-state formulation has up to `O((r+1)V)` states and `O((r+1)E)` transitions; binary-heap search can cost `O((r+1)(V+E) log((r+1)V))`. Count alternative directions/boundary states; cap input and work. Do not silently solve an unrestricted unordered mandatory-road problem. |
| Scoped route edit | Revalidate/recompute affected dependencies only; each affected search still has a graph-search bound. UI invalidation is not the same as shortest-path computation. No claim that a one-row edit is always constant-time. |
| Indexed text/Boolean filter | Proportional to accessed posting lists/intersections, with a declared worst case of scanning all matching postings. |
| Spatial lookup | Expected indexed query plus returned candidates; pathological cases may be linear. Bound viewport outputs. |
| Regex after prefilter | Thompson-NFA-style `O(C * m * L)` time, with expression and candidate limits; never unbounded backtracking. |
| View rendering | Proportional to visible clusters, simplified route geometry, and visible list rows—not total dataset size. |
| Snapshot/difference | `O(b)` for observed item entries using canonical counts; no world-wide container sweep. |
| Mechanics update | `O(H)` per accepted observation cluster; cap candidate count and processing cadence. |
| Trip/model statistics | Constant work per bounded feature bucket; cap buckets and residual samples. |
| Multi-stop costs | At most `O(k^2)` distinct directed legs if a full matrix is needed, each with a graph-search cost; do not call this merely `O(k^2)` overall. |
| Order heuristic | Bounded insertion/relocation; `O(k^2)` per simple sweep with cached arc costs, potentially `O(k^3)` when every proposal revalidates `O(k)` constraints. Cap both `k` and sweeps. |
| Exact stop ordering | Optional small-instance dynamic programming can cost `O(k^2 * 2^k)`; never use it on arbitrary checkbox selections. |

Full-corpus regex, map geometry parsing, provider decoding, merging, and graph generation must be resumable or performed in a verified nonblocking path. A “fast average” is not sufficient when the worst case freezes gameplay.

### Initial measurable budgets

| Workload | Starting target, relative to identical baseline |
|---|---|
| Idle Atlas hooks | p95 <= 0.15 ms/frame; p99 <= 0.35 ms/frame additional CPU time |
| Active navigation | p95 <= 0.75 ms/frame; p99 <= 1.5 ms/frame additional CPU time |
| Full-map interaction | p95 <= 2 ms/frame; p99 <= 4 ms/frame additional work at the declared marker/workload cap |
| Background scheduler | Normal <= 1 ms/frame; stop optional work under frame pressure; no indivisible Atlas job > 2 ms during play without investigation |
| Warm local search | First useful results within 150 ms p95 on reference workload, without blocking frames |
| Single-leg route | Useful result within 500 ms p95 on reference workload; long paths show progress/cancel and retain previous guidance |
| Warm startup | Use compatible cache immediately; no mandatory network wait; expensive rebuilds progressive |
| Hot metadata/index/model memory | Target 96 MiB, configurable hard working-set cap around 128 MiB; native shared map allocations measured separately |
| Optional imagery memory | Separate explicit cap; it cannot silently consume the metadata budget |
| Disk cache | Default 256 MiB public/derived cache, 32 MiB observation detail, 16 MiB aggregates, plus protected user-authored data with warnings |

Targets must be adjusted through measured evidence on minimum/reference hardware and recorded in the release report; lowering a target after failing it requires an explicit product decision. UI counts and partial coverage remain honest under memory pressure. Do not pretend that a million Lua objects fit a small budget without measuring their actual overhead.

### Retention and consolidation

Keep a small recent observation journal for debugging/changes, the latest valid per-container state while retained, and bounded aggregate models. Compact completed trip details into grouped moments/quantiles; discard unnecessary breadcrumbs. Use segmented caches and LRU eviction for reloadable public partitions. Evicted private observations become “not retained,” not “never visited” or “empty.” User-created waypoints, routes, and notes are protected; provide export and storage warnings instead of silently dropping them.

Handle garbage-collection pressure, string duplication, temporary arrays, route simplification, and index rebuild peak memory. A staged update must account for old + new data at once; use partitioned commits when a full duplicate would exceed the cap. Persistence is batched and crash-safe, not one full-world serialization per item transfer.

## 16. Data contracts and persistence

Use compact, versioned records. Examples below are synthetic and establish required semantics, not a mandated database technology. JSON is an interchange format; the runtime may use a more efficient safe representation after measurement. Never deserialize cached text by executing it.

### Canonical record

```json
{
  "schema": 1,
  "entityId": "item:Module.Item_A",
  "kind": "item",
  "displayNames": {"en": "Example item"},
  "definitionFingerprint": "opaque-version-token",
  "properties": {"category": "Category_A"},
  "claims": [{
    "claimId": "claim:synthetic-1",
    "evidenceClass": "possible_source",
    "sourceId": "local_game",
    "lineageId": "game-build-and-file",
    "applicability": "matched",
    "locationRef": "building:synthetic-1",
    "conditions": [{"field": "exampleRule", "value": null}],
    "observedAtGameHours": null,
    "fetchedAtUtc": null,
    "certainty": "conditional"
  }]
}
```

An unknown value is null/explicitly unknown, not zero. Claims retain independent provenance and conditions. Use IDs and joins rather than duplicating entire source records in every result. Different source claims are not averaged into a synthetic coordinate. Strong-ID matches can unify entities; uncertain spatial matches remain candidates with tolerances and floor/map compatibility checks.

### Provider manifest

```json
{
  "providerId": "provider_alpha",
  "adapterVersion": 1,
  "lineageId": "independent-upstream-alpha",
  "domains": ["labels", "locations"],
  "accessStatus": "permission_pending",
  "enabled": false,
  "transportCapability": "unverified",
  "coordinateSpec": {
    "frame": "pz-world-tiles",
    "axes": ["x", "y"],
    "floorField": "z"
  },
  "compatibility": {"builds": [], "maps": [], "modFingerprints": []},
  "refresh": {"onLoadIfStale": false, "intervalSeconds": null},
  "cache": {"retentionAllowed": null, "maxBytes": 8388608},
  "attribution": null,
  "licenseRecord": null
}
```

Unknown permission or transport cannot be treated as enabled. Imagery pixel coordinates require a validated transform to world coordinates. Store the transform version and test control points. Basement floors, map offsets, instanced interiors, and overlapping mods require explicit identity support. Unsupported spaces get an unsupported badge rather than inaccurate pin placement.

### Observation and prediction

An observation stores container identity/confidence, snapshot revision, pre/post role, item-count semantics, synchronization quality, observed game time, session-monotonic timestamp, own-action linkage, origin/protection classification, and the relevant profile/rules generation. A prediction stores its creation time, model/version/scope, input snapshot, output meaning, uncertainty, expiry, and later evaluation result. Predictions never overwrite observations.

### Route plan

Keep three logical records, which may share a simple versioned local file rather than requiring three services:

| Record | Required fields / semantics |
|---|---|
| **RoutePlan** | Stable plan ID, schema/revision, name/notes/tags, created/modified times; applicable map/mod identity; fixed/current origin policy; ordered stable stop IDs with approach/floor, durations, optional/lock/dependency state; routing objective/profile/overrides; ordered road constraints; provenance and applicability warnings |
| **RouteExecution** | Plan ID and revision; world/profile identity; new/resume origin resolution; reached/skipped stops and satisfied/pending road obligations; current progress and clocks; separate objective-completion state |
| **RouteCalculation** | Input plan revision; graph, constraint, vehicle, evidence, and model signatures; derived legs/geometry/maneuvers/costs; dependencies, feasibility/coverage, approximation flags; disposable cached result |

A road constraint includes its own stable ID, relation to stop/leg boundaries, order, required/preferred/avoided status, map/floor identity, entry/exit geometry anchors, permitted direction, and any explicit limited exception. Transient edge IDs can accelerate a same-snapshot lookup but cannot be the only persisted identifier. Model an edit's scope and retained boundary state explicitly; keep a bounded Undo/Redo history and a recoverable draft separate from named saved revisions.

Reject stale calculations whose input signatures no longer match. On import, validate schema/version, size/count limits, IDs, coordinate/floor bounds, direction, dependency cycles, and constraint semantics in staging before touching the current plan. Unsupported future schemas are read-only/exportable; corruption cannot overwrite a valid plan. Export is data only, with a review step for private names, routes, and profile fields. No imported file executes code or changes game/server rules.

### Local durability

Write in a documented player-writable Atlas directory outside the Steam subscription tree. Partition by private profile/world and public dataset scope. Use checksums, versioned segments, atomic replacement where supported, or a generation-pointer/journal approach that survives interruption. Maintain a small recovery snapshot and test migration failure, truncated files, and out-of-disk behavior. Do not assume Steam Cloud backs up these files.

Cache deletion and uninstall must not damage the world save or native map. Migrations never execute remote code. A newer unsupported schema opens read-only or offers an explicit export; it must not be silently overwritten by an older version.

## 17. Automated validation in the real game

The testing system is a deliverable, not a note saying “test manually.” It must exercise **every requirement ID** and every shipped setting through observable behavior in SP and MP where applicable. Unit tests, screenshots, and a mock engine alone do not establish in-game success.

### Three layers

**Pure-domain layer:** query parser/AST, regex, joins, route algorithms, matching, inference math, moment merging, serialization, and migration. Use property tests, randomized fixtures, malformed inputs, independent route oracles, and invariants. This layer runs frequently without a game.

**Live deterministic layer:** actual licensed game clients, a disposable SP save, and a controlled private dedicated server with at least two clients. The Atlas test subject is a normal non-admin client. The server does not list/install production Atlas. Neutral fixture content and a test-only oracle/harness may run on the private server to establish ground truth, but are not production dependencies and cannot feed secret state to Atlas. A second clean client creates realistic visits, deposits, removals, and contention. Test a hosted-session client separately so host privilege does not hide a dedicated-client failure.

**Agent exploratory layer:** the test agent chooses destinations, builds queries, reorders stops, drives, revisits, changes settings, reconnects, and investigates unexpected results within an allowlisted disposable environment. It is not limited to calling narrow assertion helpers. Record seeds, actions, screenshots/video where useful, logs, source snapshots, and minimized reproductions. Turn discovered failures into deterministic regressions.

### Test oracle separation

Ground truth may include exact spawn times, hidden server options, other-player actions, and actual container state. Atlas is allowed only its normal client observations. Compare after the run. A client that passes because the harness injected server truth into its model has failed the core client-only test.

Use normal UI input for end-to-end tests of search, selection, routes, settings, and navigation. Calling `setRoute()` directly does not test drag-and-drop. Server commands can set up a test scene but cannot substitute for the user behavior being asserted. Screenshot comparison is supplementary; assert the actual route, selected entities, persisted state, and model output semantics.

### Required environments

Test the declared stable build and a separate pre-release smoke lane; fresh install and upgraded install; offline and permitted-provider online; vanilla and representative supported map/item/vehicle mods; absent/hidden settings; native minimap on/off; keyboard/mouse and controller; low and normal frame rates; large datasets; SP pause/fast-forward; dedicated MP latency/loss/reconnect; hosted MP; and supported operating systems. Additional builds/platforms remain unclaimed until tested.

Use separate test personas and isolated world directories. Do not send automated traffic to public game servers or scrape providers during fuzz tests. Use protocol-faithful local HTTP fixtures for failure cases and a small permitted live-provider smoke test for each shipped adapter. Mock success does not prove an actual provider endpoint works.

### Traceability and completion

Every requirement maps to a live scenario or an explicitly justified pure test plus its corresponding integration behavior. Every settings entry contributes generated tests for default, change, invalid input, persistence, reset, and unsupported states. A requirement is not complete because code exists. It is complete only when the required artifacts and applicable behavioral evidence pass.

The machine-readable test report records requirement ID, environment, build/mod/package hashes, result, observed/expected values, evidence paths, duration, resource measurements, and reason for any exclusion. **Blocked is not passed.** “Not applicable” requires a real scope reason, not missing equipment or an unimplemented feature. No public claim of client-only MP, full external refresh, or predictive calibration is allowed while its gate is blocked.

### Safe agent autonomy

The agent may create and destroy disposable worlds, vary test settings, reproduce scenarios, inspect permitted installed sources, synthesize hostile provider data, and minimize failures. It may not alter public servers, weaken integrity checks, publish packages, access unrelated personal saves, or upload private observations. The shipping package must exclude all scenario mutators, secrets, oracle channels, and developer automation endpoints.

### Cadence as a development requirement

Run pure tests on changes; targeted live suites after affected feature changes; the full SP/dedicated-MP suite on release candidates; and automated soak/exploratory runs on the maintainer's test infrastructure. This specifies the development process, not a scheduled task created by this PRD. A game-launch failure or missing licensed test instance produces an explicit blocked report rather than fabricated gameplay results.

## 18. Behavioral scenario catalogue

Each suite expands into SP and non-host MP cases where meaningful. Suite names are stable so requirement traceability and automated reports can use them directly.

### T01 · Installation, independent activation, and lifecycle

Start with clean subscription-style directories. Enable Atlas locally, join a dedicated server without Atlas, and observe a unique harmless UI marker and local persistence. Repeat reconnect, server restart, character change, hosted-session join, disable/re-enable, and package update. Assert integrity checks remain enabled, no Atlas server files are needed, and a second clean client functions normally. Run the Atlas subject with Loot Tracker and all referenced navigation/map feature mods absent on both client and server; Atlas's own required features must still pass their behavioral suites. G1 failure blocks the MP release claim.

### T02 · Native parity, reveal, and map input

Exercise every item in the build-specific parity inventory before/after Atlas. Add native symbols and text; toggle reveal; inspect floors; use minimap on/off; unload Atlas. Verify symbols persist, exploration history is not unintentionally rewritten, hidden-world actor data is not exposed, and native controls remain available. Test zoom anchoring, panning, focus, and input conflict recovery.

### T03 · Accessible workspace and settings

Use mouse, keyboard, controller, small display, increased scale, long translations, and contrast modes. Tab through all controls; reorder stops without a mouse; verify disabled controls explain why. Generate default/change/persist/reset/invalid-value tests from the full settings schema. Assert per-profile scoping and that a setting change takes visible effect without a server modification.

### T04 · Local extraction, load order, and capability gaps

Generate synthetic item/vehicle definitions and two overlapping fixture maps with controlled overrides. Check effective IDs/values against the installed configuration, not alphabetical filenames. Add/remove a mod, change relevant definitions, restart, and confirm only affected caches rebuild. Hide a method or use an unsupported format; show incomplete coverage without crashing or evaluating server code. Detect unknown recipe/spawn conditions and keep the entity searchable.

### T05 · Multiple providers and independent lineage

Load three independent synthetic providers plus a mirror with distinct licenses/builds/floors. Enable per-domain mixing, alter precedence, and inspect provenance. Verify the mirror does not increase independent corroboration; a wrong-build map is quarantined; private corrections persist; disabling a source removes only its contribution. Repeat a limited contract smoke test against every real permitted adapter shipped.

### T06 · Refresh, HTTP failure, and offline recovery

Exercise manual, interval, on-load-stale, and combined refresh. Return not-modified, malformed/truncated data, timeout, rate-limit response, schema change, redirect, oversized/decompression-bomb input, and empty-but-invalid datasets. Verify backoff/cancellation, no blocking gameplay call, correct freshness semantics, atomic commit, and reuse of the last valid cache. Disconnect internet and restart; private data and cached navigation/search still work. A revoked retention policy cannot be ignored merely to preserve offline behavior.

### T07 · Query semantics and universal catalog

Generate multiple arbitrary entity types, aliases, numeric fields, nulls, sources, and locations. Execute equivalent visual/text queries with nested ANY/ALL/NOT, checkboxes, field units, evidence filters, and grouping scopes. Compare results with an independent fixture evaluator. Confirm unknown properties are not treated as zero, location-unavailable definitions remain findable, selection survives filtering, and “select all” captures a stable result set.

### T08 · Regex, localization, and adversarial search

Test supported syntax/flags, Unicode cases, invalid expressions, unsupported constructs, catastrophic-backtracking patterns, overlong inputs, rapid typing, and cancellation. Compare accepted syntax with an independent oracle appropriate to the declared subset. Verify no Lua-pattern substitution, no render-thread stall, and honest partial-result reporting. Persist/reload saved expressions without semantic drift.

### T09 · Ordered route UI and itinerary semantics

Select arbitrary located results, choose Show only, then Create route. Reorder by drag, keyboard, and controller; lock a stop; add a dependency; skip a stop; undo; save/reconnect/resume. Ensure Show does not start guidance, hidden selected results are disclosed, source refresh cannot replace a selected entity, interior targets use a valid approach, and arrival does not mark contents collected. Exercise per-row target/approach/optional-duration edits and verify their settings do not leak into unrelated rows. T21 and T22 extend this suite with directed road constraints, scoped recalculation, and the full saved-route lifecycle.

### T10 · Graph validity and shortest-path correctness

Use a tiny independent fixture graph with directed edges, two geometric crossings on different levels, disconnected regions, and turn costs. Compare route cost with a separately implemented Dijkstra oracle over the correct expanded state. Test map overlaps, updated topology, impossible destinations, off-network labels, and stale-search cancellation. Any approximate/pruned path must be labeled; a claimed exact path must match the oracle.

### T11 · Constraints, risk, and route-order optimization

Toggle highways/surfaces/regions between preference and hard exclusion. Check manual closures and floor/clearance uncertainty. Supply aged sightings and static priors without hidden actor data. Verify unknown does not mean safe, prohibitions are not relaxed silently, and route rationale is understandable. Compare small stop sets with an independent exhaustive optimum, verify large heuristic results are feasible, preserve locks/dependencies, and test time-budget cancellation without losing the original order.

### T12 · Live driving and maneuvers

Actually traverse a controlled route in-game through each direction, stopping/reversing, missing a turn, using parallel roads, towing, exiting/reentering, and panning the map mid-drive. Assert relative turn directions, follow/recenter behavior, arrival/skip state, appropriate rerouting, no oscillation, and minimal route recomputation. Test low FPS and network jitter. A direct teleport does not substitute for driving this suite.

### T13 · Vehicle identity, ETA, and fuel

Drive different vehicle definitions/conditions/load/tow combinations. Record ground-truth completed travel and actual fuel deltas. Exercise stop, pause, SP fast-forward, refuel, siphon, tank swap, leak/confounder, gauge quantization, and telemetry unavailable. Verify consistent units, separate steady-motion/expected ETA, correctly scoped learning, uncertainty/abstention, no double-counted delays, and no false fuel-efficiency claim. Evaluate pre-recorded predictions on held-out trips.

### T14 · Inspection and memory truth

Open a container deliberately, briefly pass it, transfer items, allow a supported auto-looter to act, then revisit. Delay inventory synchronization and send duplicate updates. Verify only valid inspections count, the post-interaction baseline is correct, nested bags are not secretly exposed, search finds remembered contents with age, and known/unknown building completion is honest. Repeat across basements and container classes.

### T15 · Interference and identity

A second player deposits, removes, rearranges, and replaces contents while the subject is away. Move/destroy/replace furniture, transform item types, change a claim, and inspect player-created/dropped/mobile containers. Verify ambiguity, own-action exclusions, identity quarantine, and contamination handling. A deposit must not establish a global respawn interval or threshold.

### T16 · Direct rules and conservative inference

Vary known server rules in a private test world while the subject remains non-admin. Compare exposed settings to oracle values and distinguish hidden/default/unverified states. Hide rule visibility and run natural and contaminated refill sequences. Test the four-to-five-item example, unchanged plateaus, count above/below thresholds, variable yields, construction/claim restrictions, and disabled restock. Confirm no unique threshold is inferred from insufficient evidence and official settings outrank learned hypotheses.

### T17 · Time, uncertainty, and calibration

Generate separated and correlated observation windows, multiple matching periods/phases, unknown intervening visits, server pauses, reconnects, clock discontinuities, and rules changes. Forecast before revisits, then score held-out outcomes. Check interval-censoring, confidence abstention, no “confirmed restocked” after a timer alone, cross-world isolation, and rollback of overconfident pooling. Compare Brier/reliability/interval coverage with simple baselines; fail predictions that are confidently wrong under the test's declared calibration contract.

### T18 · Persistence, migration, import, and privacy

Crash during a write/refresh, truncate data, exhaust quota, update schema, downgrade, uninstall/reinstall, change profile, import an old/new/hostile file, and purge only public cache. Verify private waypoints survive appropriate operations, backups recover, counts/ages are not falsified after eviction, and native saves remain intact. Capture outgoing requests to assert no server address, player identity, route, or inventory is sent. Exports show a review/redaction step.

### T19 · Scale, frame tails, and long-session soak

Replay paired baseline/Atlas workloads: driving through dense loaded areas, full-map searches, rapid route edits, observation bursts, external refresh, cold rebuild, and large mod catalogs. Record p50/p95/p99/p99.9 frame times, worst Atlas job, allocation/GC pressure, memory/disk, queue depth, and cancellation latency. Run a sufficiently long soak to expose growth; declare its duration in the report. Enforce hard caps, coalescing, stale-job cancellation, and progressive degradation without lost private data.

### T20 · Workshop package and autonomous exploration

Validate actual package metadata, version directories, dependencies, licenses, documentation, privacy disclosure, build support, and absence of dev harness/oracle files. Confirm the package and dependency metadata do not bundle, require, or delegate core features to Loot Tracker or the referenced navigation/map feature mods. Verify that Atlas owns the implementation of those features and that feature-reference links are not presented as bundled components or affiliations. Test the same packaged artifact that would be uploaded, not only a development folder. The exploratory agent performs cross-feature journeys and adversarial actions under the allowed boundary, records minimized failures, and verifies fixes. Publication requires owner authorization and a complete release report.

### T21 · Per-row edits, required roads, and scoped rerouting

Through real UI input, select a route row and then a specific road section. Preview and apply **Approach only**, selected-leg/through-road, from-row-onward, and best-remaining-via-road edits. Verify the selected directed interval is traversed, unrelated retained geometry/stop order is unchanged when valid, all active preferences and hard restrictions remain applied, and wider recomputation is disclosed. Test a soft road preference separately from Must use. Verify that touching an endpoint, crossing the road on a different floor, or passing near it does not satisfy traversal.

Use independent tiny-graph oracles with an arrival-direction-dependent turn restriction and with two legal directions whose locally nearest entry is globally worse. Compare exact claims within the declared scope; test infeasible approaches while a fixed suffix is retained. Create conflicts with highway exclusion, closures, vehicle limits, changed map geometry, and removed/reordered stops. Confirm constraints remain visible and no fallback silently drops them. During actual driving, miss a turn before a required section and verify the replan still uses it unless explicitly changed. Inspect progress after valid traversal and after a low-confidence map match.

Exercise mouse, keyboard, and controller equivalents; line dragging only in shaping mode; Undo/Redo; cancellation; rapid edits; concurrent vehicle/data changes; and an old job finishing after a newer one. Assert only the current feasible revision can apply, previous valid guidance remains usable where appropriate, and already-invalid guidance is paused. Measure actual affected-leg work and frame times; a UI-only flag is not evidence of incremental routing.

### T22 · Route library, templates, saved preferences, and resume

Create a route with arbitrary stops, required/preferred/avoided road sections, direction, locks, per-route settings, and a current-position origin. Save, rename, tag/favorite, search, duplicate, Save as, delete with confirmation, export, and import. Modify an unsaved draft; Load must offer Save/Discard/Cancel. Crash/restart and update the Workshop-layout artifact; verify draft recovery and that named saved plans are unchanged unless explicitly saved.

Start a new trip, reach some stops/road obligations, disconnect, and Resume from a different current position. Separately Start new trip and Start from selected stop; check planning intent versus execution versus objective-completion state. Test fixed-origin behavior, reversed routes with directional restrictions, saved-versus-current settings, current restrictions that conflict with saved choices, and cross-world template use without transferred observation/progress data. A load must preview rather than auto-start guidance.

Change graph IDs without changing geography, then split/remove a required road and introduce parallel/overlapping candidates. Verify unique compatible reattachment versus visible Needs review; never silently discard constraints or substitute nearby roads. Test offline compatible loading, a disabled enrichment provider, missing coverage, incompatible schema, oversized imports, cyclic dependencies, corruption, and exhausted disk. Repeat the relevant UI/lifecycle flows in SP and a non-host MP client with Atlas absent from the server and reference feature mods absent everywhere.

### Embedded math fixtures

These fixtures require no personal dataset:

- **Threshold:** under a verified strict predicate, a confirmed event with known pre-count 4 supports `M >= 5`; never infer equality from a post-count of 5.
- **Periodic ticks:** with `T=12`, `phi=0`, `l=5`, `u=29`, `K=2`; with `q=0.5`, the conditional at-least-one signal probability is `0.75`. Mark the assumptions explicitly.
- **Net change:** baseline `{A:2,B:1}`, next snapshot `{A:1,B:1,C:1}` gives one detectable addition and one removal; it does not identify their cause.
- **Moments:** update and batch-merge compatible scalar samples; the results must match direct weighted calculations within declared numeric tolerance, including decay and empty-state handling.
- **Route:** generate a small directed graph where the shortest-distance path differs from the least-time and least-fuel paths; all three must match separate oracles for their declared objective.
- **Forced section:** require a directed interval, retain a fixed suffix, and construct two possible arrival edges with different turn legality. The selected approach must satisfy the join state, not merely minimize distance to its coordinate. Add a hard exclusion on that interval and assert an explicit infeasibility result rather than a dropped constraint.
- **Saved intent:** serialize/round-trip a plan with ordered road constraints, then rebuild the graph with different ephemeral edge IDs. Preserve intent and bind only a unique compatible geometry; separate newly created trip progress from a resumed execution.

## 19. Steam Workshop packaging, updates, and reuse

Steam Workshop is the distribution channel, not proof that client-only activation, external HTTP, or Java interop works. Follow the actual supported build's bundled mod template and uploader behavior. Use a stable Mod ID, accurate supported-build metadata, a documented directory structure, semantic package/schema versions, and clear dependency declarations. Do not assume generic Steamworks developer APIs are callable from a PZ Lua mod. [S27](#source-s27), [S29](#source-s29)

### Release package

Ship the client runtime, metadata, original UI assets, translations, safe adapter code, notices/licenses, documentation, changelog, and any permissioned fallback dataset whose role and age are explicit. Exclude game binaries, copied proprietary mod code, personal saves, test credentials, private observations, mutation/oracle helpers, and unreviewed downloaded code.

The Workshop page must explain what works entirely locally, which network sources are optional, how caching/privacy work, what uncertainty labels mean, supported builds/platforms, current capability limitations, and how to report issues with a redacted diagnostic bundle. Use original screenshots from the tested release. Avoid implying official endorsement or compatibility with untested branches.

### Updates

Preserve local records across Workshop replacements. Preflight schema migrations, retain a recovery generation, and avoid writing user data into the subscription folder. Do not overwrite another mod's methods/files without a minimal documented compatibility hook and restoration strategy. Track changes to active game/mod data independently of the Atlas package version.

A temporary failure of a provider must not force a whole-mod update to keep local navigation working. Schema adapters can be maintained and shipped through reviewed Workshop updates; never fetch executable “hotfixes” from a provider. Essential functionality is not paywalled.

### Feature references—not bundled or required mods

Atlas recreates and improves useful capabilities through its own implementation. The feature-mod links below are behavioral and UX references, not a proposal to bundle, fork, wrap, or depend on those mods. Their deployment constraints are not Atlas requirements. Do not make original feature development conditional on obtaining another author's code or permission to bundle it. General-purpose utility libraries and external data adapters remain subject to the separate dependency, provenance, and rights requirements; they are not substitutes for Atlas's feature implementation.

| Project | Approach worth evaluating | Atlas implementation treatment |
|---|---|---|
| Loot Tracker | Visited/searched state, personal item memory, map presentation | Feature reference only. Build Atlas's own enhanced tracking, observation, and inference subsystem. Do not copy/bundle its code or assets, wrap it, or require it on either client or server. [S11](#source-s11) |
| KnoxGPS | Road navigation, stops, map integration, reveal controls | Behavioral reference for Atlas-owned navigation; not a dependency or bundled implementation. Validate Atlas's own client loading and behavior. [S12](#source-s12) |
| Navigator | Driving guidance and road-cost choices | UX reference for independently implemented Atlas guidance and routing preferences; no bundled mod or runtime dependency. [S13](#source-s13) |
| I'll show you the way | Active-map road metadata and minimap routes | Approach reference for Atlas-owned extraction and routing, not a bundled component; do not assume unloaded obstructions are known. [S24](#source-s24) |
| PZmap | Data conversion and marker interoperability | Open software can inform adapters; hosted imagery/data rights remain separate. [S14](#source-s14)–[S15](#source-s15) |

The Indie Stone's modding policy requires appropriate rights for third-party materials. Inspiration is not permission to combine entire mods. Maintain a provenance/license ledger for every reused asset and component. Prefer independent small modules over inheriting a conflicting deployment model. [S23](#source-s23)

## 20. Implementation stages and agent handoff

### Stage A · Prove the runtime

Pass G1–G7 using a tiny client package, real SP, and a non-host MP client. Produce `capabilities.json`, the build-specific native-map parity list, provider access ledger, data coverage report, and an initial performance baseline. These are generated deliverables, not files the requester must supply. Resolve independent activation and nonblocking network transport before claiming the overall architecture is deployable.

### Stage B · Local atlas and excellent basic UX

Implement game-first extraction, canonical records, private waypoints, native-map preservation/reveal modes, searchable local catalog, visual/advanced queries, selection, settings, persistence, and a usable full-map/minimap experience. Add safe regex and the first allowed external adapter without coupling the UI to its schema.

### Stage C · Routing and driving

Implement the validated road graph, exact scoped route objectives, explicit road traversal constraints, editable rows/legs, previewed partial and remaining-route recalculation, multistop ordering/reordering, saved route/template/resume workflows, navigation, vehicle-derived profiles, and honest time/fuel estimates. Integrate real-game driving tests and performance caps before expanding prediction sophistication.

### Stage D · Memory, inference, and provider breadth

Implement valid inspection snapshots, own-action baselines, direct rules, conservative mechanics support, empirical revisit predictions, bounded trip learning, and additional independent providers. Ship percentages only after the calibration gate; qualitative insights can be useful earlier. Validate source mixing, refresh policies, contamination, and migration behavior.

### Stage E · Full-product qualification

Complete all requirement coverage, supported SP/MP/platform runs, provider contract checks, adversarial/soak testing, accessibility, packaging, and notices. Publish only after authorization. A partial alpha may be clearly labeled with its missing features; it does not satisfy the full PRD merely because navigation works.

### Required repository shape

Use a simple source/runtime directory, tests for pure functions, a separate live-test harness/fixtures directory excluded from release, docs, adapters with their access records, and reproducible packaging scripts. Keep every public API, data schema, capability probe, and migration versioned. Test entry points and installation paths must be documented so another agent can reproduce the build and live suite from this PRD and the legally installed game.

### Definition of done

The released artifact demonstrates the requested workflows on its supported builds; all applicable requirements have passing behavioral evidence; no hard capability gate is disguised as a fallback; local/private data remains safe; mandatory runtime dependencies are declared; source rights are recorded; and measured performance stays within the accepted budget. **Unknown, unavailable, and blocked remain legitimate states—not excuses to fabricate completion.**

## 21. Normative requirement register and test traceability

The detailed sections define behavior; this register provides stable implementation and test IDs. All rows are part of the full-product target. Stage alphas may be incomplete only when clearly labeled. A mapped suite must exercise the specific row, not merely launch successfully.


### Deployment and capability gates

| ID | Requirement | Observable completion condition | Suites |
|---|---|---|---|
| **DEP-01** | Independent client runtime | SP and non-host MP work without Atlas on the server, elevated access, or integrity bypass. | T01, T20 |
| **DEP-02** | Workshop-first, Atlas-owned features | The package and declared utility dependencies execute with Loot Tracker and referenced navigation/map feature mods absent on client and server; no hidden companion service or delegated core features. | T01, T20 |
| **DEP-03** | Capability proof | G1–G7 produce evidence, including inaccessible/unsupported cases; unavailable is not passed. | T01, T02, T04, T06, T14 |
| **DEP-04** | No simulation mutation | Production hooks neither alter world/loot rules nor trigger unsolicited remote scans. | T01, T14, T18 |
| **DEP-05** | Lifecycle recovery | Join, reconnect, restart, host-client transition, disable, and update retain correct private state. | T01, T18 |
| **DEP-06** | Build and platform scope | Claims correspond to actual tested builds/platforms; pre-release results are separate. | T01, T20 |


### Local data and canonical model

| ID | Requirement | Observable completion condition | Suites |
|---|---|---|---|
| **DAT-01** | Game-first extraction | Resolved accessible session/game/mod data takes semantic precedence for its own domain. | T04 |
| **DAT-02** | Active configuration | Use effective load order, version folders, overrides, and active—not merely subscribed—mods. | T04 |
| **DAT-03** | Universal catalog | Arbitrary supported definitions remain searchable even when no location is known. | T04, T07 |
| **DAT-04** | Safe discovery | No execution of provider code or server-only discovery scripts; unsupported dynamic rules are reported. | T04, T06 |
| **DAT-05** | Incremental invalidation | Relevant fingerprint changes rebuild affected partitions and cancel stale consumers. | T04, T06, T19 |
| **DAT-06** | Evidence separation | Definitions, placements, possible sources, observations, annotations, and inferences remain distinct. | T05, T07, T14 |
| **DAT-07** | Identity and coordinates | Floors, coordinate transforms, overlapping maps, object replacement, and profile generations are validated. | T04, T05, T15, T18 |
| **DAT-08** | Compact relations | Item-to-source/location joins are indexed without an unconditional item-by-location cross product. | T04, T07, T19 |
| **DAT-09** | Coverage visibility | Unknown, unsupported, and incomplete data cannot be presented as absent or fully indexed. | T04, T07 |


### Providers, refresh, and cache

| ID | Requirement | Observable completion condition | Suites |
|---|---|---|---|
| **SRC-01** | Extensible source registry | Independent providers and domain-level enable/precedence choices are not limited to two websites. | T05 |
| **SRC-02** | Real adapter breadth | The full release meets the stated independent-provider target or explicitly reports it blocked. | T05, T20 |
| **SRC-03** | Rights and access ledger | Every enabled adapter has approved access, compatible schema, attribution, and retention policy. | T05, T20 |
| **SRC-04** | Field-level mixing | Local/external/private contributions mix without erasing conflicting evidence or manual notes. | T05 |
| **SRC-05** | Lineage deduplication | Mirrors and shared upstream extracts do not count as independent corroboration. | T05 |
| **SRC-06** | Refresh controls | Manual, interval, on-load-stale, and combined policies operate independently per provider. | T06 |
| **SRC-07** | Protocol correctness | Validators, rate limits, backoff, cancellation, and cache freshness are enforced. | T06 |
| **SRC-08** | Nonblocking transport | Actual permitted data fetches cannot block the render/update thread; no fake automatic-refresh fallback. | T06, T19 |
| **SRC-09** | Atomic refresh | Partial/malformed/empty failures preserve a valid snapshot and surface stale/error state. | T06, T18 |
| **SRC-10** | Offline behavior | Cached local search, planning, memory, and navigation work offline within retained coverage. | T06, T18 |
| **SRC-11** | Private data boundary | No implicit upload of inventory, player/server identity, routes, or exact live position. | T18 |


### Map and clean interaction

| ID | Requirement | Observable completion condition | Suites |
|---|---|---|---|
| **UX-01** | Native parity | The build-specific native controls/notes/map/minimap checklist passes with Atlas on and off. | T02 |
| **UX-02** | Reversible reveal | Full atlas is a presentation choice; exploration-respecting mode also filters spoilers in search/routes. | T02, T07 |
| **UX-03** | Unified workspace | Explore/Plan/Navigate/Memory share state and avoid competing permanent panels. | T03, T09 |
| **UX-04** | Viewport clarity | Virtualized lists, marker clustering, route clipping, and focus do not obstruct basic map use. | T02, T03, T19 |
| **UX-05** | Accessible input | Keyboard/controller alternatives, UI scaling, contrast, and localization are live-tested. | T03, T08, T09 |
| **UX-06** | Granular options | Every settings entry is discoverable, scoped, resettable, persisted, validated, and behaviorally exercised. | T03 |
| **UX-07** | Waypoints and collections | Arbitrary floor-aware waypoints support names, notes, tags, visibility, folders/collections, and safe import/export. | T02, T09, T18 |
| **UX-08** | Action clarity | Click/checkbox/show/route actions have distinct predictable outcomes and useful undo. | T03, T09 |


### Search and filtering

| ID | Requirement | Observable completion condition | Suites |
|---|---|---|---|
| **QRY-01** | Typed query model | Visual and textual nested queries round-trip through one AST. | T07 |
| **QRY-02** | Granular facets | Multi-select category/source/map/mod/region/floor/evidence/freshness/state/numeric facets compose. | T07 |
| **QRY-03** | Explicit match scope | ANY/ALL/NOT and container/room/building/area/trip coverage scopes have distinct tested semantics. | T07 |
| **QRY-04** | Unknown semantics | Nulls and unavailable coverage are neither zero nor a confirmed negative. | T07 |
| **QRY-05** | Real safe regex | Documented regex subset is bounded, cancellable, tested, and never replaced with Lua patterns. | T08 |
| **QRY-06** | Universal names and aliases | Canonical IDs, localized names, aliases, and appropriate fuzzy matches remain searchable. | T07, T08 |
| **QRY-07** | Saved searches | Named filters/expressions persist and warn on applicability changes. | T07, T08, T18 |
| **QRY-08** | Explanation | Every result identifies why it matched, relevant evidence, applicability, and age. | T05, T07 |
| **QRY-09** | Persistent multiselection | Checkboxes, hidden-selection disclosure, page/all distinction, and result snapshot semantics work. | T07, T09 |
| **QRY-10** | Batch workflows | Selections can be displayed, saved, tagged, compared, or routed without mandatory navigation. | T09 |
| **QRY-11** | Corridor and detour | Along-route queries use a declared spatial/network scope and do not confuse proximity with drivable detour. | T07, T10 |


### Routes and guidance

| ID | Requirement | Observable completion condition | Suites |
|---|---|---|---|
| **NAV-01** | Validated graph | Active roads, levels, connectivity, and effective map overrides are correctly extracted. | T04, T10 |
| **NAV-02** | Exactness contract | Claimed shortest paths match an independent oracle on the correct state graph. | T10 |
| **NAV-03** | Distinct objectives | Distance, time, fuel, exposure, and balanced modes use explicit nonnegative costs and honest availability. | T10, T11, T13 |
| **NAV-04** | Hard versus soft avoidance | Highway/surface/region/risk choices and no-go areas never silently relax hard prohibitions. | T11 |
| **NAV-05** | Risk evidence limits | Aged sightings/static priors are separated; no hidden zombie scan or unknown-equals-safe rule. | T11, T17 |
| **NAV-06** | Multiple stops | Ordered stops, locks, dependencies, optional visits, skip, return preference, and resume persist. | T09, T11 |
| **NAV-07** | Drag and equivalent reorder | Drag, keyboard, and controller reorder correctly update affected legs and support undo. | T09 |
| **NAV-08** | Order optimization | Bounded optimization is explicit, feasible, cancellable, and labeled heuristic unless proven optimal. | T11, T19 |
| **NAV-09** | Approach and floor handling | Vehicle routes end at valid approaches; interior/floor targets do not create fake roads. | T09, T10 |
| **NAV-10** | Navigation surfaces | Full map, native minimap where available, and Atlas panel display synchronized selected routes/pins. | T02, T12 |
| **NAV-11** | Vehicle-relative guidance | Maneuvers, rotation, reversing, stopping, follow/browse/recenter, and auto-zoom work in real driving. | T12 |
| **NAV-12** | Reroute control | Relevant changes and genuine deviation trigger bounded replans; progress updates do not search every frame. | T12, T19 |
| **NAV-13** | Arrival semantics | Arrival and objective acquisition remain separate; skipping does not claim recovery. | T09, T12 |
| **NAV-14** | Disconnected and unknown routes | No-route, missing coverage, unsafe assumptions, and off-network bearings are clearly labeled. | T10, T11 |
| **NAV-15** | Individual row/leg editing | Stop/approach/leg changes are scoped, previewed, accessible, and do not silently mutate other rows or settings. | T03, T09, T21 |
| **NAV-16** | Explicit road traversal | A chosen section has interval/floor/direction and must-use/prefer/avoid semantics; proximity or an endpoint alone cannot satisfy a required traversal. | T10, T21 |
| **NAV-17** | Scoped recalculation | Approach-only, selected-leg, from-row, and best-remaining-via-road actions retain the declared boundaries and settings; wider work is disclosed. | T10, T19, T21 |
| **NAV-18** | Persistent road intent | Required sections survive reroutes, reordering, save/load, and reconnect; ambiguous rebinding stays visible for review rather than silently changing roads. | T12, T21, T22 |
| **NAV-19** | Constraint reconciliation | Required roads never silently override exclusions, vehicle feasibility, or current restrictions; conflicts have explicit user-approved resolutions. | T11, T21, T22 |
| **NAV-20** | Saved route library | Save/Save as/load/rename/duplicate/tag/search/delete/import/export and recoverable drafts work without silently overwriting named plans. | T03, T18, T22 |
| **NAV-21** | Reuse versus resume | Templates, execution progress, saved settings, current-position origins, and objective completion remain separate through new/resumed/cross-world trips. | T09, T12, T18, T22 |
| **NAV-22** | Transactional preview and undo | Apply/Cancel/Undo/Redo operate on compatible revisions; stale jobs cannot replace a newer route and row edits cannot cause replan thrashing. | T19, T21 |
| **NAV-23** | Correct incremental reuse | Only compatible unaffected paths are reused; turn-aware joins and downstream dependencies preserve feasibility and scoped exactness. | T10, T19, T21 |


### Container and exploration memory

| ID | Requirement | Observable completion condition | Suites |
|---|---|---|---|
| **MEM-01** | Separate progress states | Entered, inspected, empty, contents remembered, and manual completion are independent. | T14 |
| **MEM-02** | Inspection validity | Only legitimate, sufficiently synchronized inspections or confirmed transfers count. | T14 |
| **MEM-03** | Post-action baseline | Known own transfers and supported automation update the baseline after confirmation. | T14, T15 |
| **MEM-04** | Remembered item search | Remembered contents integrate with arbitrary queries and show observation age. | T07, T14 |
| **MEM-05** | Identity continuity | Moved/replaced/destroyed and mobile/player-created containers do not inherit false history. | T15 |
| **MEM-06** | Unknown completeness | Building/basement totals remain qualified when the complete container set is unavailable. | T14 |
| **MEM-07** | Change journal | Net changes, transformations, synchronization gaps, and event-time intervals remain distinguishable. | T14, T15 |
| **MEM-08** | Private controls | Exclusions, notes, bookmarks, reminders, and retention choices do not alter the game world. | T03, T14, T18 |


### Respawn and statistical integrity

| ID | Requirement | Observable completion condition | Suites |
|---|---|---|---|
| **RSP-01** | Direct settings first | Verified synchronized properties outrank defaults/manual/inferred settings; hidden values remain unknown. | T16 |
| **RSP-02** | Versioned mechanics | Count comparator, schedule, eligibility, and exceptions are validated on the supported build. | T16 |
| **RSP-03** | Threshold versus yield | The engine never mistakes a plateau/final count for a proven maximum threshold or refill cap. | T16 |
| **RSP-04** | Interval-aware timing | Event intervals, scheduled opportunities, pauses, aliases, and unknown phase are handled honestly. | T17 |
| **RSP-05** | Contamination | Other-player actions, transforms, claims/construction, and synchronization ambiguity limit inference. | T15, T16 |
| **RSP-06** | Correlation control | Repeated UI checks/one batch of containers cannot inflate independent evidence. | T17 |
| **RSP-07** | Bounded hypotheses | Mechanics support includes unknown/custom alternatives, bounded work, and no cap-as-answer artifact. | T16, T17, T19 |
| **RSP-08** | Revisit model | Detectable-change predictions have a declared outcome and are not renamed causal restock probabilities. | T17 |
| **RSP-09** | Scoped pooling | Global learning requires compatible profiles and cross-group evidence; conflicts widen/split models. | T16, T17 |
| **RSP-10** | Prospective calibration | Stored-before-outcome forecasts are evaluated against held-out outcomes and baselines. | T17 |
| **RSP-11** | Abstention and wording | Sparse/conflicting estimates abstain; a timer never becomes confirmed live stock. | T16, T17 |
| **RSP-12** | Rule/profile changes | New rules/world generation separate incompatible evidence without destroying user-authored plans. | T17, T18 |


### Vehicle and travel learning

| ID | Requirement | Observable completion condition | Suites |
|---|---|---|---|
| **TEL-01** | Actual vehicle reads | Read accessible current script/parts/fuel/tow state and explicitly represent missing telemetry. | T13 |
| **TEL-02** | Unit-aware clocks | Game time, active wall time, monotonic session time, pause, and acceleration stay distinct. | T13, T17 |
| **TEL-03** | Two ETA meanings | Steady-motion and expected driving estimates have separate assumptions and optional planned dwell. | T13 |
| **TEL-04** | Fuel contamination | Refueling/removal/leaks/swaps/quantization are handled before consumption learning. | T13 |
| **TEL-05** | Context and pooling | Vehicle/road/load/tow models learn at a sensible scope with conservative cold-start behavior. | T13 |
| **TEL-06** | Correct bounded moments | Updates/merges/forgetting match reference math; samples and buckets are capped. | T13, T19 |
| **TEL-07** | Calibrated route uncertainty | Held-out trip errors determine uncertainty; correlated segment errors are not treated as independent. | T13 |
| **TEL-08** | Anomaly proposals | Recurring access/turn problems can suggest corrections without silently changing map truth or constraints. | T12, T13 |


### Performance, durability, and security

| ID | Requirement | Observable completion condition | Suites |
|---|---|---|---|
| **SYS-01** | Explicit module boundaries | Adapters, UI, indexing, routing, learning, and GameBridge remain independently testable. | T04, T19, T20 |
| **SYS-02** | Budgeted scheduling | Coalescing, priorities, slicing, cancellation, and backpressure operate under actual load. | T19 |
| **SYS-03** | No full-world tick scans | Per-frame work scales with bounded active data, not total indexed world/content. | T19 |
| **SYS-04** | Big-O correctness | Expanded graph, query, regex, and multi-stop costs match the declared analysis and scale tests. | T08, T10, T11, T19 |
| **SYS-05** | Measured performance | Accepted frame-tail, latency, memory, allocation, and disk budgets pass paired benchmarks. | T19 |
| **SYS-06** | Bounded learning/storage | Consolidation and eviction preserve meaningful semantics and protected plans. | T18, T19 |
| **SYS-07** | Crash-safe migrations | Interrupted writes/upgrades, malformed files, downgrade, and quota exhaustion recover safely. | T18 |
| **SYS-08** | Data-only external inputs | No executable responses; validate limits, redirects, coordinates, strings, and schema. | T06, T18 |
| **SYS-09** | Privacy and export | Profiles are isolated and exports/diagnostics are reviewable and redacted. | T18 |
| **SYS-10** | Failure isolation | Provider/model/overlay failure leaves native map and local plans usable. | T02, T06, T18 |


### Validation and Workshop release

| ID | Requirement | Observable completion condition | Suites |
|---|---|---|---|
| **REL-01** | Full traceability | Every requirement and shipped option has applicable behavior tests and evidence, not just implementation status. | T03, T20 |
| **REL-02** | Real SP and MP testing | Live suites use actual clients; the non-host MP subject has no Atlas server dependency. | T01, T20 |
| **REL-03** | Blind ground truth | Test-only server/oracle data cannot leak into the production observation/model path. | T16, T17, T20 |
| **REL-04** | Exploratory autonomy | An agent can investigate varied allowed gameplay journeys and turn failures into reproducible regressions. | T20 |
| **REL-05** | Honest reporting | Failed, blocked, unavailable, and not-applicable statuses cannot be silently counted as passed. | T20 |
| **REL-06** | Original features and provenance | Atlas owns its feature implementations; referenced feature mods are not copied, bundled, wrapped, or required. Any permitted utility components/data/assets retain permission/license records. | T20 |
| **REL-07** | Clean reproducible package | The tested Workshop-layout artifact excludes developer mutators/secrets and retains correct metadata/docs. | T20 |
| **REL-08** | Update and publication control | Updates preserve private data; public upload requires authorization and release evidence. | T01, T18, T20 |

## 22. Source register and evidence limits

**Reviewed November 8, 2026.** These links are implementation references and evidence for narrowly stated facts. They do not establish that a required API is callable in a particular Lua client, that a provider grants redistribution rights, or that Atlas has passed a test. Proposed algorithms, UI decisions, numerical budgets, and acceptance criteria are specification choices, not external benchmark results.

<a id="source-s01"></a>

### S01 · Current game branch baseline

The Indie Stone, *Moving on Up: 42.22 Pre-Release*. Starting branch context; not a promise of future compatibility.  
[Open source ↗](https://projectzomboid.com/blog/news/2026/10/moving-on-up-42-22-pre-release/)
<a id="source-s02"></a>

### S02 · Supported modding boundary

The Indie Stone, *A Note on Java Mods and Modding*. Distinguishes supported Lua modding from Java changes/loaders and their additional installation/security/compatibility implications.  
[Open source ↗](https://projectzomboid.com/blog/news/2026/10/a-note-on-java-mods-and-modding/)
<a id="source-s03"></a>

### S03 · Multiplayer authority

The Indie Stone, *Features Overview: Build 42.20*. Describes server-authoritative inventory and timed actions; reinforces that local UI observations are not server omniscience.  
[Open source ↗](https://projectzomboid.com/blog/features-overview-build-42-20/)
<a id="source-s04"></a>

### S04 · Candidate Lua-accessible globals

Official `LuaManager.GlobalObject` reference. Item enumeration, file readers, and server-option access are discovery leads; actual exposure and synchronization need G1/G3/G5 tests. No general asynchronous HTTP facility was verified from this reference.  
[Open source ↗](https://projectzomboid.com/modding/zombie/Lua/LuaManager.GlobalObject.html)
<a id="source-s05"></a>

### S05 · Definition registries

Official `ScriptManager` reference. Candidate source of resolved active script definitions; not proof every internal collection is iterable from Lua.  
[Open source ↗](https://projectzomboid.com/modding/zombie/scripting/ScriptManager.html)
<a id="source-s06"></a>

### S06 · Sandbox settings

Official `SandboxOptions` reference. Includes loot-respawn-related fields; exact client visibility, option names, comparator, and scheduling must be verified in the supported build.  
[Open source ↗](https://projectzomboid.com/modding/zombie/SandboxOptions.html)
<a id="source-s07"></a>

### S07 · Container model

Official `ItemContainer` reference. Candidate identity/content/inspection surfaces; it does not certify persistence, packet completion, or natural-restock causality.  
[Open source ↗](https://projectzomboid.com/modding/zombie/inventory/ItemContainer.html)
<a id="source-s08"></a>

### S08 · Vehicle definitions

Official `VehicleScript` reference. Candidate static dimensions/engine/part definitions; not a direct ETA formula.  
[Open source ↗](https://projectzomboid.com/modding/zombie/scripting/objects/VehicleScript.html)
<a id="source-s09"></a>

### S09 · Live vehicle state

Official `BaseVehicle` reference. Candidate motion/towing/state surfaces, with runtime binding checks still required.  
[Open source ↗](https://projectzomboid.com/modding/zombie/vehicles/BaseVehicle.html)
<a id="source-s10"></a>

### S10 · Vehicle parts and fuel-related contents

Official `VehiclePart` reference. Candidate condition/capacity/content methods; units, replication, and exposed part types must be tested.  
[Open source ↗](https://projectzomboid.com/modding/zombie/vehicles/VehiclePart.html)
<a id="source-s11"></a>

### S11 · Loot Tracker

Author's Workshop page, ID `3823828778`, Mod ID `LootTrackerB42`. Retained solely as a behavioral/UX reference for capabilities Atlas will recreate and improve using its own implementation. This is not a proposed bundled component, fork, wrapper, dependency, or permission-seeking work item.  
[Open source ↗](https://steamcommunity.com/sharedfiles/filedetails/?id=3823828778)
<a id="source-s12"></a>

### S12 · KnoxGPS

Author's Workshop page, ID `3785238102`. Navigation and map-integration precedent; author descriptions are not runtime certification or code-reuse permission.  
[Open source ↗](https://steamcommunity.com/sharedfiles/filedetails/?id=3785238102)
<a id="source-s13"></a>

### S13 · Navigator

Author's Workshop page, ID `3708816224`. Driving-navigation and road-cost approach reference.  
[Open source ↗](https://steamcommunity.com/sharedfiles/filedetails/?id=3708816224)
<a id="source-s14"></a>

### S14 · PZmap interface and asset notice

PZmap's live interface and licensing footer. Software and rendered textures/hosted datasets have different rights considerations.  
[Open source ↗](https://pzmap.org/)
<a id="source-s15"></a>

### S15 · PZmap source project

Owner's repository, conversion/interoperability implementation, and license. Do not infer an unrestricted hosted-data API from an open software license.  
[Open source ↗](https://github.com/CalvyPZ/PZmap)
<a id="source-s16"></a>

### S16 · PinDrop access terms

Provider's published terms. Automated integration requires an approved access/reuse basis; no public API contract was established in this review.  
[Open source ↗](https://pindrop.gg/terms)
<a id="source-s17"></a>

### S17 · MediaWiki API documentation

Official framework documentation for structured wiki access. The actual wiki endpoint, permissions, and schema remain separate adapter checks.  
[Open source ↗](https://www.mediawiki.org/wiki/API:Main_page)
<a id="source-s18"></a>

### S18 · KnoxToolkit

Provider's own site. A candidate enrichment/reference source, not a verified API integration or reuse grant.  
[Open source ↗](https://knoxtoolkit.com/)
<a id="source-s19"></a>

### S19 · Official map address

The address resolved to PZmap during review; it should not be counted as a second independent data lineage.  
[Open source ↗](https://map.projectzomboid.com/)
<a id="source-s20"></a>

### S20 · HTTP cache semantics

IETF RFC 9111, *HTTP Caching*. Protocol reference for validation and cache behavior; provider-specific permissions and policy also apply.  
[Open source ↗](https://www.rfc-editor.org/rfc/rfc9111.html)
<a id="source-s21"></a>

### S21 · Safe regex design reference

Google RE2 project documentation. Bounded/non-backtracking behavior and deliberate syntax limitations; not an assumed PZ dependency.  
[Open source ↗](https://github.com/google/re2)
<a id="source-s22"></a>

### S22 · Regex implementation approach

Russ Cox, *Regular Expression Matching Can Be Simple And Fast*. Primary technical explanation of Thompson-NFA-style matching.  
[Open source ↗](https://swtch.com/~rsc/regexp/regexp1.html)
<a id="source-s23"></a>

### S23 · Project Zomboid modding policy

The Indie Stone's policy, including third-party-material permissions and distribution responsibilities. Review current terms before release.  
[Open source ↗](https://projectzomboid.com/blog/modding-policy/)
<a id="source-s24"></a>

### S24 · I'll show you the way

Author's Workshop page, ID `3781268832`. Active-map metadata and minimap-routing precedent, including limits of static road knowledge.  
[Open source ↗](https://steamcommunity.com/sharedfiles/filedetails/?id=3781268832)
<a id="source-s25"></a>

### S25 · Historical eligibility-threshold explanation

The Indie Stone, *Easy Mondoid, Lazy Mondoid, Stress Free Mondoid, Hurrah!* Historical explanation of `MaxItemsForLootRespawn`. Used only to distinguish eligibility from final refill size; not evidence of a current default or comparator.  
[Open source ↗](https://projectzomboid.com/blog/news/2014/08/easy-mondoid-lazy-mondoid-stress-free-mondoid-hurrah/)
<a id="source-s26"></a>

### S26 · Loot structures

Official `ItemPickerJava` reference. Candidate rule/distribution discovery; invoking fill/spawn routines is explicitly outside Atlas's passive observation design.  
[Open source ↗](https://projectzomboid.com/modding/zombie/inventory/ItemPickerJava.html)
<a id="source-s27"></a>

### S27 · Steam Workshop implementation reference

Valve's Steamworks documentation. General Workshop content lifecycle background; the actual PZ template/uploader and accessible mod interfaces govern implementation.  
[Open source ↗](https://partner.steamgames.com/doc/features/workshop/implementation)
<a id="source-s28"></a>

### S28 · Server-option reference

Official `ServerOptions` reference, including safehouse-related settings. Public documentation does not establish what a normal client receives.  
[Open source ↗](https://projectzomboid.com/modding/zombie/network/ServerOptions.html)
<a id="source-s29"></a>

### S29 · Mod metadata reference

Official `ChooseGameInfo.Mod` reference. Versioned directories, metadata, dependencies, and load-order information are runtime discovery leads.  
[Open source ↗](https://projectzomboid.com/modding/zombie/gameStates/ChooseGameInfo.Mod.html)

---

**Final release principle:** Atlas should reduce uncertainty and interface friction—not replace missing knowledge with convincing-looking numbers. Its strongest claims must come from the actual game, its useful estimates must be calibrated and bounded, and its deployment and performance claims must come from real SP/MP tests of the Workshop artifact.
