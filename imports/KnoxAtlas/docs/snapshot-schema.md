# Workshop snapshot schema

KnoxAtlas reads optional data-only snapshots from active native mods. It reads `media/knoxatlas/manifest.json` through the game mod-file reader. A manifest is either one provider object or an object with a `providers` array. A registry accepts up to 128 providers. Canonical JSON, GeoJSON, and wiki-export JSON are data formats. They do not establish independent upstream ownership or permission.

The runtime performs no HTTP requests, executes no provider code, and starts no background service. Steam Workshop delivers file updates. Dataset checks run only while the client runtime is active. Network consent settings are unnecessary for these local reads.

## Provider manifest

The following example is synthetic. Its rights fields describe a fixture rather than granting permission to copy any real dataset.

```json
{
  "schema": 1,
  "providerId": "example_author",
  "lineageId": "example_author_original_dataset",
  "datasetVersion": "revision-3",
  "effectiveDate": "2026-11-08",
  "adapter": "canonical",
  "domains": ["labels", "locations", "roads"],
  "accessStatus": "approved",
  "attribution": "Synthetic author attribution",
  "license": "Synthetic fixture permission",
  "cache": {"retentionAllowed": true, "maxBytes": 8388608},
  "coordinateSpec": {
    "frame": "pz-world-tiles",
    "mapId": "active_world",
    "bounds": {"minX": 0, "minY": 0, "maxX": 20000, "maxY": 20000}
  },
  "compatibility": {
    "verified": true,
    "builds": ["42.example"],
    "maps": ["Example map identity"]
  },
  "refresh": {"minimumIntervalSeconds": 3600},
  "segments": ["media/knoxatlas/example.json"]
}
```

`providerId` is a stable identifier of at most 128 characters. It accepts letters, digits, underscores, colons, hyphens, and periods. The `local_`, `local:`, and `knoxatlas:` prefixes are reserved. Duplicate provider IDs quarantine that identity. A mirror retains its upstream `lineageId`; a new website address or adapter format does not create independent corroboration.

`lineageId` is a required nonempty canonical identifier of at most 256 characters. `datasetVersion`, `attribution`, and `license` are required nonempty strings of at most 2,048 characters. `accessStatus` must be `approved`. `cache.retentionAllowed` must be exactly `true`. An unknown or denied access or retention declaration prevents activation. An explicit revocation removes that provider's retained public cache. It does not touch private data. A missing license or attribution also blocks retention of the previous source generation.

`effectiveDate` is the upstream dataset date. `checkedAtMs` records the local validation time separately. A recent check does not make an old dataset current. A replacement with an earlier declared effective date retains the newer cached generation and reports the rejected rollback. Dates use an ISO 8601 representation whose lexical order matches time. The runtime does not infer upstream recency from an opaque `datasetVersion`.

`compatibility.builds` and `compatibility.maps` are arrays of exact identities. A nonempty build list must contain the active game build. A nonempty map list must match at least one active map identity. A mismatch quarantines the source while preserving retention-permitted data for a compatible configuration. Empty lists and `verified=false` leave applicability unknown. They do not certify compatibility with the current build.

`segments` contains at most 128 safe JSON paths below `media/knoxatlas/`. An entry is a path string or an object with `path` and optional `checksum`. Paths containing `..`, backslashes, or an absolute prefix are rejected. The checksum is the value produced by `KnoxAtlas/Json.checksum` over the actual UTF-8 text. It is a corruption and change detector, not an authenticity signature. A generation signature includes the manifest checksum, dataset version, and every segment checksum.

A manifest is limited to 65,536 bytes. Each segment is limited to the smaller of the caller's limit, `cache.maxBytes`, and 8 MiB. The default total read budget is 32 MiB. A source accepts at most 100,000 combined records and roads. JSON parsing limits depth to 32, nodes to 250,000, and individual strings to 16,384 characters. Names and aliases are further limited to 4,096 characters. Parsing, copying, checksum calculation, record processing, and cooperative reader jobs yield between bounded work slices.

## Domain contributions

`domains` declares the provider's coverage. A player's selected domain list intersects that declaration. A missing player list selects all available declared domains. An empty player list selects none and causes no dataset read. Enabling a domain does not enable another provider.

The runtime derives each record's contributions with these rules.

| Record field or kind | Contribution |
| --- | --- |
| Explicit `domain` | That named domain, when the manifest declares it. |
| `item`, `vehicle`, `recipe`, or `tool` | `definitions`. |
| `place`, `location`, `building`, `room`, or `fixture` | `locations`. |
| `reference` | `references`. |
| `road` or `street` | `roads`. |
| Another kind | The kind's name, when the manifest declares it. |
| A display name | `labels`. |
| A point or claim location | `locations`. |
| `properties.category`, `properties.class`, or `properties.tags` | `classifications`, plus a declared domain matching the category. |

Selecting only `labels` contributes names, aliases, display-name metadata, and provenance. Selecting only `classifications` contributes classification fields and provenance. Selecting only `locations` contributes validated points, location references, supported address or region fields, and provenance. It does not contribute arbitrary definition properties. Definition, reference, and custom primary domains retain their associated properties. Disabled location contributions lose points, approaches, and claim location references from the active partition. Disabled road contributions never enter the route graph.

A legacy manifest without `domains` derives domains from its records and reports undeclared domain coverage. Records with no applicable declared domain remain in the retained generation but contribute nothing. `coverage.unclassifiedRecords` and `coverage.domainGap` expose that gap. A snapshot never claims complete domain coverage merely because it loaded.

A provider's `fallback` precedence ranks its fields below local game data. `supplementary` also preserves local game definitions and placements, but allows explicitly enabled external labels to replace a local label. Both modes retain conflicting source claims. The loader overrides provider-supplied local-source classifications and field ranks. It never converts a snapshot into local game evidence.

## Records and provenance

Canonical segments contain a `records` array, an optional `relations` array, an optional `roads` array, or a combination of these arrays. A bare records array is also accepted. Canonical entities have `id` or `entityId`, `kind`, and `name` or `displayNames.en`. IDs are namespaced and bounded to 256 characters. Properties are JSON objects. Aliases are arrays of at most 64 bounded strings.

GeoJSON segments contain a `features` array. `Point` features use world-tile coordinates and an explicit floor. They are not WGS84 latitude and longitude. Identity, kind, name, domain, and map identity come from feature properties. A `LineString` feature is a road and follows the road rules below. Other geometry types are rejected.

Wiki-export segments contain a `pages` array. Each page has a stable `pageid` or canonical `entityId`, a title, and optional descriptive and revision metadata. The adapter retains revision IDs, revision timestamps, upstream-build metadata, license, history links, content hashes, and change summaries as reference properties. It creates no coordinates or current-world observation.

Every accepted claim receives the trusted provider ID and lineage from the manifest. Provider claims are annotations. Supplied observation evidence remains visible as `conditions.reportedEvidence`, rather than becoming a local observation. Array-shaped source conditions are retained as `conditions.reportedConditions`. Observation timestamps and private scope IDs are removed. Supplied claim points are independently validated and retained without averaging them into a synthetic position. A separate annotation records the snapshot dataset version and effective date.

Unknown compatibility remains `applicability="unknown"`. Verified matching build and map declarations allow `matched`. Neither state means that a provider observed the player's current world. Imported claims cannot impersonate `local_game`, private memory, or private waypoints.

Relations require bounded `id`, `from`, `to`, and `kind` fields. Their source and claim provenance are normalized in the same way. An active relation contributes only when both endpoint records remain enabled and its optional domain is selected.

## Coordinates and road snapshots

The only coordinate frame is `pz-world-tiles`. Points require finite numeric `x` and `y`, an integer floor from -32 through 64, and a known active map identity. Global coordinate limits are ±10,000,000 tiles. Declared bounds and caller-supplied map bounds impose narrower limits. Unsupported or mismatching map space is rejected, rather than snapped to a nearby location.

`coordinateSpec.mapId="active_world"` is an explicit alias. Resolving it requires `compatibility.verified=true`, an exact matching build, a declared active map match, and the caller's current map identity. A reference-only source can retain unknown compatibility without binding that alias. A cached resolved identity from a different active configuration is never silently rebound.

Roads are accepted in a segment's `roads` array, as canonical records with `kind="road"` or `kind="street"`, or as GeoJSON `LineString` features. A road has two to 16,384 points in `points`, an array-valued `geometry`, or a `LineString` geometry object. All points on a road must share map and floor identity. A road can omit its floor, in which case every point's floor remains unknown. The loader never substitutes floor zero.

```json
{
  "roads": [{
    "id": "example-street-east",
    "kind": "road",
    "name": "Example street",
    "direction": "forward",
    "width": 4,
    "widthConfidence": "declared",
    "points": [{"x": 100, "y": 100, "z": 0}, {"x": 120, "y": 100, "z": 0}],
    "properties": {
      "surface": "paved",
      "class": "local",
      "directionConfidence": "declared",
      "gradeConfidence": "declared"
    }
  }]
}
```

A direction is `forward`, `reverse`, `both`, or `unknown`. Width is a positive finite number no greater than 1,024 tiles. Direction, surface, class, width confidence, and grade confidence retain explicit unknown values when absent. Confidence is `unknown`, `declared`, `verified`, `measured`, `inferred`, or a number from zero through one. Those are source assertions, not independent certification. Travel, fuel, risk, and cost fields cannot be negative or non-finite.

Accepted road IDs are scoped to their provider. Roads carry provider ID, lineage, effective date, dataset version, applicability, and annotation provenance. Native routing still applies its own grade, connectivity, coverage, and unknown-cost rules. In particular, unknown grades do not acquire known crossing connections. An unknown direction remains unknown in metadata; the graph's available traversal directions are an assumption, rather than a verified traffic restriction. Road snapshots supplement native gaps without copying game assets or executable mod code.

## Refresh and retained generations

`Packs.refreshJob(manifests, previousCache, policy)` returns an incremental job. `previousCache` is a map keyed by provider ID. The result separates active contributions from retained validated data.

| Result field | Meaning |
| --- | --- |
| `partitions` | Active, domain-filtered catalog partitions only. |
| `roads` | Active road contributions for graph construction. |
| `cache` | Complete retention-permitted source generations, including disabled sources. |
| `checks` | Per-provider attempt, successful-check, failure-count, and retry metadata. |
| `ledger` | Source status, age, policy, interval, counts, and failure explanation. |
| `bytesRead` | UTF-8 bytes accepted during this refresh. |

The policy accepts these fields.

| Input | Meaning |
| --- | --- |
| `enabled` | Global Boolean gate or map of explicitly enabled source IDs. |
| `config[id]` | Per-source `enabled`, `domains`, `policy`, `intervalHours`, and `precedence`. |
| `reason` | `manual`, `on_load`, `interval`, or `revalidate`. |
| `selectedSourceIds` | Optional array or map limiting which enabled sources are checked. Other enabled cached contributions remain active. |
| `nowMs` | Wall-clock milliseconds for persisted check times. |
| `checks` | Previous result's per-provider check metadata. |
| `build`, `mapId`, `activeMaps` | Current game build, current combined map identity, and active map identities. |
| `mapBounds` | Optional current bounds, either one bounds object or objects keyed by map identity. |
| `revoked`, `quarantined` | Discovery results keyed by provider ID. Revocation purges public source data. Quarantine hides incompatible data while retaining permitted generations. |
| `readModFile` | Bounded synchronous reader for local text. |
| `readModFileJob` | Optional cooperative reader returning `step()` states with `result={text,error}` and a cancellation function. |
| `maxBytes`, `totalBytes` | Segment and total read budgets. |
| `refreshPolicy`, `intervalHours`, `globalPrecedence` | Defaults for source configurations without an explicit value. |

`manual` policies run only on explicit manual refresh or revalidation. `on_load` runs on load only when no successful check exists or the interval has elapsed. `interval` runs when its interval check is due. `combined` runs on either automatic trigger when stale. Manual selected refresh and revalidation apply to any enabled policy. Disabling a source prevents reads and hides its contribution, while retaining its permitted source generation.

The effective interval is the greater of the configured interval and the provider's minimum. `refresh.minimumIntervalSeconds`, `refresh.minIntervalSeconds`, and top-level `minimumIntervalSeconds` declare the minimum. Manual refresh and revalidation cannot bypass it. A backwards clock defers checks and reports `clock_wait`. Failed automatic checks back off for one minute, then double up to one hour. Manual local checks can run during that retry backoff while still respecting the provider minimum. The app persists `checks` so a first-ever failed refresh also respects cooldowns.

A refresh builds a complete replacement in staging. Malformed JSON, unsupported schema, missing segments, invalid geometry, checksum errors, oversized input, empty datasets, or a rejected older dataset retain the prior valid source generation and expose the failure. Successful validation of unchanged content updates the local check time and reports `not_modified`. It does not change the dataset's effective date. Cancellation closes a cooperative reader and publishes no partial result.

## Verification scope

`lua5.1 tests/domain/packs.lua` exercises registry discovery, four-provider mixing with a mirror, local precedence, private-note preservation, domain filtering, disabled-cache retention, rights revocation, all refresh policies, cooldowns after initial failure, automatic backoff, backwards clocks, offline reuse, effective-date rollback, malformed inputs, checksums, map changes, geometry bounds, road direction, unknown floors, and cooperative cancellation. It builds the actual catalog and calculates an independently checked straight-road route from a snapshot. It also reads both shipped reference packs separately and together. These portable checks do not replace the real-game UI and lifecycle scenarios in `PRD.md`.
