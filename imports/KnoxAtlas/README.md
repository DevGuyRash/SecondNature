# KnoxAtlas

KnoxAtlas is a standalone client Lua mod for Project Zomboid 42.21. It adds an atlas workspace to the native map, with catalog search, private waypoints, route planning, navigation, and exploration memory. It has no LuaBuddy dependency, Java agent, companion service, or required feature-mod dependency. Executable code lives only in client Lua. Shared Lua contains translation data.

This is a development build with a playable native interface and incomplete release qualification. Linux checks cover singleplayer and an ordinary non-host client on a disposable dedicated server with normal server activation. Multiplayer iteration 14 preserved new visits and a cleared trip across two ordinary reconnects. Iteration 13 exercised inferred-route driving and one stop arrival. These bounded passes do not complete the specification. [Qualification status](docs/qualification.md) records the evidence, historical failures, and remaining checks.

The original specification remains unchanged in [PRD.md](PRD.md). The user's later [approved scope](docs/approved-scope.md) permits normal multiplayer server activation and replaces runtime HTTPS with Workshop snapshot packs.

## Open the atlas

After installing and enabling KnoxAtlas through the game's normal mod system, open the native map and choose **Atlas**. The default shortcut is **Ctrl+F7**. Multiplayer servers opt in with `Mods=KnoxAtlas` through normal server configuration. The package has no executable server Lua. A local client selection alone did not survive the tested multiplayer join lifecycle.

The package uses `Contents/mods/KnoxAtlas/42` and the stable mod ID `KnoxAtlas`. The repository contains the Workshop upload layout and a reproducible archive builder. No Workshop item has been published. Its item ID is blank and its visibility is private. Authenticated upload and a fresh subscription still require deployment through the owner's Steam account.

## Implemented workflows

The native workspace has Explore, Plan, Navigate, and Memory modes. Search covers resolved local definitions and map data, private annotations, remembered observations, and enabled reference snapshots. Results retain provenance and applicability. A definition, possible spawn source, or past observation does not establish current stock at a location. Complete native item and world catalog publication remains unqualified.

Route planning includes ordered stops, road preferences and obligations, scoped preview and apply, undo and redo, a saved route library, import and export, and separate trip execution. Navigation includes map overlays and compact guidance. Native street naming geometry lacks verified grade and drivable coverage, so the default graph leaves unsupported connections unavailable. Explicit geometric inference or a compatible geometry pack is required where native data cannot establish a route. Inference remains labeled. The live inferred-route check demonstrated motion, changing guidance, and one arrival. A fence ended the second-leg attempt.

Memory records legitimate player inspections and visits, with notes, reminders, exclusions, and conservative learning. Multiplayer samples remain labeled stabilized because the inspected API exposes no verified initial inventory-completion marker. Container identities remain composed, and fixture origin remains unknown. Strict refill learning therefore abstains on the ordinary native path. Session rule values describe conditions and do not certify eligibility or refill.

Settings cover map presentation, search, providers, routes, navigation, vehicles, memory, privacy, and controls. Private plans, annotations, preferences, and observations use native files outside the subscription directory, with scoped records and recovery generations. Private storage permits up to 64 MiB in 1,024 segments. Public cached payloads retain a separate 8 MiB limit and configured cache budget. An installed-engine fixture covers a 9 MiB private round-trip. Live checks cover ordinary records and reconnects, rather than the full capacity. Ambiguous multiplayer world generations require a separate Atlas profile after a reset.

## Sources and privacy

The bundled base-game snapshot contains 2,452 records and 40,592 possible-source relations from the pinned 42.21 installation. It records distributions and room classes, with native weights, rolls, literal conditions, input hashes, and explicit gaps. It contains no copied Lua source, artwork, images, or map tiles. The developer exporter parses literal data without executing game files. Players do not run the exporter.

The base-game snapshot is enabled independently of optional external sources. A fixed, developer-generated client Lua cache avoids reparsing its 20,576,699-byte JSON dataset at startup. The JSON remains the reproducible data contract, and external packs remain passive JSON. Actual AmbulanceDriverOutfit distribution search passed during pending native indexing in singleplayer iteration 12 and multiplayer iteration 13. Complete item publication, room-class binding, and possible-location queries remain unqualified in gameplay. The `all` fallback remains unlocated. These associations establish neither a container's presence nor its current inventory. See the [fixed built-in data cache](docs/architecture.md#fixed-built-in-data-cache).

The optional external snapshots contain 151 KnoxToolkit reference records and eight reviewed PZwiki text annotations. Neither contains live inventory, world coordinates, or a road network. Their game-build applicability remains unknown. The base-game snapshot is game-derived data, so the specification's target of three independent external source families remains incomplete.

The game reads installed snapshots locally. Refresh rereads those files, and Workshop updates distribute replacements. General live HTTPS refresh is unavailable in the tested native runtime. See [snapshot formats](docs/snapshot-schema.md), [source access evidence](docs/provider-access-ledger.md), and [rights notices](NOTICE.md).

Private observations remain local. Export is an explicit action. Diagnostics and test artifacts can contain world details, so review them before sharing. Developer probes, observers, game binaries, personal saves, and test credentials are excluded from the release archive.

## Gameplay qualification

Native checks cover private search and waypoint edits, four confirmed multiplayer transfer actions with reconnect restoration, singleplayer transfers and Quit and Continue, native map-note restoration, a real clipboard export and import round-trip, and selected route-library controls. Singleplayer iteration 12 also confirmed that background jobs and search advanced while the map paused the simulation clock. Its acquired native item and vehicle definitions did not establish full search publication. The actual SugarCubes item query still returned zero at 286.620 session seconds despite 5,333 acquired definitions before recipes.

Multiplayer iteration 13 completed an explicitly inferred two-leg graph at the default 1 ms and 1,000-operation settings. Native reverse, forward, steering, brake, and engine-stop controls produced observed motion and changing guidance. Body-panel damage with an unchanged engine condition left guidance active. The first stop recorded arrival with `objectiveComplete=false`. The second leg ended at a fence. Estimated map matching prevents a certified physical-network, collision-free traversal, or travel-training claim.

Iteration 13 preserved authored waypoint notes, tags, folder, coordinates, and visibility through a name-only edit. Public source purge removed the selected result and inspector while retaining a private waypoint, and an installed-source refresh restored the public result. That run also exposed lost recent visits and a cleared trip returning after reconnect. Iteration 14 prospectively fixed both exit cases. New visit IDs and original timestamps survived two ordinary Quit and reconnect cycles, and execution remained cleared after normal library Load and Apply. Iteration 14 also displayed a persistent inline invalid-floor error, retained entered fields, and saved the corrected record. Earlier lost visits were not recovered.

The complete specification remains open. Outstanding checks include full native catalog publication, conditional possible-location queries, all source-policy combinations, certified road connectivity, complete route traversal, towing, calibrated ETA and fuel, strict native refill learning, full native-map and minimap parity, physical controller input, Windows, other game builds, hosted multiplayer, real network-loss recovery, a fresh Steam subscription, held-out calibration, frame-tail soak, and accepted p95 measurements.

## Build and verify

Developer checks require Python 3.10 or later and Lua 5.1. Players do not need these tools.

```sh
python3 tools/verify.py
python3 tools/build.py --output dist/KnoxAtlas.zip
```

The verifier builds an archive, checks its contents, runs the portable domain suites and independent regex oracle, and records a report under ignored `.local/evidence/`. Add `--game /path/to/ProjectZomboid/projectzomboid` to run contracts in a legally installed game's unmodified Kahlua engine. The latest integrated iteration 14 report passed all 32 checks, including native compiler bounds and the installed native Workshop package validator. The latter checks metadata, preview, version folders, mod IDs, and content types locally. It does not initialize the Steam API, authenticate, upload, or subscribe. The verifier does not launch gameplay. [Verification instructions](docs/verification.md) describe the separate native gameplay checks.

The [implementation plan](docs/implementation-plan.md) separates implemented code from remaining qualification. The [architecture](docs/architecture.md) describes module ownership and native boundaries. [Native feasibility findings](docs/runtime-feasibility.md) retain the original activation and networking failures.
