# Changelog

## Unreleased

KnoxAtlas is an unpublished development build targeting Project Zomboid 42.22.2 Stable. These entries describe the current development scope. The [qualification report](docs/qualification.md) identifies tested builds, bounded gameplay results, failures, and remaining release checks.

### Added

- A standalone client atlas in the native map, opened with **Atlas** or **Ctrl+F7**. Players use the normal mod system without LuaBuddy, a Java agent, or a companion service.
- Explore search across native definitions, installed reference snapshots, private annotations, and past observations. Results distinguish provenance, conditional possible sources, unknown facts, and current indexing gaps.
- Selection that retains record identities across filters, with separate inspection and explicit batches for location preparation. **Show** displays available locations without starting guidance.
- Route plans with ordered stops, reviewed approaches, road intervals and direction, restrictions, scoped previews, undo, and a named plan library. Plan intent and trip progress remain separate.
- Explicit departure-road review for ambiguous origins. Nearby projections have separate inspection and confirmation, remain temporary, and preserve existing source, floor, inference, direction, and restriction checks.
- Trip guidance with separate calculate, start, pause, browse, and recenter actions. Arrival does not mark an acquisition objective complete. Unsupported road data can prevent a certified route, and optional inferred geometry remains labeled.
- Private waypoints, notes, visits, deliberate container inspections, and confirmed transfer history. Remembered contents describe past observations. Uncertain identity, origin, synchronization, and contamination can prevent learning.
- Scoped private profiles, recovery generations, reviewed imports and exports, and separate public-cache purge and private-profile deletion. Observations and telemetry are not uploaded by default.
- A bundled 42.22.2 base-game snapshot and optional KnoxToolkit, PZwiki, and historical PKSZ-TH references with provenance and rights records. Historical references do not establish current quest state or placement.

### Changed

- Share immutable catalog payloads after complete equality while keeping readers independent. Relative memory savings and latency remain unmeasured, and the corrected full workload still exceeds both memory references.
- Replace published query-row location arrays with a coordinate count while preserving candidate identities and explicit Pin locations. Memory and latency acceptance remain open.
- Updated the compatibility target and bundled base-game data from 42.21 to 42.22.2 Stable. Earlier 42.21 gameplay evidence remains historical.
- Adopted normal multiplayer server activation through the `KnoxAtlas` mod ID and installed passive snapshot refresh under the [approved scope](docs/approved-scope.md). Production executable Lua remains client-only. Workshop updates distribute replacement snapshots. General live HTTPS refresh remains unavailable.

### Fixed

- Keep deferred native road preparation alive when the map requests roads. Portable application checks cover the scheduler collision. Attribution of the observed game delay remains unproven.
- Show the current route calculation's conflict explanations and supplied resolutions in Navigation, including after an infeasible Resume.
- Wrap keyboard-focused combo selections within their options under Kahlua. Ordinary-game Settings checks passed Up and Down wrapping and unsaved cancellation.
- Let native text-entry Tab advance through Atlas controls, including backward wrapping under Kahlua. Show a border and reorder hint when the route list owns keyboard focus. Ordinary-game checks reached a reorder candidate. Apply remained blocked by pending street data in that flight.
- Preserve queued private writes and intentional trip clears through the tested normal-exit paths. Earlier lost visits cannot be reconstructed. Crash and real network-loss recovery remain unqualified.
- Preserve authored waypoint fields during name-only edits, clear a deleted waypoint from the inspector, and retain visible feedback for invalid floors.
- Preserve the last valid search results after tested malformed queries so a corrected query can recover.

### Release limits

The full PRD remains incomplete. Final-artifact gameplay, complete multiplayer lifecycle coverage, physical controller input, other platforms, calibrated travel and refill estimates, and accepted performance and soak budgets remain unqualified. Steam authentication, publication, and fresh Workshop subscription delivery remain open. See the [player guide](docs/using-knoxatlas.md) for current controls and limits, and the [qualification report](docs/qualification.md) for evidence tied to specific artifacts.
