# Architecture: one application owner and pure domain modules

## Usage (caller first)

The player subscribes, enables KnoxAtlas and optional licensed data packs, and opens the normal map. SP executes ordinary client Lua; MP uses normal server opt-in where the installed build requires it. The map attachment creates one App per local player and sends semantic actions; it never runs catalog scans, graph searches, or disk access while drawing.

```lua
local app = App.new(bridge, storage, settings) -- dependencies are native boundaries only
app:dispatch({type="query", text="kind IN (item, vehicle) AND name MATCHES /axe|van/i"})
local view = app:view() -- same shared Explore/Plan/Navigate/Memory model on every surface
app:dispatch({type="select", ids={view.results.rows[1].id}, selected=true})
app:dispatch({type="createPlan", selectionId=view.selection.id, origin={mode="current"}})
app:dispatch({type="editPlan", edit={type="requireRoad", legId="leg-1", anchor=road,
    direction="either", scope={kind="selectedLeg", legId="leg-1"}}})
app:dispatch({type="applyPreview", previewId=app:view().preview.id})
app:dispatch({type="savePlan", name="Supply run"})
app:dispatch({type="startTrip", mode="new"}) -- loading alone never starts guidance
-- Native callbacks only normalize and enqueue bounded work:
app:observe(bridge:visibleInventorySample(playerNum))
app:tick(bridge:clock()) -- scheduler slices jobs; UI draws app:view()
```

## Problem and governing scope

Build the entire PRD while honoring the approved addendum: all production runtime is Lua 5.1 in `Contents/mods/KnoxAtlas/42/media/lua/client/KnoxAtlas/`; no server/shared code, Java, LuaBuddy, HTTPS, or feature-mod dependency. The user said, “Servers can opt in as needed but it should be built client only and we can inject with luabuddy later. The idea though isn’t to need it”. Data packs are passive, validated Workshop snapshots. Feature incompleteness and unverified native capability remain visible facts, never successful fallbacks.

## Shape and contracts

All module exports are local tables returned by `require`; only the bootstrap owns the `KnoxAtlas` global. Tables crossing a module boundary contain Lua primitives and normalized data, never live Java objects. A published snapshot is read-only by ownership convention; a new revision replaces it atomically. Lua has no useful runtime-enforced readonly type, so domain validators and tests enforce the tagged record contracts below. Unknown properties are absent keys; explicit unknown JSON values decode to a private `Json.null` sentinel and normalize to absence.

```lua
Point = {x=number,y=number,z=integer,mapId=string}
Scope = {id=string,world=string,generation=string,mods=string,maps=string,rules=string,
    character=string,identityQuality="verified"|"manual"|"ambiguous"}
Claim = {id=string,sourceId=string,lineageId=string,evidence="definition"|"placement"|
    "possible_source"|"conditional_spawn"|"observation"|"annotation"|"inference",
    applicability="matched"|"unknown"|"incompatible",certainty=string,point=Point?,
    locationId=string?,observedGameHours=number?,effectiveDate=string?,conditions=table}
Entity = {id=string,kind=string,name=string,aliases={string},properties=table,
    claims={Claim},relationIds={string},definitionSignature=string}
Relation = {id=string,from=string,to=string,kind=string,conditions=table,claim=Claim}
Catalog = {revision=integer,signature=string,entitiesById=table,ids={string},
    postings=table,spatial=table,relationsByFrom=table,coverage=table,sources=table}
Stop = {id=string,targetId=string?,target=Point,approach=Point?,label=string,note=string,
    durationSeconds=number,optional=boolean,locked=boolean,dependsOn={string}}
RoadAnchor = {mapSignature=string,z=integer,sourceId=string,geometry={Point},
    entry=Point,exit=Point,width=number?,contextSignature=string}
RoadChoice = {id=string,fromStopId=string,toStopId=string,order=integer,
    anchor=RoadAnchor,direction="forward"|"reverse"|"either",mode="must"|"prefer"|"avoid",
    binding="matched"|"needs_review",exception=table?}
Plan = {schema=1,id=string,revision=integer,name=string,notes=string,tags={string},
    created=number,modified=number,scope=Scope,origin={mode="fixed"|"current",point=Point?},
    stops={Stop},roads={RoadChoice},settings=table,vehicleProfile=table,blocks={table}}
Execution = {id=string,planId=string,planRevision=integer,scopeId=string,
    reached=table,skipped=table,roadProgress=table,objectives=table,currentStopId=string?,
    startedGameHours=number,activeSeconds=number,status="active"|"paused"|"finished"}
Calculation = {planRevision=integer,signature=string,graphSignature=string,
    dependencies=table,legs={table},maneuvers={table},distanceTiles=number,
    expectedSeconds=number?,fuel=number?,coverage=table,exactness=string,conflicts={table}}
EditScope = {kind="approach"|"selectedLeg"|"fromStop"|"remaining",legId=string?,
    stopId=string?,retainedJoin={incomingEdge=string,point=Point,suffixSignature=string}?}
Preview = {id=string,inputRevision=integer,inputSignature=string,plan=Plan,
    calculation=Calculation,status="running"|"ready"|"conflict",changedLegIds={string}}
Observation = {id=string,scopeId=string,locator=table,identityQuality=string,origin=string,
    role="pre"|"baseline",counts=table,gameHours=number,sessionMs=number,
    sync="verified"|"stabilized"|"incomplete",ownTransfers={table},contamination={string}}
Job = {key=string,priority=integer,signature=string,step=function(maxOps),cancel=function()}
-- step(maxOps) returns {done=boolean,progress=number,result=table?,error=string?}
```

`Catalog` owns all indexes derived from its records; no second module maintains a competing entity store. Relations join definitions to source/container/room/location classes lazily. Query evaluation uses three-valued truth internally, including under NOT, and returns unknown counts separately. Stable selections store `{id, catalogSignature, entityIds, queryAst, matchedCount}`; source refresh cannot silently replace them. Derived geometry, inference and observations never overwrite authored intent.

| Module | Exact public surface | Ownership |
|---|---|---|
| `App.lua` | `new(bridge,storage,settings)`, `:dispatch(action) -> accepted,error?`, `:observe(sample)`, `:tick(clock)`, `:view() -> View` | Sole mutable application owner: query, selection, plan/draft/library, execution, previews, undo/redo, current snapshots. Routes actions directly to pure modules; no event bus. |
| `Scheduler.lua` | `new(clockFn)`, `:submit(job)`, `:cancel(key)`, `:tick(maxMs,maxOps)`, `:status()` | Coalesces same-key jobs, enforces operation and elapsed-time limits, priorities, cancellation. Completion applies only when App input signature still matches. |
| `Bridge.lua` | `new(playerNum)`, `:capabilities()`, `:scope()`, `:clock()`, `:telemetry()`, `:catalogJob()`, `:mapJob(mapApi)`, `:visibleInventorySample()`, `:shutdown()` | Native read boundary; temporary Java references only inside calls/jobs, discarded after normalized values. Inventory sample may return nil/uncertain. Never requests inventory or forces chunks. |
| `Catalog.lua` | `buildJob(partitions,previous) -> Job`, `pointCandidates(catalog,rect,floor,limit)`, `resolve(catalog,id)` | Validation, provenance, indexes, coverage, fingerprint invalidation, bounded spatial joins. |
| `Packs.lua` | `discoverJob(activeMods,readModFile) -> Job`, `refreshJob(manifests,previous,policy) -> Job` | Known manifest path in each active mod; license/applicability/limits; staged JSON segments; independent lineage; local refresh and source/domain precedence. No downloaded executable data. |
| `Query.lua` | `parse(text) -> ast,error?`, `format(ast) -> text`, `searchJob(catalog,ast,scope,limits) -> Job` | Basic text plus documented typed expression grammar, facets, grouping joins, result explanations, fuzzy aliases, route corridor distinction. |
| `Regex.lua` | `compile(pattern,flags,limits) -> program,error?`, `match(program,text,maxOps) -> boolean,error?` | Bounded Thompson NFA, declared UTF-8 byte/ASCII folding semantics, no backtracking/backreferences/lookbehind; no substitution of Lua patterns. |
| `Routing.lua` | `graphJob(roads,settings) -> Job`, `calculateJob(graph,plan,context,editScope,previous) -> Job`, `optimizeJob(graph,plan,context) -> Job`, `bindChoices(graph,roads) -> bound,warnings` | Spatial grid intersections, directed edges, incoming-edge+obligation-progress state, heap Dijkstra/A*, hard restrictions, joint either-direction alternatives, retained suffix boundary, dependency signatures, explicit heuristic stop optimization. |
| `Navigation.lua` | `start(plan,calculation,scope,mode,previous) -> execution,error?`, `update(execution,calculation,telemetry,clock) -> execution,guidance,rerouteReason?` | Pure map matching and progress; only valid ordered directed traversal satisfies roads; arrival and objective completion differ; follow/browse belongs to UI preferences. |
| `Memory.lua` | `new(saved)`, `:accept(sample,rules) -> changes`, `:transfer(confirmedAction)`, `:observeVisit(point,clock)`, `:records()`, `:serialize()` | Bounded container identity ledger, pre/action/post lifecycle, stable snapshot coalescing, quarantine on identity change, entered/inspected/empty/manual states, searchable remembered items. |
| `Learning.lua` | `updateRevisit(model,interval)`, `forecast(model,context)`, `updateTravel(model,trip)`, `momentsUpdate(state,x,w,rho)`, `momentsMerge(a,b)` | Pure bounded math, interval-censoring, unknown/custom mechanics support, cluster independence, prospective forecasts, qualitative abstention/calibration gates, time/fuel contamination and held-out errors. |
| `Storage.lua` | `new(io,scope)`, `:load(kind) -> value,status`, `:saveJob(kind,value) -> Job`, `:import(text,kind) -> value,error?`, `:export(value,redaction) -> text`, `:purgePublic()` | Safe JSON codec/validation, schema migration, caps/checksum and dual-generation recovery; private data outside subscriptions; public eviction cannot delete protected plans. |
| `Settings.lua` | `schema`, `resolve(global,world,session)`, `validate(key,value)`, `defaults()` | One schema derives controls, persistence/reset and invalid/default/unsupported tests. Settings remain explicit data and never masquerade as telemetry. |
| `UI.lua`, `MapOverlay.lua` | `UI.attach(mapUI,app) -> detach`, `UI.open(app)`, `Overlay.draw(mapUI,view)`, `Overlay.hitTest(mapUI,x,y,view)` | Native ISUI controls and focus/joypad semantics, virtual rows, clusters, road/row editors, drag preview, keyboard/controller equivalents, reversible overlays; never mutate native symbols/exploration. |

`View` is a precomputed presentation snapshot `{revision,mode,results={rows,total,unknown,partial},selection,inspector,plan,library,preview,execution,guidance,memory,settings,sources,capabilities,diagnostics}`. All UI commands use the same `dispatch` operations, so mouse/controller/keyboard cannot develop competing behavior. `App` builds it when state changes; drawing reads it. Error boundaries surround native acquisition, pack decoding, and overlay rendering, retain last valid data, and surface one actionable diagnostic.

## Native grounding and real gaps

`ISUI/Maps/ISMapDefinitions.lua:22–49` uses `getLotDirectories()` highest priority first and native `endDirectoryData()` cell precedence; use that order rather than Workshop subscription order. Its v3 streets API provides read-only acquisition: `getStreetDataCount()`, `getStreetDataByIndex(i)`, then `getStreetCount()`/`getStreetByIndex(i)` and `getNumPoints()`/`getPointX(i)`/`getPointY(i)`/`getWidth()`/`getTranslatedText()`. Installed `projectzomboid.jar` signatures confirm these exist; native `Editor/WorldMapEditorMode_Streets.lua:132–176` exercises point reads and map world/UI conversion. Live Lua exposure still requires a probe. Streets are naming geometry, not certified full drivable coverage; no grade or direction property was established. Unknown crossing grade must not silently become connectivity. If geometric inference is enabled, label graph provenance and its limits; exact means optimal within the explicit graph, not complete world truth.

Resolved `getScriptManager():getAllItems()`, `:getAllVehicleScripts()`, `:getAllRecipes()` and `:getAllCraftRecipes()` are registry candidates, with independent capability flags; native item/vehicle UIs use the first two. `getWorld():getMetaGrid():getBuildings()` and `:getZones()` have installed public signatures, while loaded square `getBuilding()/getRoom()` provides incremental fallback. Normalize buildings/rooms and source classes without claiming live fixtures. Only inspect already-present distribution tables; absent server distribution state is a coverage gap, never a reason to require or execute server scripts. Conditional callbacks remain conditional/unresolved. Recognized bounded local XML parsing can supplement inaccessible map geometry, respecting native directory precedence.

`ISInventoryPage.lua:1103–1112` shows ordinary UI selection requests remote items and then marks explored immediately: `isExplored()` alone cannot prove packet completeness. Atlas reads only the actively displayed inventory after legitimate UI interaction, waits for verified completion if exposed or labels bounded stable samples `stabilized`, and pauses baselines while transfers settle. Hook confirmed existing transfer completion rather than triggering transfers. SP/MP synchronization, persistent object identity and own-action signals require real tests; uncertain samples do not train mechanics. Native `OnRefreshInventoryWindowContainers(page,"end")` is an inventory-layout signal, not a synchronization-complete guarantee.

Telemetry polls only current player/vehicle at 5–10 Hz, reads accessible script/part/fuel/tow state, and labels unsupported fields. `getCurrentSpeedKmHour()` can be converted to meters/second only after the tile/distance convention is verified; learn active seconds per tile from consecutive validated positions rather than assuming all game units are meters. Keep game hours, session monotonic ms and active wall seconds separate. Full atlas uses reversible native map rendering flags where available without changing visited cells; server map restrictions remain enforced. No zombies are scanned outside ordinary visible sightings.

Packs contain known `media/knoxatlas/manifest.json` and bounded JSON segments. Discover only active mod IDs; resolve effective versions using native mod metadata/read APIs. Refresh means reread current installed revision; Workshop itself delivers updates. Three registered synthetic sources test mixing but cannot count toward the three real independent permissioned-source target. Until licensed datasets exist that target remains blocked. Avoid creating empty branded adapters implying completed integrations.

## Tradeoffs accepted and alternatives

- We accept one moderately large App owner in exchange for explicit transaction/version invariants and a UI with three meaningful methods; domain modules remain pure and independently testable. This hides scheduling, preview cancellation, selection consistency and persistence behind one deep controller surface.
- We accept immutable snapshot replacement and bounded old references until jobs finish in exchange for stable query/routing inputs; partition staging avoids doubling the entire corpus.
- We accept dual complete generations per small private partition in exchange for crash recovery using available file readers/writers even when native atomic rename is absent. Reads choose the highest valid checksum generation; an interrupted write cannot overwrite the other slot. Large observation/public partitions are segmented and bounded.
- We reject feature-owned stores/controllers each subscribing to events: each hides its own feature complexity but exposes synchronization/order/undo rules to callers and creates several writers for plan/selection/progress. We reject a generic event bus/service framework: it adds indirection without protecting a current invariant.

## Synthesis decision

Use the central App owner from candidate A. Both candidates preserve native boundaries, but A gives every UI action one transaction owner and avoids coordinating several mutable owners for selection, draft, execution and persistence. Keep candidate B’s strict UI boundary and passive snapshot manifests. The other-family judge is skipped under the user’s “No Claude for now” direction and the configured GPT-only pool. This is a design choice, not evidence of a working implementation.

## Implementation ownership

- Query worker owns Query.lua and Regex.lua.
- Routing worker owns Routing.lua and Navigation.lua.
- Memory worker owns Memory.lua and Learning.lua.
- Data worker owns Catalog.lua, Storage.lua and Json.lua.
- UI worker owns UI.lua, MapOverlay.lua, Settings.lua and translations.
- Root owns App.lua, Bridge.lua, Packs.lua, Scheduler.lua, bootstrap, package metadata, build scripts, integration and live verification.

All modules return local Lua tables below Contents/mods/KnoxAtlas/42/media/lua/client/KnoxAtlas. Every worker preserves other workers’ files. Shared state shapes above are the integration contract. Jobs expose step(maxOps), cancel() and key/priority/signature fields. Every result is primitive data. App is the sole mutable owner of visible state and validates result signatures before publication.

Storage.new(io,scope) receives io.read(path,maxBytes) and io.write(path,text). The native bridge supplies these functions. Storage owns safe filenames, generation envelopes, checksums, caps and validation. Storage.saveJob writes a complete small private partition; large data is segmented. App supplies public/private partitions separately.

Routing additionally owns newPlan(targets,origin,settings,scope), edit(plan,edit), and validatePlan(plan). Editing returns a new validated revision or nil,error and never mutates the input. Edit variants are addStop, removeStop, moveStop, updateStop, reverse, settings, addRoad and removeRoad. Required roads retain stable relations and become needs_review where rebinding is ambiguous.

UI emits semantic App.dispatch actions. Root implements these action names: setMode, query, select, selectAll, selectPage, showSelection, saveCollection, createPlan, addToPlan, addWaypoint, editWaypoint, deleteWaypoint, editPlan, previewEdit, applyPreview, cancelPreview, undo, redo, calculate, optimize, savePlan, savePlanAs, loadPlan, duplicatePlan, renamePlan, deletePlan, startTrip, pauseTrip, resumeTrip, completeObjective, skipStop, setSetting, resetSetting, setSource, refreshSources, rebuildLocal, purgePublic, forgetProfile, import, export, manualMemoryComplete, excludeMemory, navigateBrowse and recenter. Actions carry explicit named fields. Any additional requirement returns to root as a contract change rather than a second state owner.

Root integrates the complete implementation before new tests. Then exercise the actual packaged game path, add independent algorithm/data tests for gaps, and qualify remaining scenarios. Feature code without required gameplay evidence remains incomplete.

## Fixed built-in data cache

The vanilla reference source has a developer-generated client-code cache. It is part of KnoxAtlas's owned implementation, rather than an executable provider payload. `BuiltinSnapshots` eagerly requires six fixed literal modules during normal mod loading, restores generated JSON-array tags, and returns the shared normalized facts only for the fixed KnoxAtlas provider, exact dataset version, and exact discovery manifest checksum. A mismatch follows the ordinary passive JSON path. No manifest supplies a Lua path, function, or expression.

The source JSON and provenance remain the reproducible data contract. `tools/build_builtin_snapshots.py --check` validates staleness, literal-only syntax, ASCII fidelity, and conservative constant bounds. The installed-engine compiler check additionally inspects actual constants and stack usage because that compiler can accept and misexecute an overflowing constant index. External providers remain bounded JSON and never use this exception.

Packs creates per-session descriptors and preserves grant, compatibility, policy, domain, and precedence decisions. Full built-in views reuse immutable fact rows and relation arrays, with small location-class wrappers retaining the ordinary field-filtering semantics. Source timestamps and active manifests remain separate from immutable facts. This avoids repeatedly parsing or copying the same shipped data while retaining the same evidence and uncertainty.

During normal module loading, the fixed default built-in view also prepares a complete catalog job with the default 96 MiB count limits, 2,048-byte text fields, and an 80 MiB public accounting allowance. This work runs before entering a world. `preparedCatalog` starts no job and returns that catalog only for its exact owned activated arrays, partition fingerprint, and settings. App separately checks the remaining public allowance. Other views use ordinary scheduled indexing. The prepared catalog retains its explicit coverage gaps and admitted relation subset.

## Independent private and public catalog updates

App coalesces manual annotations and remembered observations in one private lane, with native definitions, streets, and snapshots in a separate public lane. Each lane publishes a complete version. Private data has its own content revision, so an unrelated application publication does not invalidate it. A running private build finishes before the latest coalesced version starts. Native item and vehicle definitions publish before recipe extraction, then a later completed definition version and the bounded world result replace them.

`CatalogComposition` combines ready lane versions in bounded work. It preserves public entity ordinals because text postings encode those ordinals. New private IDs append, and all private-touched entities enter a sorted text fallback list. Exact evaluation filters conservative candidates. Colliding IDs use Catalog's existing claim, alias, field-precedence, and point rules. Each composition starts from the public base and the current private version, so private deletions cannot survive through an older composition.

One retained metadata allowance covers both lanes and composition. Private data receives admission first. Public admission shrinks as private data grows, and a pair exceeding the allowance cannot publish. This accounting excludes caller-owned inputs, previous snapshots, transient work, allocator overhead, and the JVM heap. It does not promise that the game process fits within the selected metadata setting. Source-policy changes fence late public completions and temporarily remove unavailable public data. Profile erasure cancels both lanes, composition, and searches, then invalidates their publication identities.

## Requested routes and exit persistence

A route request retains its plan, effective settings, relevant road inputs, physical vehicle context, rules, and scope identity while street acquisition or graph construction is pending. The scheduler can change the priority of the existing job without discarding its progress. Requested graph work shares the configured frame deadline with other work. Cancellation releases its interactive priority. A failed graph finishes pending previews with a conflict and cannot start a queued trip. Routine source polling and current-origin movement do not invalidate an otherwise compatible request.

Execution replacement has one App owner that marks the persisted execution kind dirty even when the new value is absent. During ordinary play, `OnSave` queues asynchronous writes. In the inspected native exit path, rechecked on 42.22.2, `OnPostSave` runs before event and Lua-environment reset, so the bootstrap drains its existing idempotent shutdown there. A composable wrapper around the stock disconnect UI callback covers connection-loss paths that clear event callbacks before invoking that global. It forwards arguments and return values to the original UI. This lifecycle uses ordinary client Lua and native file access.
