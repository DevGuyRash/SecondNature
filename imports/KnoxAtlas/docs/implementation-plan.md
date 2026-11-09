# KnoxAtlas implementation and qualification plan

The user asked, "In ~/repos create KnoxAtlas new repo and then start and create this entire mod in its entirety testing as you go in game please. Build the ENTIRE thing." The user also asked, "Use poteto agents please" and "This should not be coupled with LuaBuddy. Make it stand alone and fully able to work from just downloading via steam workshop (no custom setup needed)". The original specification remains unchanged in [PRD.md](../PRD.md).

The later [approved scope](approved-scope.md) allows normal multiplayer server activation, Workshop snapshot packs, and GPT frontend work for this build. The latest instruction includes, "Servers can opt in as needed but it should be built client only". All production executable code remains client Lua. Normal server activation uses metadata, and the mod has no LuaBuddy dependency or integration. Future injection is outside this mod. The original absent-server activation failure and unavailable live HTTPS remain recorded.

## Delivery condition

The complete product requires a tested Workshop-layout artifact, passing evidence for every applicable normative requirement, supported-build gameplay runs, source rights, private-data durability, and accepted performance results. [Qualification status](qualification.md) records the present gaps. Implemented modules and fixture passes do not establish that condition.

## Implemented units

The repository contains the central application owner, native bridge, local catalog and relation acquisition, query and regex engines, validated snapshot loading, room-class binding, route calculations and previews, navigation, memory, conservative learning, travel tracking, native rule normalization, private storage, settings, native UI, and map overlays. The release builder excludes developer fixtures and checks client-only placement. The portable verifier provides one repeatable command for the archive and domain checks.

Gameplay through multiplayer iteration 14 and singleplayer iteration 12 exercises ordinary dedicated-server activation and singleplayer without a server. It covers confirmed transfers, scoped memory, waypoints, native clipboard, selected library controls, paused-map work, inferred driving, one arrival without acquisition completion, metadata editing, source purge, and normal-exit durability. Actual multiplayer reconnect exposed queued-save and execution-clear defects; the later native repair retained new visit IDs and cleared execution through two ordinary reconnects. [Qualification status](qualification.md) records exact passes, historical failures, and remaining gaps.

Current source has independent private and public catalog generations, fixed owned data preparation, bounded JSON and private storage, deadline-aware route requests, native clipboard support, paused-game ticks, and pre-reset persistence. Its pinned 42.22.2 snapshot has 2,452 facts and 40,592 possible-source relations with explicit admission and applicability limits. The installed-engine pipeline passed 33 checks against a separate pinned 42.22.2 runtime. These implemented units do not establish full world publication, verified physical road data, or the complete release verdict.

## Remaining qualification

1. Deliver the frozen development implementation through review and required CI, retaining the exact package and runtime identity. This does not authorize a complete release claim.
2. Qualify complete native catalog publication, conditional possible-location queries, every source-policy combination, and all import, recovery, retention, and privacy scenarios.
3. Extend real navigation to complete traversal, required road sections, missed turns, every scope and maneuver, towing, and the full resume matrix. Keep estimated connectivity separate from verified geometry.
4. Obtain the native identity, initial inventory synchronization, origin, grade, and fuel evidence needed by strict inference and travel training. Until then, keep those outputs unavailable rather than promoting fixtures to gameplay evidence.
5. Complete physical controller, full map and minimap parity, accessibility, supported platform and build lanes, hosted multiplayer, second-client interference, real network-loss, held-out calibration, and paired performance/soak checks.
6. Obtain a third genuinely independent permissioned external dataset. The game-derived snapshot and mirrors do not supply that independence.
7. Complete owner Steam deployment and fresh-subscription verification before a public release. The repository currently retains private Workshop metadata and no published item ID.

## Throughput checkpoint

The original runtime probe settled two architectural risks before product implementation. Native multiplayer resets remove arbitrary locally enabled client code, and general nonblocking HTTPS was unavailable. The user approved normal server activation and local snapshots. Successive immutable artifacts were checked against reproduced failures through iteration 14. Singleplayer and multiplayer passes remain scoped to actual controls and persisted records. The installed native uploader additionally validates metadata, preview, version folders, mod IDs, and content types without authenticating or publishing.

The verification unit is one immutable packaged revision plus its report. Portable checks run first after a complete build. Native engine contracts cover runtime differences. Real controls and external evidence establish user-visible behavior. Keep the archive hash, game build, source settings, and exact test scope together so a later reviewer can reproduce the result.

## Decision record

The append-only [decision trail](../.audit/decisions.tsv) records evidence-backed choices and checkpoints. Personal game paths, logs, saves, credentials, and downloaded dependencies remain outside Git. The trail does not replace the user's original instructions or the release qualification record.
