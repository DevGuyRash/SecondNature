# Source, query and stop policies

This reference describes the App action contracts and the routing policy. Pure App consumers and the pinned 42.22.2 Kahlua engine exercise these contracts. Native UI operation remains a separate qualification step.

## Source fields and regions

`setSource` accepts a `fieldPrecedence` map with the keys `definition`, `placement`, `labels` and `classifications`. An empty map inherits source and global preferences. Each field accepts the following choices.

| Choice | Rank | Meaning |
|---|---|---|
| `fallback` | 500 | Prefer another applicable contribution with a higher rank. |
| `supplementary` | 1000 | Supply ordinary external enrichment. |
| `preferred` | 2500 | Prefer this field over ordinary native labels or classifications. |

Native definitions and native placement have rank 3000. External field preferences cannot override those authoritative fields. Selecting a display value preserves the other contributions and their lineage. It does not turn an external annotation into an observation or a game definition. The older source-level `supplementary` choice keeps its preferred-label default and ordinary external rank for other fields. Explicit field choices override that default.

An absent region restriction allows every source record. `regions={}` allows none. A nonempty region list matches exact declared strings. `allRegions=true` removes a saved restriction. `regionId`, `properties.regionId` and `properties.region` are aliases only when every provided value is the same bounded string. A missing, invalid or conflicting region is unknown and fails a restricted policy. Coordinates and translated labels do not establish a region. Region filters also govern roads and the endpoints of source relations. Derived room bindings require an allowed declared region on the native room.

The source ledger lists at most 512 region identifiers. `knownRegionsPartial` and `regionRestrictionReason` explain incomplete discovery. Discovery truncation does not change the evaluation of an explicitly supplied region identifier. `effectiveAllowedRegions`, `effectiveFieldPrecedence` and `fieldPolicyOrigins` describe the active choices. Invalid source actions change neither saved configuration nor active contributions. Valid changes hide the old contribution before an atomic refreshed view becomes available. Disabling a road source also revokes its graph and pauses guidance. Retained provider generations and private waypoints survive. Cache purge is separate.

## Nearby areas and saved searches

A nearby scope contains `area={center={x,y,z,mapId},radius}`. Coordinates use world tiles, the radius is from 0 to 100000 tiles, and the floor is from -32 to 64. If the caller omits the center or radius, the App resolves the current position or 100 tiles, respectively. `effectiveQueryScope` exposes the exact resolved values. A direct query cannot reuse a center from another map. An area matches only its declared floor and map. A building group and a nearby area group retain distinct membership semantics. With `kind="entity"`, an `area` limits entity rows by location. With `kind="area"`, the output rows are area groups. An explicit expression such as `ALL(name = Near, name = Far) WITHIN area` checks members of that group. A plain name predicate checks the output group itself.

`saveQuery` retains the validated AST, formatted text, complete scope and applicability context. `loadSavedQuery` executes a compatible record. A changed world, generation, profile, map, mod set, rules, build or effective active-source policy opens `savedQueryPreview` without executing. Older records without applicability context also require review. Private waypoint changes and ordinary provider dataset revisions do not by themselves cause a warning. A cross-map nearby preview preserves its numeric coordinates, shows the original and current map contexts, and requires explicit confirmation before reuse.

`confirmSavedQuery` executes the staged AST and scope only after checking applicability again. A second change refreshes the preview and refuses that confirmation. `cancelSavedQuery` discards the preview. Forgetting a private profile clears both the visible preview and its staged record immediately and again after erasure completes. Saved-query actions cannot execute while erasure is pending or requires retry.

## Stop priorities during Optimize

A stop priority is an integer from 0 to 100. An absent priority means 0. Higher values prefer earlier visits only during an explicit Optimize operation. Editing a priority preserves manual order. The bounded relocation heuristic first compares `sum(priority * visit_position)`, with visit positions starting at 1, and then compares the existing graph objective cost when the priority scores are equal. Skipped stops contribute no priority score. This is an ordering preference, not an estimated arrival deadline or a penalty added to road costs.

Priority can increase the route distance or another selected objective cost. For example, on a straight road with an origin at tile 0, a priority-0 visit at tile 10 followed by a priority-100 visit at tile 80 costs 80 tiles and has priority score 200. Visiting tile 80 first costs 150 tiles and has priority score 100. Optimize prefers the latter when both complete itineraries are feasible. The calculation retains the ordinary route cost and exposes `priorityScore` and `priorityPolicy` separately.

Locked positions, dependencies, completed or skipped execution rows, protected road intent and hard route constraints still restrict candidate orders. Every accepted candidate has a complete feasible route. The bounded heuristic does not claim a globally optimal order. The original plan remains active while the preview is open. Cancel retains it, Apply replaces it, and Undo restores it.
